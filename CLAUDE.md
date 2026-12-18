# Règles de travail PLOMI

## Migrations Supabase : la CI avant la production (règle du 11/12/2026)

Toute modification de la base suit cet ordre, sans exception :

1. Écrire la migration dans `supabase/migrations/` et ses tests pgTAP dans `supabase/tests/`.
2. Committer et pousser sur `main`.
3. Attendre que la CI « CI base de données » soit **verte** (`gh run list -L 1`).
4. Seulement ensuite, appliquer la migration en production (projet Supabase `ybbzfedbdjgcahqajltm`).
5. Vérifier en production (requête de contrôle ou logs).
6. Relever l'empreinte de la production (`ci/empreinte.sql`, en lecture seule) dans `ci/empreinte_production.tsv`,
   mettre à jour sa ligne `version-production`, committer. La CI vérifie ensuite que le dépôt reconstruit
   exactement la production (règle du 18/12/2026).

Si la CI est rouge : on corrige et on repousse, on n'applique rien en production.
Avant d'appliquer, expliquer à Thomas ce que fait la migration et si elle est risquée.

## Autres règles

- Répondre en français.
- WeWeb : workflows natifs uniquement, pas de nouveau JavaScript. Thomas publie lui-même.
- Aucun secret (clé, mot de passe) dans le chat ni dans le code ; les rotations se font dans le Vault.
- Suppressions définitives : toujours demander confirmation.
- Tests d'écriture en production autorisés, avec nettoyage ensuite.
- Commits : terminer par les lignes `Co-Authored-By` et `Claude-Session` de la session.
