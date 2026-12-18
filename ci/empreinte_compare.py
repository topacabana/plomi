#!/usr/bin/env python3
"""Compare l'empreinte de la base reconstruite par la CI (stdin, sortie de ci/empreinte.sql en TSV)
avec l'empreinte relevée en production (ci/empreinte_production.tsv). Échoue au moindre écart :
le dépôt doit reconstruire exactement la base de production."""
import os, sys
def lire(lignes):
    d = {}
    for l in lignes:
        l = l.rstrip("\n")
        if not l or l.startswith("#"):
            continue
        t, n, e = l.split("\t")
        d[(t, n)] = e
    return d
prod = lire(open(os.path.join(os.path.dirname(__file__), "empreinte_production.tsv"), encoding="utf-8"))
ci = lire(sys.stdin)
manque = sorted(k for k in prod if k not in ci)
en_trop = sorted(k for k in ci if k not in prod)
differe = sorted(k for k in prod if k in ci and prod[k] != ci[k])
for titre, liste in (("absent du dépôt (existe en production)", manque),
                     ("absent de la production (existe dans le dépôt)", en_trop),
                     ("différent entre dépôt et production", differe)):
    for t, n in liste:
        print(f"ÉCART {titre} : {t} {n}")
total = len(manque) + len(en_trop) + len(differe)
print(f"Dépôt / production : {len(prod)} objets comparés, {total} écart(s).")
sys.exit(1 if total else 0)
