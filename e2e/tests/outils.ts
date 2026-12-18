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
    if (u.includes(".supabase.co") && r.status() >= 400) erreursApi.push(`${r.status()} ${r.request().method()} ${u.split("?")[0]}`);
  });
  return { erreursJs, erreursApi };
}

/** Ouvre une page et attend que l'application ait fini de se charger. */
export async function ouvrir(page: Page, url: string) {
  await page.goto(url, { waitUntil: "networkidle", timeout: 45_000 });
  await page.waitForTimeout(1500);
}

/** Connexion avec un compte de test (identifiants lus dans les secrets GitHub, jamais écrits dans le code). */
export async function connecter(page: Page, app: string, cheminLogin: string, email: string, motDePasse: string) {
  await ouvrir(page, `${app}/${cheminLogin}`);
  await page.locator('input[type="email"]').fill(email);
  await page.locator('input[type="password"]').fill(motDePasse);
  await page.getByText("Se connecter", { exact: true }).click();
  await expect(page).not.toHaveURL(new RegExp(`/${cheminLogin}/?$`), { timeout: 30_000 });
}
