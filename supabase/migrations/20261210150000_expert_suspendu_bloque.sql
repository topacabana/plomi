-- 10/12/2026 — Un expert suspendu est bloqué sur tous ses mandats jusqu'à la levée de la suspension.
-- La suspension remet déjà en Liste de drop ses mandats non engagés (20261210120000). Ceux qu'il a
-- commencés lui restent attribués, mais il ne peut plus les ouvrir, les démarrer, y ajouter des médias
-- ni envoyer de rapport. Quand un gestionnaire lève la suspension, il les reprend où il en était.

create or replace function public.expert_assert_not_suspended()
returns void language plpgsql stable security definer set search_path to 'public'
as $function$
begin
  if exists (select 1 from public.experts
              where id = public.current_expert_id() and status_experts = 'suspendu') then
    raise exception 'Compte suspendu : vos mandats sont bloqués jusqu''au contrôle d''un gestionnaire'
      using errcode = '42501';
  end if;
end
$function$;
revoke all on function public.expert_assert_not_suspended() from public, anon;
grant execute on function public.expert_assert_not_suspended() to authenticated;

do $patch$
declare f text; d text; n text;
begin
  foreach f in array array['expert_engage_mandate','expert_launch_data','expert_start_mandate','expert_submit_report',
                           'expert_send_report','expert_media_save','expert_media_delete','expert_media_duplicate',
                           'expert_presence_discharge','expert_record_destructive_consent'] loop
    select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where s.nspname = 'public' and p.proname = f;
    if d is null then raise exception 'Fonction % introuvable', f; end if;
    if position('expert_assert_not_suspended' in d) > 0 then continue; end if;
    n := regexp_replace(d, '(\n\s*begin\s*\n)', E'\\1  perform public.expert_assert_not_suspended();\n', 'i');
    if n = d then raise exception 'Patch % : begin introuvable', f; end if;
    execute n;
  end loop;
end
$patch$;
