"""Analyse statique bloquante : échoue si `supabase db lint` remonte une erreur ou un avertissement
qui n'est pas dans la liste des exceptions justifiées ci-dessous.
Usage : supabase db lint --schema public --level warning | python3 ci/lint_check.py"""
import json, sys

# Paramètres inutilisés gardés volontairement : l'application les envoie encore,
# les retirer changerait la signature de la fonction et casserait l'appel.
TOLERES = {
    ("public.coverage_dashboard", 'unused parameter "p_radius_km"'),
    ("public.resume_mandate", 'unused parameter "p_new_status"'),
}

texte = sys.stdin.read()
print(texte)
debut = texte.find("[")
if debut < 0:
    print("Analyse statique : aucune remarque.")
    sys.exit(0)
rapport, _ = json.JSONDecoder().raw_decode(texte[debut:])
bloquants = [(f["function"], i["level"], i["message"])
             for f in rapport for i in f["issues"]
             if (f["function"], i["message"]) not in TOLERES]
for b in bloquants:
    print("BLOQUANT :", *b)
print(f"Analyse statique : {len(bloquants)} remarque(s) bloquante(s), {len(TOLERES)} tolérée(s).")
sys.exit(1 if bloquants else 0)
