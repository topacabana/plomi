-- Mandat côté gestionnaire : hors brouillon, l'e-mail du bénéficiaire n'est plus modifiable
-- (c'est par lui que part le code de vérification de l'expert). Même règle que le téléphone 1.
do $do$
declare d text;
begin
  d := replace(pg_get_functiondef('public.save_mandate_form'::regproc),
    $x$email = coalesce(nullif(lower(trim(coalesce(p_data->'beneficiary'->>'email', ''))), ''), b.email),$x$,
    $x$email = case when v_status = 'draft'
                         then coalesce(nullif(lower(trim(coalesce(p_data->'beneficiary'->>'email', ''))), ''), b.email)
                         else b.email end, -- e-mail figé hors brouillon (code de vérification de l'expert)$x$);
  execute d;
end $do$;
