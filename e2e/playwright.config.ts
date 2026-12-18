import { defineConfig } from "@playwright/test";
// Tests de bout en bout des deux applications WeWeb publiées (production).
// Lecture seule : aucun test ne crée, modifie ni supprime de donnée.
export default defineConfig({
  testDir: "./tests",
  timeout: 120_000,
  expect: { timeout: 15_000 },
  retries: 1,
  workers: 1,
  reporter: [["list"], ["html", { open: "never", outputFolder: "rapport" }]],
  use: {
    locale: "fr-FR",
    timezoneId: "Europe/Paris",
    trace: "retain-on-failure",
    screenshot: "only-on-failure",
  },
});
