#!/usr/bin/env bash
# Test de concurrence (19/12/2026) : un expert ne doit pas obtenir deux mandats en les prenant au même instant.
# Deux connexions de la même experte (Sophie) prennent chacune un mandat différent ; la première garde sa
# transaction ouverte 3 s. Attendu : la seconde attend, puis est refusée (« Vous avez déjà un mandat »).
# Lancé par la CI après les tests pgTAP, sur la base jetable (les données créées ici ne sont pas annulées).
set -euo pipefail
DB="${1:-postgresql://postgres:postgres@127.0.0.1:54322/postgres}"
SOPHIE_USER=b0000000-0000-4000-8000-000000000003
SOPHIE_EXPERT=c0000000-0000-4000-8000-000000000001
GEST_A=b0000000-0000-4000-8000-000000000001
M1=e0000000-0000-4000-8000-000000000001
M2=e0000000-0000-4000-8000-000000000002

psql "$DB" -v ON_ERROR_STOP=1 -q -X <<SQL
begin;
select tests.seed();
select tests.as_user('$GEST_A');
select public.drop_mandate('$M1');
select public.drop_mandate('$M2');
commit;
SQL

# Connexion A : prend M1 et garde la transaction ouverte 3 s
psql "$DB" -v ON_ERROR_STOP=1 -q -X > /tmp/prise_a.log 2>&1 <<SQL &
begin;
select tests.as_user('$SOPHIE_USER');
select public.expert_claim_mandate('$M1');
select pg_sleep(3);
commit;
SQL
PID_A=$!
sleep 1

# Connexion B : prend M2 pendant que A n'a pas encore validé
set +e
psql "$DB" -v ON_ERROR_STOP=1 -q -X > /tmp/prise_b.log 2>&1 <<SQL
begin;
select tests.as_user('$SOPHIE_USER');
select public.expert_claim_mandate('$M2');
commit;
SQL
CODE_B=$?
set -e
wait $PID_A

NB=$(psql "$DB" -X -tA -c "select count(*) from public.mandates where assigned_expert_id = '$SOPHIE_EXPERT' and status in ('assigned','in_progress')")
echo "Connexion A :"; cat /tmp/prise_a.log
echo "Connexion B (code $CODE_B) :"; cat /tmp/prise_b.log
echo "Mandats attribués à l'experte : $NB"
if [[ $CODE_B -ne 0 ]] && grep -q "Vous avez déjà un mandat" /tmp/prise_b.log && [[ $NB -eq 1 ]]; then
  echo "OK : la seconde prise simultanée est refusée, un seul mandat attribué."
else
  echo "ÉCHEC : l'experte a pu prendre deux mandats en même temps."; exit 1
fi
