-- Test 80 : la suppression du profil expert est refusée tant qu'un mandat est en cours
-- (statuts assigned, in_progress, planning). Témoin : sans mandat en cours, elle est acceptée.
-- Tout s'exécute dans une transaction annulée (rollback) : aucune donnée n'est modifiée.
-- Compte : expert de démonstration (Sophie Delorme).
begin;
create temp table t80(cas text, resultat text) on commit drop;
do $$
declare v_m uuid; s text; v_res text;
begin
  select id into v_m from mandates where assigned_expert_id is null order by created_at desc limit 1;
  foreach s in array array['assigned','in_progress','planning',''] loop
    v_res := null;
    begin
      if s <> '' then
        update mandates set assigned_expert_id='00000004-0000-4000-8000-000000000001', status=s::mandate_status where id=v_m;
      end if;
      perform set_config('request.jwt.claims', json_build_object('sub','c5f368d4-4679-4d62-b04d-5d297330a2cc','role','authenticated')::text, true);
      perform set_config('role','authenticated', true);
      begin
        perform public.expert_delete_profile();
        v_res := 'suppression ACCEPTÉE';
      exception when others then v_res := 'suppression REFUSÉE : '||sqlerrm;
      end;
      perform set_config('role','postgres', true);
      raise exception 'annule';
    exception when others then
      perform set_config('role','postgres', true);
      if sqlerrm <> 'annule' then v_res := 'préparation impossible : '||sqlerrm; end if;
    end;
    insert into t80 values (coalesce(nullif('mandat '||s,'mandat '),'aucun mandat en cours (témoin)'), v_res);
  end loop;
end $$;
select * from t80;
rollback;
-- Résultat du 29/11/2026 : assigned / in_progress / planning → REFUSÉE
-- (« Terminez ou abandonnez vos mandats en cours… ») ; témoin → ACCEPTÉE.
