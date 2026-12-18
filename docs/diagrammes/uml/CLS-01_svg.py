"""CLS-01 (1/2 et 2/2) dans le style de STM-01 : SVG dessiné à la main."""
import html, sys

BLUE, GREY, ORANGE = "#1e3a8a", "#64748b", "#d97706"
LH, HEAD, PAD = 22, 42, 10


def esc(s):
    return html.escape(s, quote=False)


class Canvas:
    def __init__(self, w, h, title):
        self.w, self.h, self.o = w, h, []
        A = self.o.append
        A(f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">')
        A("""<defs><style>
 text{font-family:Inter,'DejaVu Sans',sans-serif}
 .t{font-size:24px;font-weight:600;fill:#111827}
 .h{font-size:17px;font-weight:700;fill:#111827}
 .st{font-size:13px;font-style:italic;fill:#475569}
 .a{font-size:14.5px;fill:#1f2937}
 .m{font-size:14.5px;fill:#1e3a8a}
 .l{font-size:14px;fill:#1f2937}
 .k{font-size:14px;font-weight:600;fill:#1e3a8a}
 .no{font-size:14px;fill:#1f2937}
</style>
<marker id="dia" viewBox="0 0 20 12" refX="0" refY="6" markerWidth="20" markerHeight="12" orient="auto-start-reverse"><path d="M0,6 L10,0 L20,6 L10,12 z" fill="#1e3a8a"/></marker>
</defs>""")
        A(f'<rect width="{w}" height="{h}" fill="#fff"/>')
        A(f'<text x="{w/2}" y="42" text-anchor="middle" class="t">{esc(title)}</text>')
        self.boxes = {}

    def cls(self, key, cx, top, w, name, attrs=(), methods=(), stereo=None, ghost=False):
        A = self.o.append
        hh = HEAD + (16 if stereo else 0)
        h = hh + (PAD * 2 + LH * len(attrs) if attrs else 0) + (PAD * 2 + LH * len(methods) if methods else 0)
        x = cx - w / 2
        stroke = GREY if ghost else BLUE
        dash = ' stroke-dasharray="7 5"' if ghost else ""
        A(f'<rect x="{x}" y="{top}" width="{w}" height="{h}" rx="12" fill="#fff" stroke="{stroke}" stroke-width="2"{dash}/>')
        A(f'<path d="M{x+1},{top+hh} L{x+1},{top+12} Q{x+1},{top+1} {x+12},{top+1} L{x+w-12},{top+1} Q{x+w-1},{top+1} {x+w-1},{top+12} L{x+w-1},{top+hh} Z" fill="{"#f1f5f9" if ghost else "#eef2ff"}"/>')
        if stereo:
            A(f'<text x="{cx}" y="{top+22}" text-anchor="middle" class="st">« {esc(stereo)} »</text>')
            A(f'<text x="{cx}" y="{top+44}" text-anchor="middle" class="h">{esc(name)}</text>')
        else:
            A(f'<text x="{cx}" y="{top+27}" text-anchor="middle" class="h">{esc(name)}</text>')
        y = top + hh
        if attrs or methods:
            A(f'<line x1="{x}" y1="{y}" x2="{x+w}" y2="{y}" stroke="{stroke}" stroke-width="1.5"/>')
        if attrs:
            for i, a in enumerate(attrs):
                A(f'<text x="{x+14}" y="{y+PAD+16+LH*i}" class="a">{esc(a)}</text>')
            y += PAD * 2 + LH * len(attrs)
        if methods:
            A(f'<line x1="{x}" y1="{y}" x2="{x+w}" y2="{y}" stroke="{stroke}" stroke-width="1" stroke-dasharray="4 3"/>')
            for i, m in enumerate(methods):
                A(f'<text x="{x+14}" y="{y+PAD+16+LH*i}" class="m">{esc(m)}</text>')
        b = dict(x=x, y=top, w=w, h=h, cx=cx, cy=top + h / 2, r=x + w, b=top + h)
        self.boxes[key] = b
        return b

    def line(self, pts, comp=False, dashed=False, color=BLUE):
        d = "M" + " L".join(f"{x},{y}" for x, y in pts)
        mk = ' marker-start="url(#dia)"' if comp else ""
        da = ' stroke-dasharray="6 5"' if dashed else ""
        self.o.append(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="1.8"{da}{mk}/>')

    def txt(self, x, y, s, cls="l", anchor="start", bg=False):
        if bg:
            w = len(s) * 7.6
            x0 = x - w / 2 if anchor == "middle" else (x - w if anchor == "end" else x)
            self.o.append(f'<rect x="{x0-4}" y="{y-15}" width="{w+8}" height="21" fill="#fff"/>')
        self.o.append(f'<text x="{x}" y="{y}" text-anchor="{anchor}" class="{cls}">{esc(s)}</text>')

    def note(self, x, y, w, lines):
        h = 24 + 21 * len(lines)
        self.o.append(f'<path d="M{x},{y} L{x+w-18},{y} L{x+w},{y+18} L{x+w},{y+h} L{x},{y+h} Z" fill="#fffbeb" stroke="{ORANGE}" stroke-width="1.5"/>')
        for i, l in enumerate(lines):
            self.o.append(f'<text x="{x+14}" y="{y+26+21*i}" class="no">{esc(l)}</text>')
        return dict(x=x, y=y, w=w, h=h)

    def save(self, path):
        self.o[0] = self.o[0]
        self.o = [l if not l.startswith('<rect width=') else f'<rect width="{self.w}" height="100%" fill="#fff"/>' for l in self.o]
        self.o.append("</svg>")
        open(path, "w", encoding="utf8").write("\n".join(self.o))


# ---------------------------------------------------------------- CLS-01 (1/2)
c = Canvas(1460, 1010, "CLS-01 (1/2) — Acteurs, listes et attributions")
org = c.cls("org", 730, 80, 340, "Organisation", ["id : uuid", "nom : texte", "type : insurance | expert_company"])
r2 = org["b"] + 90
prof = c.cls("prof", 230, r2, 380, "UtilisateurProfil", ["id : uuid", "role : gestionnaire_assurance | expert", "prenom, nom : texte", "est_superviseur : booléen"])
lis = c.cls("lis", 660, r2, 280, "ListeExperts", ["nom : texte", "automatique : booléen", "regle : jsonb"])
man = c.cls("man", 1210, r2 + 20, 240, "Mandat", stereo="voir 2/2", ghost=True)
r3 = max(prof["b"], lis["b"]) + 110
notif = c.cls("notif", 230, r3, 300, "Notification", ["type, titre, message : texte", "lu : booléen"])
exp = c.cls("exp", 660, r3, 440, "Expert",
            ["id : uuid", "societe, siret : texte", "zone_couverte : texte", "statut : new | connecte | deconnecte | suspendu", "latitude, longitude : décimal"],
            ["+ prendreEnCharge(mandat, creneau)", "+ sEngager(mandat)  — « Commencer le rapport »", "+ commencerExpertise(mandat)", "+ envoyerRapport(mandat, pieces, synthese)", "+ abandonner(mandat, motif)"])
att = c.cls("att", 1210, r3 + 60, 450, "Attribution", ["type : automatic | manual | redrop | redrop_list", "statut : pending | accepted | refused | expired | cancelled", "date : horodatage"])

mid = org["b"] + 45
# Organisation -> UtilisateurProfil
c.line([(org["x"] + 40, org["b"]), (org["x"] + 40, mid), (prof["cx"], mid), (prof["cx"], prof["y"])])
c.txt(org["x"] + 48, org["b"] + 20, "1", "k"); c.txt(prof["cx"] + 8, prof["y"] - 8, "0..*", "k")
# Organisation -> ListeExperts
c.line([(660, org["b"]), (660, lis["y"])])
c.txt(668, org["b"] + 20, "1", "k"); c.txt(668, lis["y"] - 8, "0..*", "k")
# Organisation -> Mandat (émet)
c.line([(org["r"] - 40, org["b"]), (org["r"] - 40, mid), (man["cx"], mid), (man["cx"], man["y"])])
c.txt(org["r"] - 32, org["b"] + 20, "1", "k"); c.txt(man["cx"] + 8, man["y"] - 8, "0..*", "k")
c.txt((org["r"] + man["cx"]) / 2, mid - 8, "émet ▸", anchor="middle")
# ListeExperts -- Mandat (ciblées par le drop)
yy = man["cy"]
c.line([(lis["r"], yy), (man["x"], yy)])
c.txt(lis["r"] + 8, yy - 8, "*", "k"); c.txt(man["x"] - 8, yy - 8, "*", "k", anchor="end")
c.txt((lis["r"] + man["x"]) / 2, yy + 22, "ciblées par le drop", anchor="middle")
# ListeExperts -- Expert (membres)
c.line([(660, lis["b"]), (660, exp["y"])])
c.txt(668, lis["b"] + 20, "*", "k"); c.txt(668, exp["y"] - 8, "*", "k")
c.txt(652, (lis["b"] + exp["y"]) / 2 + 5, "membres", anchor="end")
# UtilisateurProfil -- Expert
c.line([(prof["r"], prof["b"] - 30), (exp["x"] + 40, prof["b"] - 30), (exp["x"] + 40, exp["y"])])
c.txt(prof["r"] + 8, prof["b"] - 38, "1", "k"); c.txt(exp["x"] + 48, exp["y"] - 8, "0..1", "k")
# UtilisateurProfil -- Notification
c.line([(prof["cx"], prof["b"]), (prof["cx"], notif["y"])])
c.txt(prof["cx"] + 8, prof["b"] + 20, "1", "k"); c.txt(prof["cx"] + 8, notif["y"] - 8, "0..*", "k")
# Expert -- Attribution
ya = att["cy"]
c.line([(exp["r"], ya), (att["x"], ya)])
c.txt(exp["r"] + 8, ya - 8, "1", "k"); c.txt(att["x"] - 8, ya + 22, "0..*", "k", anchor="end")
# Mandat -- Attribution
c.line([(man["cx"], man["b"]), (man["cx"], att["y"])])
c.txt(man["cx"] + 8, man["b"] + 20, "1", "k"); c.txt(man["cx"] + 8, att["y"] - 8, "0..*", "k")
c.h = max(exp["b"], notif["b"]) + 40
c.o[0] = c.o[0].replace('height="1010"', f'height="{c.h}"').replace("0 0 1460 1010", f"0 0 1460 {c.h}")
c.save("/home/claude/stm/CLS-01a.svg")

# ---------------------------------------------------------------- CLS-01 (2/2)
c = Canvas(1400, 1400, "CLS-01 (2/2) — Mandat, rapport et pièces jointes")
ben = c.cls("ben", 210, 80, 320, "Beneficiaire", ["id : uuid", "prenom, nom, telephone : texte", "adresse : texte"])
att = c.cls("att", 700, 100, 240, "Attribution", stereo="voir 1/2", ghost=True)
ver = c.cls("ver", 1190, 80, 300, "VerrouMandat", ["verrouille_par : utilisateur", "expire_a : horodatage"])
r2 = max(ben["b"], ver["b"]) + 90
man = c.cls("man", 700, r2, 440, "Mandat",
            ["id : uuid", "reference : MAN-xxxx", "type : visio | rdf | rdfs", "statut : mandate_status", "priorite : low … critical", "creneaux : 1 à 3 dates", "latitude, longitude : décimal"],
            ["+ enregistrer(formulaire, forcer) : Mandat", "+ transition(nouveauStatut, expert?, motif?)", "+ diffuser(listes?)"])
jou = c.cls("jou", 210, r2 + 70, 280, "JournalActivite", ["action : texte", "details : jsonb", "date : horodatage"])
nt = c.note(1000, r2 + 40, 380, ["Les opérations sont des fonctions", "PL/pgSQL : save_mandate_form,", "transition_mandate_status,", "manual_assign_mandates.", "Les tables ne sont écrites que par", "ces fonctions (encapsulation)."])
r3 = man["b"] + 90
med = c.cls("med", 210, r3, 300, "Media", ["type : photo | video", "cible_x, cible_y : décimal", "titre_annexe : texte"])
rap = c.cls("rap", 700, r3, 400, "Rapport", ["id : uuid", "statut : draft | submitted | validated | rejected", "hypotheses : texte[]", "preconisations, conclusion : texte", "etapes_non_pertinentes : entier[]"])
doc = c.cls("doc", 1190, r3, 300, "Document", ["type : document_type", "chemin : texte (bucket privé)"])
pie = c.cls("pie", 700, rap["b"] + 90, 360, "PieceRapport", ["etape : 1 … 4", "piece, paroi, matiere : texte", "constats : booléens", "sonde_pourcentage : décimal", "commentaire : texte", "photos : url[]"])

# Beneficiaire -> Mandat
y1 = ben["cy"]
c.line([(ben["r"], y1), (man["x"] + 60, y1), (man["x"] + 60, man["y"])])
c.txt(ben["r"] + 8, y1 - 8, "1", "k"); c.txt(man["x"] + 68, man["y"] - 8, "*", "k")
# Attribution -> Mandat
c.line([(700, att["b"]), (700, man["y"])])
c.txt(708, att["b"] + 20, "0..*", "k"); c.txt(708, man["y"] - 8, "1", "k")
# VerrouMandat -> Mandat
y2 = ver["cy"]
c.line([(ver["x"], y2), (man["r"] - 60, y2), (man["r"] - 60, man["y"])])
c.txt(ver["x"] - 8, y2 - 8, "0..1", "k", anchor="end"); c.txt(man["r"] - 52, man["y"] - 8, "1", "k")
# JournalActivite -> Mandat
y3 = jou["cy"]
c.line([(jou["r"], y3), (man["x"], y3)])
c.txt(jou["r"] + 8, y3 - 8, "0..*", "k"); c.txt(man["x"] - 8, y3 - 8, "1", "k", anchor="end")
# Note
c.line([(man["r"], nt["y"] + 40), (nt["x"], nt["y"] + 40)], dashed=True, color=ORANGE)
# Mandat -> Media
y4 = man["b"] - 40
c.line([(man["x"], y4), (430, y4), (430, med["cy"]), (med["r"], med["cy"])])
c.txt(man["x"] - 8, y4 - 8, "1", "k", anchor="end"); c.txt(med["r"] + 8, med["cy"] - 8, "0..*", "k")
# Mandat -> Document
c.line([(man["r"], y4), (970, y4), (970, doc["cy"]), (doc["x"], doc["cy"])])
c.txt(man["r"] + 8, y4 - 8, "1", "k"); c.txt(doc["x"] - 8, doc["cy"] - 8, "0..*", "k", anchor="end")
# Mandat -> Rapport
c.line([(700, man["b"]), (700, rap["y"])])
c.txt(708, man["b"] + 20, "1", "k"); c.txt(708, rap["y"] - 8, "0..1", "k")
# Rapport *-- PieceRapport (composition)
b0 = rap["b"]
c.o.append(f'<path d="M700,{b0} L710,{b0+12} L700,{b0+24} L690,{b0+12} Z" fill="{BLUE}"/>')
c.line([(700, b0 + 24), (700, pie["y"])])
c.txt(716, rap["b"] + 34, "1", "k"); c.txt(708, pie["y"] - 8, "1..*", "k")
c.txt(692, (rap["b"] + pie["y"]) / 2 + 12, "composition", anchor="end")
h = pie["b"] + 40
c.o[0] = c.o[0].replace('height="1400"', f'height="{h}"').replace("0 0 1400 1400", f"0 0 1400 {h}")
c.save("/home/claude/stm/CLS-01b.svg")
print("ok")
