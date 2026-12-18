// Exploration (mise au point des tests) : décrit les champs, boutons et textes visibles d'une page publiée.
import { chromium } from "@playwright/test";
const urls = process.argv.slice(2);
const b = await chromium.launch();
for (const u of urls) {
  const p = await b.newPage();
  const erreurs = [];
  p.on("pageerror", (e) => erreurs.push(e.message));
  const r = await p.goto(u, { waitUntil: "networkidle", timeout: 60000 }).catch((e) => ({ status: () => "ERR " + e.message }));
  await p.waitForTimeout(3000);
  const info = await p.evaluate(() => ({
    url: location.href,
    titre: document.title,
    champs: [...document.querySelectorAll("input,textarea,select")].map((e) => `${e.tagName} type=${e.type} name=${e.name} ph=${e.placeholder} aria=${e.getAttribute("aria-label")}`),
    boutons: [...document.querySelectorAll("button,[role=button],a")].map((e) => (e.innerText || "").trim().slice(0, 40)).filter(Boolean).slice(0, 25),
    texte: document.body.innerText.replace(/\s+/g, " ").slice(0, 400),
  }));
  console.log(JSON.stringify({ demande: u, statut: r.status(), erreurs, ...info }, null, 1));
  await p.close();
}
await b.close();
