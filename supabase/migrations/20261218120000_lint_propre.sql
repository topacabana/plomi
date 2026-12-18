-- Analyse statique propre (18/12/2026) : corrige les 20 remarques de `supabase db lint --level warning`.
-- Aucun changement de comportement :
--   · littéraux typés explicitement ('{}'::text[], '{…}'::jsonb) au lieu d'une conversion implicite ;
--   · variables inutilisées retirées (boucles FOR qui déclarent déjà leur compteur, v_type jamais lu) ;
--   · volatilité exacte : csv_parse et csv_to_datetime STABLE (et non IMMUTABLE : fuseau horaire, jsonb),
--     expert_lists_page_data et kpi_page_data VOLATILE (elles appellent des fonctions volatiles).
-- Restent volontairement : les paramètres p_radius_km (coverage_dashboard) et p_new_status (resume_mandate),
-- inutilisés mais gardés pour ne pas casser les appels existants de l'application ; la CI les tolère.

CREATE OR REPLACE FUNCTION public.csv_to_datetime(p text)
 RETURNS timestamp with time zone
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
declare v_clean text := btrim(replace(p, 'T', ' ')); v_day text; t text[]; d text[];
begin
  v_day := public.csv_to_date(v_clean);
  if v_day is null then return null; end if;
  t := regexp_match(regexp_replace(v_clean, '^\S+', ''), '(\d{1,2})\s*[:hH]\s*(\d{2})?');
  d := string_to_array(v_day, '-');
  return make_timestamptz(d[1]::int, d[2]::int, d[3]::int,
    coalesce(t[1]::int, 9), coalesce(t[2]::int, 0), 0, 'Europe/Paris');
exception when others then
  return null;
end $function$;

CREATE OR REPLACE FUNCTION public.csv_parse(p_text text, p_delim text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
declare
  ch text[] := regexp_split_to_array(coalesce(p_text, ''), '');
  n int := coalesce(array_length(ch, 1), 0);
  i int := 1;
  c text;
  cell text := '';
  row_cells text[] := '{}'::text[];
  rows jsonb := '[]'::jsonb;
  in_q boolean := false;
begin
  while i <= n loop
    c := ch[i];
    if in_q then
      if c = '"' and i < n and ch[i + 1] = '"' then cell := cell || '"'; i := i + 1;
      elsif c = '"' then in_q := false;
      else cell := cell || c;
      end if;
    elsif c = '"' then in_q := true;
    elsif c = p_delim then row_cells := row_cells || cell; cell := '';
    elsif c = E'\n' or c = E'\r' then
      if c = E'\r' and i < n and ch[i + 1] = E'\n' then i := i + 1; end if;
      row_cells := row_cells || cell;
      rows := rows || jsonb_build_array(to_jsonb(row_cells));
      row_cells := '{}'::text[]; cell := '';
    else cell := cell || c;
    end if;
    i := i + 1;
  end loop;
  if cell <> '' or cardinality(row_cells) > 0 then
    row_cells := row_cells || cell;
    rows := rows || jsonb_build_array(to_jsonb(row_cells));
  end if;
  return rows;
end $function$;

CREATE OR REPLACE FUNCTION public.csv_import_analyze(p_file_name text, p_content_base64 text, p_insurer_id text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
declare
  v_fields jsonb := public.csv_import_fields();
  v_light jsonb;
  v_b64 text := coalesce(p_content_base64, '');
  v_bytes bytea;
  v_text text;
  v_first text;
  v_delim text := ';';
  v_cnt_semi int; v_cnt_comma int; v_cnt_tab int;
  v_table jsonb; v_header jsonb; v_raw jsonb;
  v_lookup jsonb := '{}'::jsonb;
  f jsonb; nm text;
  v_columns jsonb := '[]'::jsonb;
  v_used text[] := '{}'::text[];
  v_csv text; v_key text; v_sample text;
  v_insurer text := coalesce(p_insurer_id, '');
begin
  if not coalesce(public.is_supervisor(), false) then
    raise exception 'Réservé au superviseur' using errcode = '42501';
  end if;
  if not public.is_manager() then raise exception 'Réservé aux gestionnaires'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('key', x->>'key', 'label', x->>'label', 'type', x->>'type')), '[]'::jsonb)
    into v_light from jsonb_array_elements(v_fields) x;

  begin
    if v_b64 like 'data:%' then v_b64 := substr(v_b64, position(',' in v_b64) + 1); end if;
    if length(v_b64) > 7000000 then raise exception 'Fichier trop lourd : 5 Mo maximum.'; end if;
    v_bytes := decode(regexp_replace(v_b64, '\s', '', 'g'), 'base64');
    begin
      v_text := convert_from(v_bytes, 'UTF8');
    exception when others then
      v_text := convert_from(v_bytes, 'WIN1252');
    end;
    v_text := regexp_replace(v_text, '^' || chr(65279), '');

    v_first := split_part(replace(v_text, E'\r', ''), E'\n', 1);
    v_first := regexp_replace(v_first, '"[^"]*"', '', 'g');
    v_cnt_semi := length(v_first) - length(replace(v_first, ';', ''));
    v_cnt_comma := length(v_first) - length(replace(v_first, ',', ''));
    v_cnt_tab := length(v_first) - length(replace(v_first, E'\t', ''));
    if v_cnt_comma > v_cnt_semi and v_cnt_comma >= v_cnt_tab then v_delim := ',';
    elsif v_cnt_tab > v_cnt_semi and v_cnt_tab > v_cnt_comma then v_delim := E'\t';
    end if;

    select coalesce(jsonb_agg(r order by o), '[]'::jsonb) into v_table
      from jsonb_array_elements(public.csv_parse(v_text, v_delim)) with ordinality t(r, o)
     where exists (select 1 from jsonb_array_elements_text(r) c where btrim(c) <> '');
    if jsonb_array_length(v_table) < 2 then
      raise exception 'Le fichier ne contient pas de ligne de données sous l''en-tête.';
    end if;
    v_header := v_table->0;
    select coalesce(jsonb_agg(r order by o), '[]'::jsonb) into v_raw
      from jsonb_array_elements(v_table) with ordinality t(r, o) where o > 1;

    for f in select * from jsonb_array_elements(v_fields) loop
      for nm in
        select f->>'label' union all select f->>'key' union all select replace(f->>'key', 'beneficiary.', '')
        union all select jsonb_array_elements_text(f->'aliases')
      loop
        nm := public.csv_normalize(nm);
        if nm <> '' and not v_lookup ? nm then v_lookup := v_lookup || jsonb_build_object(nm, f->>'key'); end if;
      end loop;
    end loop;

    for j in 0 .. jsonb_array_length(v_header) - 1 loop
      v_csv := btrim(v_header->>j);
      if v_csv = '' then v_csv := 'Colonne ' || (j + 1); end if;
      v_key := coalesce(v_lookup->>public.csv_normalize(v_csv), '');
      if v_key <> '' and v_key = any(v_used) then v_key := ''; end if;
      if v_key <> '' then v_used := v_used || v_key; end if;
      v_sample := '';
      for k in 0 .. jsonb_array_length(v_raw) - 1 loop
        if btrim(coalesce(v_raw->k->>j, '')) <> '' then v_sample := btrim(v_raw->k->>j); exit; end if;
      end loop;
      v_columns := v_columns || jsonb_build_object('index', j, 'csv', v_csv, 'key', v_key, 'auto', v_key <> '', 'sample', v_sample);
    end loop;

    return jsonb_build_object('fileName', p_file_name, 'delimiter', v_delim, 'fields', v_light, 'columns', v_columns,
      'raw', v_raw, 'rows', '[]'::jsonb, 'insurerId', v_insurer, 'importId', '', 'importing', false, 'done', false, 'error', '');
  exception when others then
    if sqlerrm = 'Réservé aux gestionnaires' then raise; end if;
    return jsonb_build_object('fileName', p_file_name, 'fields', v_light, 'columns', '[]'::jsonb, 'raw', '[]'::jsonb,
      'rows', '[]'::jsonb, 'insurerId', v_insurer, 'importId', '', 'importing', false, 'done', false,
      'error', case when sqlerrm like 'invalid%base64%' or sqlerrm like '%base64%' then 'Fichier illisible.' else sqlerrm end);
  end;
end $function$;

CREATE OR REPLACE FUNCTION public.csv_import_build(p_state jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
declare
  s jsonb := coalesce(p_state, '{}'::jsonb);
  v_fields jsonb := coalesce(s->'fields', '[]'::jsonb);
  v_raw jsonb := coalesce(s->'raw', '[]'::jsonb);
  v_mapping jsonb := '[]'::jsonb;
  v_ignored jsonb := '[]'::jsonb;
  v_missing jsonb := '[]'::jsonb;
  v_required text[] := array['mandate_type', 'address_line_1', 'beneficiary.last_name', 'beneficiary.first_name'];
  v_type_labels jsonb := '{"visio":"Visio","rdf":"RDF","rdfs":"RDFS"}'::jsonb;
  v_prio_labels jsonb := '{"low":"Basse","medium":"Moyenne","high":"Haute","critical":"Critique"}'::jsonb;
  c jsonb; fld jsonb; col jsonb; cells jsonb;
  v_file_index int; v_existing text[] := '{}'::text[]; v_numbers text[];
  v_seen_numbers jsonb := '{}'::jsonb; v_seen jsonb := '{}'::jsonb;
  v_rows jsonb := '[]'::jsonb;
  v_line int;
  data jsonb; ben jsonb; shown jsonb; errs jsonb; warns jsonb;
  raw text; val jsonb; disp text; n text; ts timestamptz; dupkey text; num text;
  k text;
begin
  if not coalesce(public.is_supervisor(), false) then
    raise exception 'Réservé au superviseur' using errcode = '42501';
  end if;
  if not public.is_manager() then raise exception 'Réservé aux gestionnaires'; end if;

  for c in select * from jsonb_array_elements(coalesce(s->'columns', '[]'::jsonb)) loop
    select x into fld from jsonb_array_elements(v_fields) x where x->>'key' = c->>'key' limit 1;
    if coalesce(c->>'key', '') <> '' and fld is not null then
      v_mapping := v_mapping || (c || jsonb_build_object('label', fld->>'label', 'type', fld->>'type'));
    elsif coalesce(c->>'key', '') = '' then
      v_ignored := v_ignored || to_jsonb(c->>'csv');
    end if;
    fld := null;
  end loop;

  if not exists (select 1 from jsonb_array_elements(v_mapping) m where m->>'key' in ('postal_code', 'city')) then
    v_missing := v_missing || to_jsonb('Code postal ou ville'::text);
  end if;
  if not exists (select 1 from jsonb_array_elements(v_mapping) m where m->>'key' in ('beneficiary.mobile_phone', 'beneficiary.landline_phone', 'beneficiary.email')) then
    v_missing := v_missing || to_jsonb('Téléphone ou e-mail du bénéficiaire'::text);
  end if;
  foreach k in array v_required loop
    if not exists (select 1 from jsonb_array_elements(v_mapping) m where m->>'key' = k) then
      v_missing := v_missing || to_jsonb(coalesce((select x->>'label' from jsonb_array_elements(v_fields) x where x->>'key' = k), k));
    end if;
  end loop;

  select (m->>'index')::int into v_file_index from jsonb_array_elements(v_mapping) m where m->>'key' = 'insurer_file_number' limit 1;
  if v_file_index is not null and coalesce(s->>'insurerId', '') <> '' then
    select array_agg(distinct btrim(r->>v_file_index)) into v_numbers
      from jsonb_array_elements(v_raw) r where btrim(coalesce(r->>v_file_index, '')) <> '';
    if cardinality(coalesce(v_numbers, '{}')) > 0 then
      select coalesce(array_agg(lower(btrim(x))), '{}') into v_existing
        from unnest(public.insurer_existing_file_numbers((s->>'insurerId')::uuid, v_numbers)) x;
    end if;
  end if;

  for i in 0 .. jsonb_array_length(v_raw) - 1 loop
    cells := v_raw->i; v_line := i + 2;
    data := '{}'; ben := '{}'; shown := '[]'; errs := '[]'; warns := '[]';

    for col in select * from jsonb_array_elements(v_mapping) loop
      raw := btrim(coalesce(cells->>((col->>'index')::int), ''));
      val := null; disp := raw;
      if raw <> '' then
        case col->>'type'
          when 'enum_type' then
            n := replace(public.csv_normalize(raw), ' ', '');
            val := (case when n in ('video', 'distance', 'adistance') or n like 'visio%' then '"visio"'
                        when n like 'rdfs%' then '"rdfs"' when n like 'rdf%' then '"rdf"' end)::jsonb;
            if val is null then errs := errs || to_jsonb('Type de mandat inconnu : « ' || raw || ' » (attendu : Visio, RDF ou RDFS)');
            else disp := v_type_labels->>(val #>> '{}'); end if;
          when 'enum_priority' then
            n := public.csv_normalize(raw);
            val := (case when n in ('basse', 'bas', 'faible', 'low', '1') then '"low"'
                        when n in ('moyenne', 'moyen', 'normale', 'normal', 'medium', '2') then '"medium"'
                        when n in ('haute', 'haut', 'elevee', 'eleve', 'high', 'importante', '3') then '"high"'
                        when n in ('critique', 'urgente', 'urgent', 'critical', 'tres urgent', '4') then '"critical"' end)::jsonb;
            if val is null then warns := warns || to_jsonb('Priorité inconnue ignorée : « ' || raw || ' »');
            else disp := v_prio_labels->>(val #>> '{}'); end if;
          when 'list' then
            select coalesce(jsonb_agg(x), '[]'::jsonb) into val from regexp_split_to_table(raw, '\s*[|;,]\s*') x where x <> '';
            select string_agg(x, ', ') into disp from jsonb_array_elements_text(val) x;
          when 'date' then
            n := public.csv_to_date(raw);
            if n is null then warns := warns || to_jsonb((col->>'label') || ' illisible ignorée : « ' || raw || ' »');
            else val := to_jsonb(n); disp := split_part(n, '-', 3) || '/' || split_part(n, '-', 2) || '/' || split_part(n, '-', 1); end if;
          when 'datetime' then
            ts := public.csv_to_datetime(raw);
            if ts is null then warns := warns || to_jsonb((col->>'label') || ' illisible ignoré : « ' || raw || ' »');
            else val := to_jsonb(to_char(ts at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
                 disp := to_char(ts at time zone 'Europe/Paris', 'DD/MM/YYYY HH24:MI'); end if;
          when 'bool' then
            n := public.csv_normalize(raw);
            if n in ('oui', 'o', 'yes', 'y', 'true', 'vrai', '1', 'x', 'actif', 'active') then val := 'true'; disp := 'Oui';
            elsif n in ('non', 'n', 'no', 'false', 'faux', '0', 'inactif') then val := 'false'; disp := 'Non';
            else warns := warns || to_jsonb((col->>'label') || ' : « ' || raw || ' » n''est ni oui ni non, ignoré'); end if;
          when 'phone' then
            n := regexp_replace(raw, '[^\d+]', '', 'g');
            if n ~ '^\d{9}$' then n := '0' || n; end if;
            if n <> '' then val := to_jsonb(n); disp := n; end if;
          else
            val := to_jsonb(raw);
        end case;
      end if;
      if val is not null and val <> '[]'::jsonb then
        if (col->>'key') like 'beneficiary.%' then ben := ben || jsonb_build_object(substr(col->>'key', 13), val);
        else data := data || jsonb_build_object(col->>'key', val); end if;
      end if;
      shown := shown || jsonb_build_object('label', col->>'label', 'csv', col->>'csv',
                 'value', coalesce(nullif(disp, ''), '—'), 'empty', raw = '');
    end loop;

    if data->>'mandate_type' is null and not exists (select 1 from jsonb_array_elements_text(errs) e where e like 'Type de mandat%') then
      errs := errs || '"Type de mandat manquant"';
    end if;
    if data->>'address_line_1' is null then errs := errs || '"Adresse manquante"'; end if;
    if ben->>'last_name' is null then errs := errs || '"Nom du bénéficiaire manquant"'; end if;
    if ben->>'first_name' is null then errs := errs || '"Prénom du bénéficiaire manquant"'; end if;
    if data->>'postal_code' is null and data->>'city' is null then errs := errs || '"Code postal ou ville manquant"'; end if;
    if ben->>'mobile_phone' is null and ben->>'landline_phone' is null and ben->>'email' is null then
      errs := errs || '"Coordonnées du bénéficiaire manquantes (téléphone ou e-mail)"';
    end if;

    if data->>'insurer_file_number' is not null then
      num := lower(btrim(data->>'insurer_file_number'));
      if num = any(v_existing) then
        errs := errs || to_jsonb('N° de dossier « ' || (data->>'insurer_file_number') || ' » déjà existant chez cet assureur');
      elsif v_seen_numbers ? num then
        errs := errs || to_jsonb('N° de dossier « ' || (data->>'insurer_file_number') || ' » déjà utilisé ligne ' || (v_seen_numbers->>num));
      else v_seen_numbers := v_seen_numbers || jsonb_build_object(num, v_line); end if;
    end if;

    dupkey := public.csv_normalize(concat_ws(' ', ben->>'last_name', ben->>'first_name', data->>'address_line_1'));
    if not (data ? 'slot_1_at' and data ? 'slot_2_at' and data ? 'slot_3_at') then
      warns := warns || to_jsonb('Créneaux manquants : le mandat sera importé incomplet (inactif). Demandez-les au client depuis la fiche mandat.'::text);
    end if;
    if dupkey <> '' and v_seen ? dupkey then warns := warns || to_jsonb('Doublon probable de la ligne ' || (v_seen->>dupkey));
    elsif dupkey <> '' then v_seen := v_seen || jsonb_build_object(dupkey, v_line); end if;

    v_rows := v_rows || jsonb_build_object(
      'line', v_line,
      'title', coalesce(nullif(concat_ws(' ', ben->>'last_name', ben->>'first_name'), ''), 'Bénéficiaire non renseigné'),
      'subtitle', concat_ws(', ', data->>'address_line_1', nullif(concat_ws(' ', data->>'postal_code', data->>'city'), '')),
      'data', data || jsonb_build_object('beneficiary', ben),
      'fields', shown, 'errors', errs, 'warnings', warns,
      'include', jsonb_array_length(errs) = 0,
      'status', case when jsonb_array_length(errs) > 0 then 'error' else 'ready' end,
      'message', '');
  end loop;

  return s || jsonb_build_object('mapping', v_mapping, 'ignored', v_ignored, 'missingRequired', v_missing, 'rows', v_rows);
end $function$;

CREATE OR REPLACE FUNCTION public.save_mandate_form(p_mandate_id uuid, p_data jsonb, p_drop boolean DEFAULT false, p_list_ids uuid[] DEFAULT NULL::uuid[], p_pending boolean DEFAULT false)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_org uuid := public.current_user_organization_id();
  v_id uuid := p_mandate_id;
  v_data jsonb;
  v_cols text;
  v_status text;
  v_old jsonb;
  v_new jsonb;
  v_old_ch jsonb := '{}'::jsonb;
  v_new_ch jsonb := '{}'::jsonb;
  v_labels text[] := '{}'::text[];
  v_ben_old jsonb;
  v_ben_new jsonb;
  k text;
  v_editable text[] := array[
    'beneficiary_id','mandate_type','priority','address_line_1','address_line_2','postal_code','city',
    'comments','description','sinister_type','defect_type','affected_rooms','covering_type','appliance_type',
    'installation_type','prerequisites','scheduled_date','slot_1_at','slot_2_at','slot_3_at',
    'secondary_contact_first_name','secondary_contact_last_name','secondary_contact_mobile','secondary_contact_phone',
    'location_type','residence_type','floor','entry_code','sms_alert_enabled','email_alert_enabled','symptoms','affected_surfaces','insurer_id','import_id','insurer_file_number',
    'requester_type','requester_company_name','requester_trade_name','requester_siret',
    'requester_contact_first_name','requester_contact_last_name','requester_contact_phone',
    'requester_contact_email','requester_logo_url'];
  v_editable_locked text[] := array[
    'secondary_contact_first_name','secondary_contact_last_name','secondary_contact_mobile','secondary_contact_phone',
    'scheduled_date','slot_1_at','slot_2_at','slot_3_at'];
  v_label jsonb := '{"beneficiary_id":"bénéficiaire (coordonnées)","mandate_type":"type de mandat","priority":"priorité",
    "address_line_1":"adresse","address_line_2":"complément d''adresse","postal_code":"code postal","city":"ville",
    "comments":"commentaires","description":"description","sinister_type":"type de sinistre","defect_type":"désordre",
    "affected_rooms":"pièces","covering_type":"revêtement","appliance_type":"appareils","installation_type":"installation",
    "prerequisites":"prérequis","scheduled_date":"date prévue","slot_1_at":"créneau 1","slot_2_at":"créneau 2","slot_3_at":"créneau 3",
    "secondary_contact_first_name":"prénom du second contact","secondary_contact_last_name":"nom du second contact",
    "secondary_contact_mobile":"mobile du second contact","secondary_contact_phone":"téléphone du second contact",
    "location_type":"type de lieu","residence_type":"type de logement","floor":"étage","entry_code":"code d''entrée",
    "sms_alert_enabled":"alerte SMS","email_alert_enabled":"alerte e-mail","symptoms":"symptômes","affected_surfaces":"parois",
    "insurer_id":"assureur","import_id":"import","insurer_file_number":"n° de dossier","requester_type":"organisme demandeur",
    "requester_company_name":"raison sociale","requester_trade_name":"dénomination","requester_siret":"SIRET",
    "requester_contact_first_name":"prénom du contact demandeur","requester_contact_last_name":"nom du contact demandeur",
    "requester_contact_phone":"téléphone du contact demandeur","requester_contact_email":"e-mail du contact demandeur",
    "requester_logo_url":"logo du demandeur"}'::jsonb;
begin
  if not public.is_manager() then raise exception 'Réservé aux gestionnaires'; end if;

  if v_id is not null then
    select to_jsonb(m), m.status::text into v_old, v_status from public.mandates m where m.id = v_id and m.insurance_org_id = v_org for update;
    if v_old is null then raise exception 'Mandat introuvable dans votre organisation'; end if;
    if v_status in ('closed', 'cancelled') then raise exception 'Ce mandat est archivé : il n''est plus modifiable'; end if;
    select jsonb_build_object('téléphone 1', b.mobile_phone, 'téléphone 2', b.landline_phone, 'e-mail', b.email) into v_ben_old
      from public.beneficiaries b where b.id = (v_old->>'beneficiary_id')::uuid;
  end if;

  select coalesce(jsonb_object_agg(key, value), '{}'::jsonb) into v_data
    from jsonb_each(coalesce(p_data, '{}'::jsonb))
   where key = any(v_editable) and value not in ('null'::jsonb, '""'::jsonb);

  if v_id is not null and v_status <> 'draft' then
    select coalesce(jsonb_object_agg(key, value), '{}'::jsonb) into v_data
      from jsonb_each(v_data) where key = any(v_editable_locked);
  end if;

  if v_data ? 'insurer_id' and not exists (select 1 from public.insurers where id = (v_data->>'insurer_id')::uuid and organization_id = v_org) then
    raise exception 'Assureur introuvable dans votre organisation';
  end if;
  if v_data ? 'import_id' and not exists (select 1 from public.mandate_imports where id = (v_data->>'import_id')::uuid and organization_id = v_org) then
    raise exception 'Import introuvable';
  end if;

  if (v_id is null or v_status = 'draft') and v_data->>'beneficiary_id' is null and jsonb_typeof(p_data->'beneficiary') = 'object' then
    v_data := v_data || jsonb_build_object('beneficiary_id', public.resolve_beneficiary(p_data->'beneficiary'));
  end if;

  if v_id is not null and jsonb_typeof(p_data->'beneficiary') = 'object' and (v_old->>'beneficiary_id') is not null then
    update public.beneficiaries b
       set mobile_phone = case when v_status = 'draft'
                                then coalesce(nullif(trim(coalesce(p_data->'beneficiary'->>'mobile_phone', '')), ''), b.mobile_phone)
                                else b.mobile_phone end, -- tél 1 figé hors brouillon (sécurité), seul le tél 2 reste modifiable
           landline_phone = coalesce(nullif(trim(coalesce(p_data->'beneficiary'->>'landline_phone', '')), ''), b.landline_phone),
           email = case when v_status = 'draft'
                         then coalesce(nullif(lower(trim(coalesce(p_data->'beneficiary'->>'email', ''))), ''), b.email)
                         else b.email end, -- e-mail figé hors brouillon (code de vérification de l'expert)
           updated_at = now()
     where b.id = (v_old->>'beneficiary_id')::uuid and b.organization_id = v_org;
  end if;

  if v_id is null then
    if v_data->>'mandate_type' is null then raise exception 'Le type de mandat est obligatoire'; end if;
    if v_data->>'address_line_1' is null then raise exception 'L''adresse est obligatoire'; end if;
    if v_data->>'beneficiary_id' is null then raise exception 'Le bénéficiaire est obligatoire'; end if;
    select string_agg(quote_ident(k2), ', ') into v_cols from jsonb_object_keys(v_data) k2;
    execute format(
      'insert into public.mandates (%1$s, insurance_org_id, created_by_user_id, status)
       select %1$s, $2, auth.uid(), ''draft'' from jsonb_populate_record(null::public.mandates, $1)
       returning id', v_cols)
      into v_id using v_data, v_org;
  else
    if v_status not in ('draft', 'new', 'drop_pending') then
      if coalesce(p_drop, false) or coalesce(p_pending, false) or cardinality(coalesce(p_list_ids, '{}')) > 0 then
        raise exception 'Ce mandat est déjà diffusé ou attribué : utilisez « Sauvegarder » (les boutons de diffusion sont réservés aux mandats en attente)';
      end if;
      v_data := v_data - 'mandate_type' - 'import_id';
      if v_status in ('assigned', 'planning', 'in_progress', 'waiting_report') then
        v_data := v_data - 'slot_1_at' - 'slot_2_at' - 'slot_3_at' - 'scheduled_date';
      end if;
    end if;
    if v_data <> '{}'::jsonb then
      select string_agg(quote_ident(k2), ', ') into v_cols from jsonb_object_keys(v_data) k2;
      execute format(
        'update public.mandates m set (%1$s) = (select %1$s from jsonb_populate_record(m, $1)) where m.id = $2', v_cols)
        using v_data, v_id;
      select to_jsonb(m) into v_new from public.mandates m where m.id = v_id;
      foreach k in array (select array_agg(x) from jsonb_object_keys(v_data) x) loop
        if (v_old -> k) is distinct from (v_new -> k) then
          v_old_ch := v_old_ch || jsonb_build_object(k, v_old -> k);
          v_new_ch := v_new_ch || jsonb_build_object(k, v_new -> k);
          v_labels := v_labels || coalesce(v_label ->> k, k);
        end if;
      end loop;
    end if;
    select jsonb_build_object('téléphone 1', b.mobile_phone, 'téléphone 2', b.landline_phone, 'e-mail', b.email) into v_ben_new
      from public.beneficiaries b join public.mandates m on m.beneficiary_id = b.id where m.id = v_id;
    for k in select jsonb_object_keys(coalesce(v_ben_new, '{}'::jsonb)) loop
      if (v_ben_old -> k) is distinct from (v_ben_new -> k) then
        v_old_ch := v_old_ch || jsonb_build_object('bénéficiaire ' || k, v_ben_old -> k);
        v_new_ch := v_new_ch || jsonb_build_object('bénéficiaire ' || k, v_ben_new -> k);
        v_labels := v_labels || ('bénéficiaire : ' || k);
      end if;
    end loop;
    if cardinality(v_labels) > 0 then
      insert into public.activity_logs (user_id, organization_id, entity_type, entity_id, action, old_values_json, new_values_json)
      values (auth.uid(), v_org, 'mandate', v_id, 'mandate_updated', v_old_ch,
              v_new_ch || jsonb_build_object('comment', 'Modifié : ' || array_to_string(v_labels, ', ')));
    end if;
  end if;

  perform public.check_mandate_requester(v_id);

  if cardinality(coalesce(p_list_ids, '{}')) > 0 then
    if exists (select 1 from unnest(p_list_ids) x
                where not exists (select 1 from public.expert_lists l where l.id = x and l.organization_id = v_org and l.is_active)) then
      raise exception 'Liste introuvable dans votre organisation';
    end if;
    perform public.drop_mandate(v_id, p_list_ids);
  elsif coalesce(p_drop, false) then
    perform public.drop_mandate(v_id);
  elsif coalesce(p_pending, false) then
    select status into v_status from public.mandates where id = v_id;
    if v_status in ('draft', 'new') then perform public.transition_mandate_status(v_id, 'drop_pending'); end if;
  end if;
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.expert_lists_page_data()
 RETURNS jsonb
 LANGUAGE plpgsql
 VOLATILE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_org uuid := public.current_user_organization_id();
begin
  if not coalesce(public.is_supervisor(), false) then
    raise exception 'Réservé au superviseur' using errcode = '42501';
  end if;
  if not public.is_manager() then raise exception 'Réservé aux gestionnaires'; end if;
  return jsonb_build_object(
    'lists', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', l.id, 'name', l.name, 'description', l.description, 'color', l.color,
               'auto_rule', l.auto_rule, 'is_auto', l.auto_rule is not null,
               'member_ids', coalesce((select jsonb_agg(m.expert_id) from public.expert_list_members m where m.list_id = l.id), '[]'::jsonb),
               'member_count', (select count(*) from public.expert_list_members m where m.list_id = l.id))
             order by l.auto_rule is not null, l.name)
        from public.expert_lists l where l.organization_id = v_org and l.is_active), '[]'::jsonb),
    'experts', public.manual_assignment_data(array['00000000-0000-0000-0000-000000000000']::uuid[])->'experts');
end $function$;

CREATE OR REPLACE FUNCTION public.kpi_page_data()
 RETURNS jsonb
 LANGUAGE plpgsql
 VOLATILE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_manager() then raise exception 'Réservé aux gestionnaires'; end if;
  if not public.is_supervisor() then raise exception 'Réservé au superviseur' using errcode = '42501'; end if;
  return jsonb_build_object(
    'catalog', public.kpi_catalog(),
    'favorites', coalesce((select jsonb_agg(kpi_code) from public.kpi_favorites where user_id = auth.uid()), '[]'::jsonb),
    'experts', public.manual_assignment_data(array['00000000-0000-0000-0000-000000000000']::uuid[])->'experts',
    'lists', public.expert_lists_page_data()->'lists');
end $function$;

CREATE OR REPLACE FUNCTION public.resume_mandate(p_mandate_id uuid, p_new_status text DEFAULT NULL::text, p_motif text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_status  mandate_status;
  v_expert  uuid;
  v_lists   uuid[];
  v_prev    text;
  v_target  mandate_status;
begin
  if not public.is_manager() then raise exception 'Réservé aux gestionnaires'; end if;
  if not public.is_supervisor() then raise exception 'Réservé au superviseur' using errcode = '42501'; end if;

  select status, assigned_expert_id, target_list_ids into v_status, v_expert, v_lists
    from public.mandates where id = p_mandate_id;
  if not found then raise exception 'Mandat introuvable'; end if;
  if v_status <> 'suspended' then
    raise exception 'Le mandat % n''est pas suspendu', (select reference from public.mandates where id = p_mandate_id);
  end if;

  select old_values_json->>'status' into v_prev
    from public.activity_logs
   where entity_type = 'mandate' and entity_id = p_mandate_id and action = 'status_transition'
     and new_values_json->>'status' = 'suspended'
   order by created_at desc limit 1;

  if v_prev in ('assigned','in_progress') and v_expert is not null then
    perform public.transition_mandate_status(p_mandate_id, 'assigned', v_expert,
              coalesce(nullif(p_motif, ''), 'Suspension levée'), 'manual');
    v_target := 'assigned';
  elsif v_prev in ('dropped','redrop') then
    v_target := v_prev::mandate_status;
    perform public.transition_mandate_status(p_mandate_id, v_target, null,
              coalesce(nullif(p_motif, ''), 'Suspension levée'), 'manual', nullif(v_lists, '{}'));
  else
    v_target := 'drop_pending';
    perform public.transition_mandate_status(p_mandate_id, v_target, null, coalesce(nullif(p_motif, ''), 'Suspension levée'));
  end if;

  return v_target::text;
end $function$;
