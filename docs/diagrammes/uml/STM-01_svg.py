"""STM-01 dessiné à la main en SVG (positions fixes, aucun croisement inutile)."""
import html

W, H = 1420, 1270
BLUE, ORANGE, GREY, GREEN = "#1e3a8a", "#c2410c", "#64748b", "#15803d"
out = []
A = out.append


def esc(s):
    return html.escape(s, quote=False)


def node(cx, cy, name, sub, w=250, fill="#eef2ff", stroke=BLUE):
    x, y = cx - w / 2, cy - 32
    A(f'<rect x="{x}" y="{y}" width="{w}" height="64" rx="14" fill="{fill}" stroke="{stroke}" stroke-width="2"/>')
    A(f'<text x="{cx}" y="{cy - 5}" text-anchor="middle" class="n">{esc(name)}</text>')
    A(f'<text x="{cx}" y="{cy + 16}" text-anchor="middle" class="s">{esc(sub)}</text>')


def path(d, color=BLUE, dash=False):
    da = ' stroke-dasharray="7 5"' if dash else ""
    mid = {BLUE: "ab", ORANGE: "ao", GREY: "ag"}[color]
    A(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="1.8"{da} marker-end="url(#{mid})"/>')


def label(x, y, lines, anchor="start", color="#1f2937", bg=False):
    lines = lines if isinstance(lines, list) else [lines]
    if bg:
        wmax = max(len(l) for l in lines) * 7.2
        x0 = x - wmax / 2 if anchor == "middle" else (x - wmax if anchor == "end" else x)
        A(f'<rect x="{x0 - 4}" y="{y - 14}" width="{wmax + 8}" height="{18 * len(lines) + 4}" fill="#fff"/>')
    for i, l in enumerate(lines):
        A(f'<text x="{x}" y="{y + 18 * i}" text-anchor="{anchor}" class="l" fill="{color}">{esc(l)}</text>')


A(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">')
A("""<defs><style>
 text{font-family:Inter,'DejaVu Sans',sans-serif}
 .t{font-size:24px;font-weight:600;fill:#111827}
 .n{font-size:17px;font-weight:700;fill:#111827}
 .s{font-size:15px;fill:#334155}
 .l{font-size:14px}
 .c{font-size:15px;font-weight:700;fill:#334155}
 .no{font-size:14px;fill:#1f2937}
</style>""")
for mid, col in (("ab", BLUE), ("ao", ORANGE), ("ag", GREY)):
    A(f'<marker id="{mid}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="9" markerHeight="9" orient="auto-start-reverse">'
      f'<path d="M0,0 L10,5 L0,10 z" fill="{col}"/></marker>')
A("</defs>")
A(f'<rect width="{W}" height="{H}" fill="#fff"/>')
A(f'<text x="{W/2}" y="42" text-anchor="middle" class="t">STM-01 — Cycle de vie d\'un mandat (règles au 15/12/2026)</text>')

MX = 680  # colonne principale
# Groupe « avant l'expertise »
A('<rect x="420" y="250" width="960" height="442" rx="18" fill="#f8fafc" stroke="#94a3b8" stroke-width="1.5" stroke-dasharray="8 6"/>')
A('<text x="1364" y="276" text-anchor="end" class="c">Avant l\'expertise</text>')

# Départ et fin
A(f'<circle cx="{MX}" cy="85" r="13" fill="#111827"/>')
A(f'<circle cx="{MX}" cy="1205" r="15" fill="#fff" stroke="#111827" stroke-width="2"/><circle cx="{MX}" cy="1205" r="9" fill="#111827"/>')

# Chemin principal
path(f"M{MX},98 L{MX},138"); label(MX + 12, 124, "enregistrement")
node(MX, 170, "draft", "brouillon")
path(f"M{MX},202 L{MX},266"); label(MX + 12, 228, "ajout à la liste de drop")
node(MX, 300, "drop_pending", "liste de drop")
path(f"M{MX},332 L{MX},566"); label(MX + 12, 470, ["attribution", "manuelle"])
node(MX, 600, "assigned", "attribué")
path(f"M{MX},632 L{MX},756"); label(MX + 12, 726, ["« Commencer l'expertise »", "(présence vérifiée)"])
node(MX, 790, "in_progress", "expertise en cours")
path(f"M{MX},822 L{MX},906"); label(MX + 12, 870, "envoi du rapport")
node(MX, 940, "waiting_report", "rapport à valider")
path(f"M{MX},972 L{MX},1056"); label(MX + 12, 1008, ["rapport validé, ou refusé", "(nouveau mandat -R)"])
node(MX, 1090, "closed", "clôturé", fill="#dcfce7", stroke=GREEN)
path(f"M{MX},1122 L{MX},1188")

# Diffusion
node(960, 450, "dropped", "diffusé", w=180)
node(1220, 450, "redrop", "rediffusé (mandat -R)", w=240)
path("M760,332 C790,380 900,370 945,416"); label(880, 372, "drop simple / listes")
path("M805,300 L1210,300 Q1220,300 1220,310 L1220,416"); label(1010, 290, "mandat -R uniquement", anchor="middle")
path("M960,482 L960,580 Q960,590 950,590 L807,590"); label(972, 540, "prise en charge")
path("M1220,482 L1220,602 Q1220,612 1210,612 L807,612"); label(1232, 540, "prise en charge")

# Retours (à gauche)
path("M555,585 L392,585 Q380,585 380,573 L380,332 Q380,320 392,320 L553,320", dash=True)
label(434, 440, ["retrait ou refus justifié", "(avant l'engagement)"])
path("M555,790 L352,790 Q340,790 340,778 L340,302 Q340,290 352,290 L553,290", dash=True)
label(352, 722, ["abandon", "(expert suspendu)"])
path("M555,940 L312,940 Q300,940 300,928 L300,627 Q300,615 312,615 L553,615", dash=True)
label(288, 790, "réattribution", anchor="end")

# Pause et annulation (à droite)
node(1160, 790, "suspended", "en pause", w=200, fill="#fff7ed", stroke=ORANGE)
node(1160, 940, "cancelled", "annulé", w=200, fill="#f1f5f9", stroke=GREY)
path("M805,790 L1058,790", color=ORANGE); label(930, 780, "mise en pause", anchor="middle", color=ORANGE)
path("M1160,758 L1160,722 Q1160,710 1148,710 L772,710 Q760,710 760,698 L760,634", color=ORANGE, dash=True)
label(1146, 732, "reprise (rapport non commencé)", anchor="end", color=ORANGE)
path("M1160,822 L1160,906", color=GREY); label(1172, 870, "annulation", color="#475569")
path("M1160,972 L1160,1193 Q1160,1205 1148,1205 L697,1205", color=GREY)

# Note
A('<path d="M60,1010 L500,1010 L520,1030 L520,1170 L60,1170 Z" fill="#fffbeb" stroke="#d97706" stroke-width="1.5"/>')
for i, l in enumerate([
    "Flèches omises pour la lisibilité :",
    "• mise en pause et annulation depuis toute étape",
    "   « avant l'expertise » (annulation aussi du brouillon) ;",
    "• clôture « sans suite » depuis toute étape.",
    "Une fois l'expert engagé, la base refuse retrait",
    "et réattribution ; un abandon suspend l'expert.",
]):
    A(f'<text x="76" y="{1036 + 22 * i}" class="no">{esc(l)}</text>')

A("</svg>")
open("/home/claude/stm/STM-01.svg", "w", encoding="utf8").write("\n".join(out))
print("ok")
