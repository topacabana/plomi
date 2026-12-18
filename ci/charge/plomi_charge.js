// Test de charge T08 : 500 experts simultanés sur l'application expert (projet de test « plomi-charge »).
//
// Scénario « navigation » (montée à 500 utilisateurs en 1 min, palier de 3 min, descente 30 s) :
//   chaque expert ouvre l'application comme l'app WeWeb le fait (fiche, mandats en cours, carte,
//   notifications, listes de référence), puis interroge le signal de rafraîchissement toutes les 10 s
//   et recharge la carte et les notifications toutes les 40 s.
// Scénario « course » (pendant le palier) : les 500 experts tentent au même instant de prendre
//   10 mandats « disputés » (50 experts par mandat). Attendu : exactement 10 prises, 490 refus propres.
//
// Variables : SUPABASE_URL, ANON_KEY (publique), PWD_TEST (tiré au hasard par le workflow), NB (500).
import http from 'k6/http';
import exec from 'k6/execution';
import { check, sleep } from 'k6';
import { Counter, Trend } from 'k6/metrics';

const URL = __ENV.SUPABASE_URL;
const ANON = __ENV.ANON_KEY;
const NB = parseInt(__ENV.NB || '500', 10);

const prisesReussies = new Counter('prises_reussies');
const prisesRefusees = new Counter('prises_refusees_proprement');
const prisesErreurs = new Counter('prises_erreurs_inattendues');
const dureeOuverture = new Trend('duree_ouverture_app', true);

export const options = {
  setupTimeout: '10m',
  scenarios: {
    navigation: {
      executor: 'ramping-vus',
      exec: 'navigation',
      startVUs: 0,
      stages: [
        { duration: '1m', target: NB },
        { duration: '3m', target: NB },
        { duration: '30s', target: 0 },
      ],
      gracefulRampDown: '15s',
    },
    course: {
      executor: 'per-vu-iterations',
      exec: 'course',
      vus: NB,
      iterations: 1,
      startTime: '2m30s',
      maxDuration: '1m',
    },
  },
  thresholds: {
    'http_req_failed{scenario:navigation}': ['rate<0.01'],
    'http_req_duration{scenario:navigation}': ['p(95)<1000'],
    'prises_reussies': ['count==10'],
    'prises_erreurs_inattendues': ['count==0'],
  },
  summaryTrendStats: ['avg', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
};

function entetes(jeton) {
  return { headers: { apikey: ANON, Authorization: `Bearer ${jeton}`, 'Content-Type': 'application/json' } };
}

export function setup() {
  const jetons = [];
  for (let i = 1; i <= NB; i++) {
    const email = `expert${String(i).padStart(3, '0')}@charge.test`;
    const r = http.post(`${URL}/auth/v1/token?grant_type=password`,
      JSON.stringify({ email, password: __ENV.PWD_TEST }),
      { headers: { apikey: ANON, 'Content-Type': 'application/json' }, tags: { etape: 'connexion' } });
    if (r.status !== 200) { throw new Error(`Connexion impossible pour ${email} : ${r.status} ${r.body}`); }
    jetons.push(r.json('access_token'));
  }
  // Les 10 mandats disputés, lus une fois sur la carte du premier expert : la course part ensuite d'un seul coup
  const d = http.get(`${URL}/rest/v1/available_mandates_for_expert?select=id,reference&reference=like.CHARGE-D*`, entetes(jetons[0]));
  const disputes = {};
  d.json().forEach((x) => { disputes[x.reference] = x.id; });
  if (Object.keys(disputes).length !== 10) { throw new Error(`10 mandats disputés attendus sur la carte, ${Object.keys(disputes).length} trouvés`); }
  return { jetons, disputes };
}

function ouvrirApplication(jeton) {
  const h = entetes(jeton);
  const debut = Date.now();
  const reponses = http.batch([
    ['GET', `${URL}/rest/v1/experts?select=id,first_name,last_name,status_experts,cgu_version&limit=1`, null, h],
    ['GET', `${URL}/rest/v1/my_active_mandates?select=id,reference,status,assigned_at&order=assigned_at.asc`, null, h],
    ['GET', `${URL}/rest/v1/available_mandates_for_expert?select=id,reference,mandate_type,priority,latitude,longitude,city,postal_code,slot_1_at,slot_2_at,slot_3_at`, null, h],
    ['GET', `${URL}/rest/v1/notifications?select=id,title,body,is_read,created_at&order=created_at.desc&limit=50`, null, h],
    ['GET', `${URL}/rest/v1/room_types?select=*`, null, h],
    ['GET', `${URL}/rest/v1/wall_types?select=*`, null, h],
  ]);
  dureeOuverture.add(Date.now() - debut);
  reponses.forEach((r) => check(r, { 'ouverture : 200': (x) => x.status === 200 }));
}

export function navigation(data) {
  const jeton = data.jetons[(exec.vu.idInTest - 1) % NB];
  const h = entetes(jeton);
  if (exec.vu.iterationInScenario === 0) { ouvrirApplication(jeton); }
  const s = http.post(`${URL}/rest/v1/rpc/expert_sync_state`, '{}', h);
  check(s, { 'signal : 200': (x) => x.status === 200 });
  if (exec.vu.iterationInScenario % 4 === 3) {
    const c = http.get(`${URL}/rest/v1/available_mandates_for_expert?select=id,reference,mandate_type,priority,latitude,longitude,city`, h);
    check(c, { 'carte : 200': (x) => x.status === 200 });
    http.get(`${URL}/rest/v1/notifications?select=id,title,is_read,created_at&order=created_at.desc&limit=50`, h);
  }
  sleep(8 + Math.random() * 4);
}

export function course(data) {
  const n = (exec.vu.idInTest - 1) % NB;            // 0 … 499 : chaque expert une seule fois
  const jeton = data.jetons[n];
  const mandat = `CHARGE-D${String((n % 10) + 1).padStart(2, '0')}`;
  const id = data.disputes[mandat];
  const r = http.post(`${URL}/rest/v1/rpc/expert_claim_mandate`, JSON.stringify({ p_mandate_id: id }),
    Object.assign(entetes(jeton), { responseCallback: http.expectedStatuses(200, 400) }));
  if (r.status === 200) { prisesReussies.add(1); }
  else if (r.status === 400 && /plus disponible|déjà un mandat/.test(r.body)) { prisesRefusees.add(1); }
  else { prisesErreurs.add(1); console.error(`Prise ${mandat} : ${r.status} ${r.body}`); }
}

export function handleSummary(data) {
  const m = data.metrics;
  const v = (k, s) => (m[k] && m[k].values[s] !== undefined ? m[k].values[s] : null);
  const res = {
    requetes: v('http_reqs', 'count'),
    debit_moyen_par_s: v('http_reqs', 'rate'),
    utilisateurs_max: v('vus_max', 'max'),
    duree_requete_ms: { moyenne: v('http_req_duration', 'avg'), mediane: v('http_req_duration', 'med'),
                        p95: v('http_req_duration', 'p(95)'), p99: v('http_req_duration', 'p(99)'), max: v('http_req_duration', 'max') },
    ouverture_app_ms: { mediane: v('duree_ouverture_app', 'med'), p95: v('duree_ouverture_app', 'p(95)'), max: v('duree_ouverture_app', 'max') },
    taux_erreur_navigation: m['http_req_failed{scenario:navigation}'] ? m['http_req_failed{scenario:navigation}'].values.rate : v('http_req_failed', 'rate'),
    prises_reussies: v('prises_reussies', 'count'),
    prises_refusees_proprement: v('prises_refusees_proprement', 'count'),
    prises_erreurs_inattendues: v('prises_erreurs_inattendues', 'count') || 0,
    seuils: Object.fromEntries(Object.entries(m).filter(([, x]) => x.thresholds)
      .map(([k, x]) => [k, Object.values(x.thresholds).every((t) => t.ok)])),
  };
  return {
    'resultat_charge.json': JSON.stringify(res, null, 2),
    stdout: '\n=== RÉSULTAT DU TEST DE CHARGE ===\n' + JSON.stringify(res, null, 2) + '\n',
  };
}
