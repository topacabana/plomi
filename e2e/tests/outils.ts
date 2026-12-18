import { expect, Page } from "@playwright/test";

export const GESTIONNAIRE = process.env.E2E_APP_GESTIONNAIRE ?? "https://2dabcb37-5dc4-4722-85c8-71a16116e356-production.weweb.io";
export const EXPERT = process.env.E2E_APP_EXPERT ?? "https://2f2c0b76-2cc5-41c7-9633-c7bbd838e08c-production.weweb.io";

/** Surveille la page : erreurs JavaScript et réponses en erreur de Supabase (API, fonctions, stockage). */
export function surveiller(page: Page) {
  const erreursJs: string[] = [];
  const erreursApi: string[] = [];
  page.on("pageerror", (e) => erreursJs.push(e.message));
  page.on("response", (r) => {
    const u = r.url();
    if (u.includes(".supabase.co") && r.status() >= 400) erreursApi.push(`${r.status()} ${r.request().method()} ${u.split("?")[0].replace(/^https:\/\/[^/]+/, "")} (page ${new URL(page.url()).pathname})`);
  });
  return { erreursJs, erreursApi };
}

/** Ouvre une page et attend que l'application ait fini de se charger. */
// Page blanche = l'hébergement WeWeb a répondu 429 (trop de requêtes : limite de débit par adresse IP).
// On attend alors de plus en plus longtemps avant de recharger (au plus 3 fois), et on le compte pour le rapport.
export const pagesBlanches: string[] = [];
export async function ouvrir(page: Page, url: string) {
  const u = new URL(url);
  if (!u.pathname.endsWith("/")) u.pathname += "/";
  for (let essai = 0; essai < 4; essai++) {
    if (essai > 0) await page.waitForTimeout(15_000 * essai);
    const rep = essai === 0 ? await page.goto(u.toString(), { waitUntil: "load", timeout: 45_000 })
                            : await page.reload({ waitUntil: "load", timeout: 45_000 });
    // le calme réseau est attendu au plus 20 s : une page qui ne se calme jamais (redirection en boucle,
    // appels répétés) est signalée sans bloquer le test
    await page.waitForLoadState("networkidle", { timeout: 20_000 }).catch(() => console.log(`réseau jamais calme : ${u.pathname} (adresse actuelle ${new URL(page.url()).pathname})`));
    await page.waitForTimeout(1500);
    const vide = (await page.title()) === "" && (await page.locator("body").innerText()).trim() === "";
    if (!vide) return;
    pagesBlanches.push(u.pathname);
    console.log(`page blanche au chargement (essai ${essai + 1}) : ${u.pathname} (réponse ${rep?.status()}, ${(await rep?.text().catch(() => ""))?.length ?? 0} octets)`);
  }
}

/** Connexion avec un compte de test (identifiants lus dans les secrets GitHub, jamais écrits dans le code). */
export async function connecter(page: Page, app: string, cheminLogin: string, email: string, motDePasse: string) {
  await ouvrir(page, `${app}/${cheminLogin}`);
  await page.locator('input[type="email"]').waitFor({ state: "visible", timeout: 30_000 });
  await page.locator('input[type="email"]').fill(email);
  await page.locator('input[type="password"]').fill(motDePasse);
  const reponses: string[] = [];
  page.on("response", async (r) => {
    if (r.url().includes("/auth/v1/token")) reponses.push(`${r.status()} ${(await r.text().catch(() => "")).slice(0, 120)}`);
  });
  await page.getByText("Se connecter", { exact: true }).click();
  try {
    await expect(page).not.toHaveURL(new RegExp(`/${cheminLogin}/?$`), { timeout: 30_000 });
  } catch {
    const texte = (await page.locator("body").innerText()).replace(/\s+/g, " ").slice(0, 300);
    throw new Error(`connexion non aboutie ; réponse d'authentification : ${reponses.join(" | ") || "aucune"} ; page : « ${texte} »`);
  }
}

/** Résumé lisible des appels en erreur : une ligne par appel distinct, avec le nombre d'occurrences. */
export function resumer(liste: string[]) {
  const n = new Map<string, number>();
  for (const l of liste) n.set(l, (n.get(l) ?? 0) + 1);
  return [...n].sort((a, b) => b[1] - a[1]).map(([l, c]) => `${c} × ${l}`);
}
