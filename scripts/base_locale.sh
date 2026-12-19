#!/usr/bin/env bash
# Base PLOMI en local, dans Docker, construite exactement comme dans la CI.
#   1. démarre Supabase en conteneurs (Postgres, Auth, Storage, Studio…) ;
#   2. reconstruit la base depuis le dépôt (instantané du 08/11 + migrations suivantes + jeu de test) ;
#   3. lance les tests pgTAP ;
#   4. affiche les adresses (dont Studio, le tableau de bord de la base locale).
# Rien ne touche la production : tout se passe sur ce poste. Ne jamais lancer « supabase db push » ni « supabase link ».
# Usage, depuis le dossier du dépôt : bash scripts/base_locale.sh        (arrêt : supabase stop)
set -euo pipefail
cd "$(dirname "$0")/.."

manque=0
for outil in docker supabase psql python3; do
  if ! command -v "$outil" >/dev/null 2>&1; then echo "Outil manquant : $outil"; manque=1; fi
done
[[ $manque == 0 ]] || { echo "Installe les outils manquants (voir README, « Base locale »), puis relance."; exit 1; }
docker info >/dev/null 2>&1 || { echo "Docker ne répond pas : ouvre Docker Desktop, attends la baleine fixe, puis relance."; exit 1; }

# Les migrations antérieures au 08/11/2026 ne se rejouent pas sur une base vide : on les met de côté
# le temps du démarrage, et on les remet en place quoi qu'il arrive (même en cas d'erreur).
cote="$(mktemp -d)"
remettre() { if compgen -G "$cote/*.sql" >/dev/null; then mv "$cote"/*.sql supabase/migrations/; fi; rmdir "$cote" 2>/dev/null || true; }
trap remettre EXIT

echo "→ Démarrage de Supabase en conteneurs (plusieurs minutes la première fois : téléchargement des images)"
supabase stop --no-backup >/dev/null 2>&1 || true
mv supabase/migrations/*.sql "$cote"/
supabase start -x imgproxy,realtime,edge-runtime,logflare,vector,supavisor
remettre
trap - EXIT

echo "→ Reconstruction de la base depuis le dépôt"
bash ci/build_db.sh "postgresql://postgres:postgres@127.0.0.1:54322/postgres"

echo "→ Tests pgTAP"
supabase test db

echo
echo "→ Conteneurs en marche :"
docker ps --format '  {{.Names}}  ({{.Status}})'
echo
supabase status
echo
echo "Ouvre l'adresse « Studio URL » ci-dessus dans ton navigateur pour voir la base locale."
echo "Pour tout arrêter : supabase stop"
