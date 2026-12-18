#!/usr/bin/env bash
# Reconstruit la base PLOMI sur une base Supabase vide, puis charge le jeu de données des tests.
#   1. extensions ;
#   2. instantané du schéma de production du 08/11/2026 (supabase/schema, remis en ordre par build_baseline.py) ;
#   3. rejeu de toutes les migrations postérieures à l'instantané (ci/BASELINE), dans l'ordre ;
#   4. jeu de données des tests (ci/fixtures.sql).
# Comparaison dépôt / production : juste après la dernière migration déjà appliquée en production
# (ligne « version-production » de ci/empreinte_production.tsv), l'empreinte du schéma reconstruit doit être
# identique à celle relevée en production. Les migrations suivantes, pas encore en production, sont rejouées ensuite.
# Usage : bash ci/build_db.sh "postgresql://postgres:postgres@127.0.0.1:54322/postgres"
set -euo pipefail
DB="${1:?URL de la base attendue}"
cd "$(dirname "$0")/.."
PSQL=(psql "$DB" -v ON_ERROR_STOP=1 -q -X)
CUTOFF="$(tr -d '[:space:]' < ci/BASELINE)"
VPROD="$(sed -n 's/^# version-production: *//p' ci/empreinte_production.tsv | tr -d '[:space:]')"
compare() {
  echo "::group::Comparaison dépôt / production (état de la production : ${VPROD})"
  "${PSQL[@]}" -AtF $'\t' -f ci/empreinte.sql | python3 ci/empreinte_compare.py
  echo "::endgroup::"
}
compare_fait=0

echo "::group::Extensions"
"${PSQL[@]}" -f supabase/schema/00_extensions.sql
echo "::endgroup::"

echo "::group::Instantané du schéma (${CUTOFF})"
python3 ci/build_baseline.py /tmp/plomi_baseline.sql
"${PSQL[@]}" -f /tmp/plomi_baseline.sql
echo "::endgroup::"

echo "::group::Migrations postérieures"
n=0
for f in $(ls supabase/migrations | awk -v c="${CUTOFF}_~" '$0 > c' | sort); do
  echo "→ $f"
  "${PSQL[@]}" -f "supabase/migrations/$f"
  n=$((n+1))
  if [[ "${f%%_*}" == "$VPROD" ]]; then echo "::endgroup::"; compare; compare_fait=1; echo "::group::Migrations pas encore en production"; fi
done
echo "$n migrations rejouées"
echo "::endgroup::"
[[ $compare_fait == 1 ]] || { echo "ÉCHEC : la migration ${VPROD} (version-production) est introuvable dans le dépôt"; exit 1; }

echo "::group::Jeu de données des tests"
"${PSQL[@]}" -f ci/fixtures.sql
echo "::endgroup::"

"${PSQL[@]}" -At -c "select 'Base reconstruite : ' || (select count(*) from pg_tables where schemaname='public') || ' tables, '
  || (select count(*) from pg_proc where pronamespace='public'::regnamespace) || ' fonctions, '
  || (select count(*) from pg_policies where schemaname='public') || ' règles RLS'"
