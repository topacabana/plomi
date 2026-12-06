-- Mandat côté gestionnaire : hors brouillon, le téléphone 1 du bénéficiaire n'est plus modifiable
-- (sécurité : personne mal intentionnée ou erreur de manipulation). Seul le téléphone 2 reste modifiable.
do $do$
declare d text;
begin
  d := pg_get_functiondef('public.save_mandate_form'::regproc);
  d := replace(d,
    $x$set mobile_phone = coalesce(nullif(trim(coalesce(p_data->'beneficiary'->>'mobile_phone', '')), ''), b.mobile_phone),$x$,
    $x$set mobile_phone = case when v_status = 'draft'
                                then coalesce(nullif(trim(coalesce(p_data->'beneficiary'->>'mobile_phone', '')), ''), b.mobile_phone)
                                else b.mobile_phone end, -- tél 1 figé hors brouillon (sécurité), seul le tél 2 reste modifiable$x$);
  execute d;
end $do$;
