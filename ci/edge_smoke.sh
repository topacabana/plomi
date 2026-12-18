#!/usr/bin/env bash
# Contrôle des Edge Functions servies localement (CI) : le contrôle d'accès de chaque fonction répond comme prévu.
#  - les 15 fonctions protégées par JWT refusent un appel sans jeton ou avec un faux jeton (401) ;
#  - les 7 fonctions ouvertes refusent un jeton absent ou faux, et l'acceptent quand il est bon ;
#  - le lien court et la page client sans compte refusent les codes mal formés ou inconnus.
set -uo pipefail
B="http://127.0.0.1:54321/functions/v1"
DB="postgresql://postgres:postgres@127.0.0.1:54322/postgres"
echec=0; n=0
verifie() {  # libellé, code attendu, curl args...
  local lib="$1" attendu="$2"; shift 2
  local code; code=$(curl -s -o /tmp/rep.txt -w '%{http_code}' --max-time 60 "$@")
  n=$((n+1))
  if [[ "$code" == "$attendu" ]]; then echo "ok   $code  $lib"; else echo "ÉCHEC $code (attendu $attendu)  $lib : $(head -c 200 /tmp/rep.txt)"; echec=$((echec+1)); fi
}
# Attendre que les fonctions répondent
pret=0
for i in $(seq 1 120); do
  c=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$B/l?c=x")
  if [[ "$c" != "000" && "$c" != "502" && "$c" != "503" ]]; then pret=1; break; fi
  sleep 3
done
[[ $pret == 1 ]] || { echo "ÉCHEC : les fonctions ne répondent pas (dernier code $c)"; exit 1; }

for f in expert-account expert-archive-pdf expert-fiche-pdf generate-history-pdf generate-mandates-pdf generate-report-pdf \
         import-report-pdf insurer-logo-upload invite-expert kpi-report-pdf manage-manager manager-sheet-pdf \
         mandates-export-xlsx presence-verification sign-report-media; do
  verifie "$f sans jeton" 401 -X POST "$B/$f" -H 'Content-Type: application/json' -d '{}'
  verifie "$f faux jeton" 401 -X POST "$B/$f" -H 'Authorization: Bearer faux.jeton.signe' -H 'Content-Type: application/json' -d '{}'
done

for f in beneficiary-mail freeze-mandate-pdf purge-storage geocode-addresses; do
  verifie "$f sans jeton du coffre" 401 -X POST "$B/$f" -H 'Content-Type: application/json' -d '{}'
  verifie "$f faux jeton du coffre" 401 -X POST "$B/$f" -H 'Content-Type: application/json' -d '{"token":"faux"}'
done
verifie "travel-times faux jeton du coffre" 403 -X POST "$B/travel-times" -H 'Content-Type: application/json' -d '{"token":"faux"}'
verifie "freeze-mandate-pdf faux jeton + mandat ciblé" 401 -X POST "$B/freeze-mandate-pdf" -H 'Content-Type: application/json' \
  -d '{"token":"faux","mandate_id":"00000000-0000-4000-8000-000000000000"}'

# Le bon jeton ouvre la porte (sinon la porte serait simplement toujours fermée)
JETON="ci-$(openssl rand -hex 12)"
psql "$DB" -qAt -c "select vault.create_secret('$JETON', 'travel_cron_token');" >/dev/null
verifie "purge-storage bon jeton (file vide)" 200 -X POST "$B/purge-storage" -H 'Content-Type: application/json' -d "{\"token\":\"$JETON\"}"
verifie "beneficiary-mail bon jeton (clé Brevo absente en CI)" 503 -X POST "$B/beneficiary-mail" -H 'Content-Type: application/json' -d "{\"token\":\"$JETON\"}"
grep -q 'BREVO_API_KEY' /tmp/rep.txt || { echo "ÉCHEC beneficiary-mail : le jeton n'a pas été accepté ($(head -c 200 /tmp/rep.txt))"; echec=$((echec+1)); }

verifie "l : code mal formé" 400 "$B/l?c=abc"
verifie "l : code inconnu" 404 "$B/l?c=ABCDEFGHIJ"
verifie "mandate-completion : demande sans compte" 401 -X POST "$B/mandate-completion" -H 'Content-Type: application/json' \
  -d '{"action":"request","mandate_id":"00000000-0000-4000-8000-000000000000"}'
verifie "mandate-completion : méthode GET" 405 "$B/mandate-completion"
verifie "mandate-completion : jeton inconnu (réponse sans donnée)" 200 -X POST "$B/mandate-completion" -H 'Content-Type: application/json' \
  -d '{"action":"get","token":"jetoninconnu000000000000000"}'
grep -q '"ok":false' /tmp/rep.txt || { echo "ÉCHEC mandate-completion : un jeton inconnu renvoie des données"; echec=$((echec+1)); }

echo "Edge Functions : $((n-echec))/$n contrôles conformes"
exit $echec
