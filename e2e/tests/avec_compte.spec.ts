// Avec un compte de test (secrets GitHub) : connexion, puis parcours des pages principales en lecture seule.
// Chaque page doit s'afficher sans erreur JavaScript et sans appel Supabase en erreur.
import { test, expect } from "@playwright/test";
import { GESTIONNAIRE, EXPERT, surveiller, ouvrir, connecter, resumer } from "./outils";

const G_MAIL = process.env.E2E_GESTIONNAIRE_EMAIL ?? "", G_MDP = process.env.E2E_GESTIONNAIRE_MDP ?? "";
const X_MAIL = process.env.E2E_EXPERT_EMAIL ?? "", X_MDP = process.env.E2E_EXPERT_MDP ?? "";

test.describe("App gestionnaire, compte de test", () => {
  test.skip(!G_MAIL || !G_MDP, "secrets E2E_GESTIONNAIRE_EMAIL / E2E_GESTIONNAIRE_MDP absents");
  test.describe.configure({ mode: "serial" });

  test("connexion puis parcours des pages", async ({ page }) => {
    test.setTimeout(240_000);
    const s = surveiller(page);
    await connecter(page, GESTIONNAIRE, "login", G_MAIL, G_MDP);
    for (const p of ["tableau-de-bord", "home", "liste-de-drop", "experts", "archives", "assureurs", "attribution-manuelle",
                     "recrutement-experts", "demandes-rgpd", "kpis", "mandates_creation"]) {
      await test.step(p || "accueil", async () => {
        await ouvrir(page, `${GESTIONNAIRE}/${p}`);
        await expect(page).not.toHaveURL(/\/login\/?/);
        // pages réservées au superviseur : un simple gestionnaire est renvoyé au tableau de bord (vérifié le 18/12/2026)
        if (p === "kpis" || p === "recrutement-experts" || p === "demandes-rgpd") await expect(page).toHaveURL(/tableau-de-bord|\/$/, { timeout: 15_000 });
        expect((await page.locator("body").innerText()).trim().length, `${p} : page vide`).toBeGreaterThan(30);
      });
    }
    expect([...new Set(s.erreursJs)], "erreurs JavaScript").toEqual([]);
    // Le compte de test est un simple gestionnaire : les fonctions réservées au superviseur doivent le refuser (403).
    const reserve = /^403 POST \/rest\/v1\/rpc\/(recruitment_data|kpi_page_data|expert_lists_page_data|csv_import_analyze|csv_import_build|rgpd_requests_list) /;
    const refusAttendus = s.erreursApi.filter((e) => reserve.test(e));
    if (refusAttendus.length) console.log("refus attendus (réservé au superviseur) :\n  " + resumer(refusAttendus).join("\n  "));
    expect(resumer(s.erreursApi.filter((e) => !reserve.test(e))), "appels Supabase en erreur").toEqual([]);
  });
});

test.describe("App expert, compte de test", () => {
  test.skip(!X_MAIL || !X_MDP, "secrets E2E_EXPERT_EMAIL / E2E_EXPERT_MDP absents");

  test("connexion puis parcours des pages", async ({ page }) => {
    test.setTimeout(180_000);
    // Contrôle des secrets sans rien révéler : adresse attendue, espaces ou retours à la ligne parasites.
    console.log(`secret adresse expert = alias attendu : ${X_MAIL === "cadelisthomas8+l_expert_de_test@gmail.com"} ; `
      + `espaces autour de l'adresse : ${X_MAIL !== X_MAIL.trim()} ; espaces ou retour à la ligne autour du mot de passe : ${X_MDP !== X_MDP.trim()}`);
    const s = surveiller(page);
    await connecter(page, EXPERT, "log-in", X_MAIL.trim(), X_MDP);
    for (const p of ["", "profil", "archives", "cgu"]) {  // accueil à la racine : /home/ n'existe pas dans l'app expert
      await test.step(p || "accueil", async () => {
        await ouvrir(page, `${EXPERT}/${p}`);
        await expect(page).not.toHaveURL(/\/log-in\/?/);
        expect((await page.locator("body").innerText()).trim().length, `${p} : page vide`).toBeGreaterThan(30);
        await expect(page.getByText("Chargement impossible")).toHaveCount(0);
      });
    }
    expect([...new Set(s.erreursJs)], "erreurs JavaScript").toEqual([]);
    expect(resumer(s.erreursApi), "appels Supabase en erreur").toEqual([]);
  });
});
