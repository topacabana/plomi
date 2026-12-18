#!/usr/bin/env python3
"""Contrôle statique des Edge Functions (CI) :
1. chaque dossier de supabase/functions/ est déclaré dans config.toml (verify_jwt explicite), sauf les dossiers
   « non déployés » listés ci-dessous (aucun) ;
2. chaque fonction ouverte sans JWT (verify_jwt = false) contient son propre contrôle d'accès :
   jeton du coffre vérifié en base (cron_token_ok / *_pending), jeton client haché, ou code de lien court.
"""
import os, re, sys
racine = os.path.join(os.path.dirname(__file__), "..", "supabase")
cfg = open(os.path.join(racine, "config.toml"), encoding="utf-8").read()
conf = dict(re.findall(r"\[functions\.([\w-]+)\]\s*\nverify_jwt\s*=\s*(\w+)", cfg))
NON_DEPLOYEES: set[str] = set()  # dossiers présents mais volontairement non déployés (aucun depuis le 18/12/2026)
CONTROLES = [r"cron_token_ok", r"_pending\",\s*\{\s*p_token", r"completion_token|token_hash|p_token", r"\[A-Za-z0-9\]\{10\}"]
erreurs = []
dossiers = sorted(d for d in os.listdir(os.path.join(racine, "functions"))
                  if os.path.isfile(os.path.join(racine, "functions", d, "index.ts")))
for d in dossiers:
    if d in NON_DEPLOYEES:
        continue
    if d not in conf:
        erreurs.append(f"{d} : verify_jwt non déclaré dans config.toml")
        continue
    if conf[d] == "false":
        src = open(os.path.join(racine, "functions", d, "index.ts"), encoding="utf-8").read()
        if not any(re.search(c, src) for c in CONTROLES):
            erreurs.append(f"{d} : ouverte sans JWT et sans contrôle d'accès reconnu")
ouvertes = sorted(d for d, v in conf.items() if v == "false")
print(f"Edge Functions : {len(dossiers)} dossiers, {len(conf)} déclarées, ouvertes sans JWT : {', '.join(ouvertes)}")
for e in erreurs:
    print("ERREUR " + e)
sys.exit(1 if erreurs else 0)
