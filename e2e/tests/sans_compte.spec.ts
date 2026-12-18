// Sans compte : pages publiques, redirection des pages protégées, mauvais mot de passe, lien client invalide.
import { test, expect } from "@playwright/test";
import { GESTIONNAIRE, EXPERT, surveiller, ouvrir } from "./outils";

const PAGES_GESTIONNAIRE = ["", "tableau-de-bord", "home", "liste-de-drop", "mandates_creation", "experts", "archives", "kpis",
  "assureurs", "attribution-manuelle", "creation-liste-experts", "recrutement-experts", "fiche-recrutement-expert",
  "import-csv", "demandes-rgpd", "details-de-mandats/1", "fiche-expert/1", "creation-expert", "details-assureur", "details-gestionnaire"];
const PAGES_EXPERT = ["", "profil", "modification-profil", "archives", "details-d-archive-de-mandat", "lancement-mandat",
  "rdf-1", "rdfs-formulaire", "synthese-rapport", "apercu-rapport", "capture-media", "editeur-media"];

for (const [app, nom, login, publiques, protegees] of [
  [GESTIONNAIRE, "gestionnaire", "login", ["login", "mot-de-passe-oublie", "confidentialite"], PAGES_GESTIONNAIRE],
  // (la page CGU de l'app expert se lit une fois connecté : testée dans avec_compte.spec.ts)
  [EXPERT, "expert", "log-in", ["log-in", "mot-de-passe-oublie", "confidentialite"], PAGES_EXPERT],
] as const) {
  test.describe(`App ${nom}, sans compte`, () => {
    for (const p of publiques) {
      test(`page publique « ${p} » : s'affiche sans erreur`, async ({ page }) => {
        const s = surveiller(page);
        await ouvrir(page, `${app}/${p}`);
        await expect(page.locator("body")).not.toBeEmpty();
        expect((await page.locator("body").innerText()).trim().length).toBeGreaterThan(20);
        await expect(page.getByText("Chargement impossible")).toHaveCount(0);
        expect(s.erreursJs, "erreurs JavaScript").toEqual([]);
      });
    }

    for (const p of protegees) {
      test(`page protégée « ${p || "/"} » : renvoie vers la connexion`, async ({ page }) => {
        const appels: string[] = [];
        page.on("response", (r) => { if (r.url().includes(".supabase.co/rest") || r.url().includes(".supabase.co/functions")) appels.push(`${r.status()} ${r.url().split("?")[0].split(".co")[1]}`); });
        await ouvrir(page, `${app}/${p}`);
        try {
          await expect(page).toHaveURL(new RegExp(`/${login}/?`), { timeout: 30_000 });
        } catch (e) {
          const texte = (await page.locator("body").innerText()).replace(/\s+/g, " ").slice(0, 300);
          throw new Error(`pas de redirection ; page affichée : « ${texte} » ; appels Supabase : ${appels.join(", ") || "aucun"}`);
        }
        await expect(page.locator('input[type="password"]')).toBeVisible();
      });
    }

    test("adresse inconnue : une page « introuvable » s'affiche (pas d'écran blanc)", async ({ page }) => {
      await ouvrir(page, `${app}/adresse-inexistante-${Date.now()}`);
      expect((await page.locator("body").innerText()).trim().length).toBeGreaterThan(10);
    });

    test("mauvais mot de passe : la connexion est refusée", async ({ page }) => {
      const refus: number[] = [];
      page.on("response", (r) => { if (r.url().includes("/auth/v1/token")) refus.push(r.status()); });
      await ouvrir(page, `${app}/${login}`);
      // RGAA (18/12/2026) : champs nommés pour les lecteurs d'écran, œil du mot de passe atteignable au clavier
      await expect(page.getByLabel("E-mail", { exact: true })).toBeVisible();
      await expect(page.getByLabel("Mot de passe", { exact: true })).toBeVisible();
      await expect(page.getByRole("button", { name: "Afficher ou masquer le mot de passe" })).toBeVisible();
      await page.locator('input[type="email"]').fill(`inconnu-${Date.now()}@exemple.invalid`);
      await page.locator('input[type="password"]').fill(`faux-${Math.random().toString(36).slice(2)}`);
      await page.getByText("Se connecter", { exact: true }).click();
      await expect.poll(() => refus.length, { timeout: 20_000 }).toBeGreaterThan(0);
      expect(refus.every((c) => c >= 400)).toBe(true);
      await page.waitForTimeout(2000);
      await expect(page).toHaveURL(new RegExp(`/${login}/?`));
    });
  });
}

test("page client « compléter mon dossier » : un lien inconnu ne livre rien", async ({ page }) => {
  const s = surveiller(page);
  await ouvrir(page, `${GESTIONNAIRE}/completer-dossier?t=lieninconnu0000000000000000`);
  await expect(page.getByText(/Lien (invalide|indisponible|expiré)/).first()).toBeVisible();
  await expect(page.locator("input")).toHaveCount(0);
  expect(s.erreursJs).toEqual([]);
});
