// Tests unitaires de homeqos.core — lancer sur le routeur :
//   ucode -L /chemin/absolu/vers/files/usr/share/ucode tests/test_core.uc  (chemin absolu)
'use strict';
import * as core from 'homeqos.core';

let fails = 0, passes = 0;
function ok(cond, msg) {
	if (cond) passes++;
	else { fails++; print('ECHEC: ', msg, '\n'); }
}
function eq(a, b, msg) { ok(a == b, sprintf('%s (obtenu %J, attendu %J)', msg, a, b)); }

// --- parse_fping
let L = '94.140.14.14 : [0], 20 bytes, 65.5 ms (65.5 avg, 0% loss), timestamps: Originate=57105484 Receive=57105500 Transmit=57105500 Localreceive=57105549';
let p = core.parse_fping(L);
eq(p.host, '94.140.14.14', 'hote');
eq(p.seq, 0, 'sequence');
eq(p.rtt, 65.5, 'rtt');
eq(p.ul, 16, 'retard envoi');
eq(p.dl, 49, 'retard reception');
let p2 = core.parse_fping('185.222.222.222 : [2], 20 bytes, 79.3 ms (69.9 avg, 0% loss), timestamps: Originate=57104690 Receive=57104720 Transmit=57104720 Localreceive=57104769');
eq(p2.host, '185.222.222.222', 'hote aligne');
let pe = core.parse_fping('1.1.1.1 : [3], 64 bytes, 20.1 ms (21.0 avg, 0% loss)');
eq(pe.rtt, 20.1, 'echo sans horodatage : rtt');
eq(pe.ul, null, 'echo sans horodatage : pas de retard par sens');
eq(core.parse_fping('9.9.9.9 : [4], timed out (NaN avg, 100% loss)'), null, 'delai depasse ignore');
eq(core.parse_fping('garbage'), null, 'ligne invalide');
// passage de minuit : Originate juste avant minuit, Receive juste apres
let pm = core.parse_fping('1.2.3.4 : [0], 20 bytes, 30 ms (30 avg, 0% loss), timestamps: Originate=86399990 Receive=5 Transmit=5 Localreceive=25');
eq(pm.ul, 15, 'minuit : envoi');
eq(pm.dl, 20, 'minuit : reception');

eq(core.parse_fping('1.2.3.4 : [0], 20 bytes, 30 ms (30 avg, 0% loss), timestamps: Originate=100 Receive=2147483748 Transmit=2147483748 Localreceive=130').ul, null, 'horodatage non standard ignore');

// --- ligne de base
let b = {};
eq(core.baseline_update(b, 'x', 40, 0.002, 0.9), 0, 'premiere valeur = base');
let d1 = core.baseline_update(b, 'x', 140, 0.002, 0.9);
ok(d1 > 99 && d1 < 100.1, 'pic de +100 ms detecte ' + d1);
core.baseline_update(b, 'x', 20, 0.002, 0.9);
ok(b.x < 23, 'la base descend vite ' + b.x);

// --- detecteur : un seul reflecteur lent ne suffit pas
let det = core.detector_new(8, 4, 3000, 2);
for (let i = 0; i < 6; i++) core.detector_push(det, 1000 + i * 100, 'A', 120, 50);
let st = core.detector_state(det, 1600, 5);
eq(st.sat, false, 'un seul reflecteur ne declenche pas');
core.detector_push(det, 1700, 'B', 110, 50);
st = core.detector_state(det, 1700, 5);
eq(st.sat, true, 'deux reflecteurs declenchent');
eq(st.worst, 120, 'pire retard');
st = core.detector_state(det, 9000, 5);
eq(st.sat, false, 'echantillons perimes ignores');
// un seul reflecteur vivant : il suffit
let det1 = core.detector_new(8, 4, 3000, 2);
for (let i = 0; i < 5; i++) core.detector_push(det1, i * 100, 'A', 90, 50);
eq(core.detector_state(det1, 500, 1).sat, true, 'reflecteur unique vivant suffit');

// niveau de retard (mediane)
let dl0 = core.detector_new(8, 4, 3000, 2);
for (let v in [5, -3, 40, 12, 7]) core.detector_push(dl0, 100, 'A', v, 50);
eq(core.detector_level(dl0, 200), 7, 'mediane des retards');
eq(core.detector_level(dl0, 9000), 0, 'mediane : rien de recent');

// --- machine d'etat
let cfg = { open_kbit: 60000, min_kbit: 8000, sat_min_kbit: 4000, burst_probe: 0, release_s: 2 };
let d = core.dir_new('dl', cfg);
let t = 0;
function tick(thr, sat) { t += 500; return core.dir_tick(d, t, thr, sat, 100); }

tick(20000, false); tick(28000, false);
eq(d.state, 'open', 'ouvert sans saturation');
eq(d.ceiling, 60000, 'plafond ouvert');
tick(2000, true);
eq(d.state, 'open', 'un seul tic sature : pas encore de bride');
let o = tick(30000, true);
eq(d.state, 'clamp', 'saturation + trafic : bride');
eq(d.ceiling, 27000, 'bride = 90 % du pic des 2 s (30000)');
eq(o.event.type, 'clamp', 'evenement bride');
ok(o.reset_detector, 'detecteur remis a zero');
tick(26000, true);
eq(d.ceiling, 24300, 'saturation persistante : -10 %');
tick(24000, false);
eq(d.ceiling, 25615, 'latence correcte + charge : +5 % +100');
for (let i = 0; i < 4; i++) tick(3000, false);
eq(d.state, 'clamp', 'pas encore leve (moyenne 2 s encore haute)');
o = tick(3000, false);
eq(d.state, 'open', 'leve apres release_s de demande faible');
eq(o.event.type, 'release', 'evenement levee');
eq(d.ceiling, 60000, 'replafonne ouvert');

// plancher
let d2 = core.dir_new('ul', { open_kbit: 30000, min_kbit: 2000, sat_min_kbit: 1000, burst_probe: 0 });
t = 0;
let tk2 = (thr, sat) => { t += 500; return core.dir_tick(d2, t, thr, sat, 80); };
tk2(1500, true); tk2(1500, true);
eq(d2.ceiling, 2000, 'bride jamais sous le plancher');

// remontee jusqu'a l'ouverture
let d3 = core.dir_new('dl', { open_kbit: 30000, min_kbit: 8000, sat_min_kbit: 4000, burst_probe: 0, release_s: 100 });
t = 0;
let tk3 = (thr, sat) => { t += 500; return core.dir_tick(d3, t, thr, sat, 80); };
tk3(20000, true); tk3(20000, true);
for (let i = 0; i < 40 && d3.state == 'clamp'; i++) tk3(d3.ceiling, false);
eq(d3.state, 'open', 'remonte jusqu a l ouverture si la latence reste bonne');

// sonde de rafale (box EN-DC)
let d4 = core.dir_new('ul', { open_kbit: 30000, min_kbit: 2000, sat_min_kbit: 1000, burst_probe: 1, burst_probe_s: 2, burst_probe_ms: 1000, release_s: 100, up_pct: 0 });
t = 0;
let tk4 = (thr, sat) => { t += 500; return core.dir_tick(d4, t, thr, sat, 80); };
tk4(5000, true); tk4(5000, true);    // bride a 4500 (90 % de 5000)
eq(d4.ceiling, 4500, 'sonde : bride initiale');
tk4(4500, false); tk4(4500, false); tk4(4500, false);
let before = d4.ceiling;
tk4(before, false);                   // charge >= 90 %, delai ecoule : sonde lancee
eq(d4.ceiling, 30000, 'sonde : plafond ouvert pendant la rafale');
tk4(15000, false);                    // la box est passee en 5G : 15 Mbit/s
o = tk4(16000, false);                // fin de la sonde (1 s)
eq(o.event.type, 'probe', 'sonde : evenement');
eq(o.event.result, 'plus haut', 'sonde : capacite superieure trouvee');
eq(d4.ceiling, 14400, 'sonde : nouvelle bride = 90 % du pic de la rafale');
// sonde qui sature : retour a la bride d'avant
let d5 = core.dir_new('ul', { open_kbit: 30000, min_kbit: 2000, sat_min_kbit: 1000, burst_probe: 1, burst_probe_s: 0, burst_probe_ms: 1000, release_s: 100, up_pct: 0 });
t = 0;
let tk5 = (thr, sat) => { t += 500; return core.dir_tick(d5, t, thr, sat, 80); };
tk5(5000, true); tk5(5000, true);
tk5(4500, false);                     // sonde lancee
eq(d5.ceiling, 30000, 'sonde 2 lancee');
o = tk5(9000, true);
eq(o.event.result, 'saturée', 'sonde 2 : saturation');
eq(d5.ceiling, 4600, 'sonde 2 : retour a la bride d avant la sonde (4500 + 100 du tic precedent)');

// saturation sur 2 tics mais trafic moyen trop faible : pas de bride
let d6 = core.dir_new('dl', { open_kbit: 60000, min_kbit: 8000, sat_min_kbit: 4000, burst_probe: 0 });
t = 0;
let tk6 = (thr, sat) => { t += 500; return core.dir_tick(d6, t, thr, sat, 100); };
tk6(150, false); tk6(150, false); tk6(7000, true); tk6(150, true);
eq(d6.state, 'open', 'pic de latence + rafale isolee (moyenne 2 s < seuil) : pas de bride');
// rafales periodiques (camera toutes les 5 s) : la bride finit par se lever
let d7 = core.dir_new('dl', { open_kbit: 60000, min_kbit: 8000, sat_min_kbit: 4000, burst_probe: 0, release_s: 10 });
t = 0;
let tk7 = (thr, sat) => { t += 500; return core.dir_tick(d7, t, thr, sat, 100); };
tk7(9000, true); tk7(9000, true);
eq(d7.state, 'clamp', 'rafales : bride initiale');
for (let i = 0; i < 60 && d7.state == 'clamp'; i++) tk7(i % 10 == 0 ? 7000 : 150, false);
eq(d7.state, 'open', 'rafales periodiques sous la bride : levee apres release_s');

// bride remontee pres du plafond ouvert (essai reel : bride a 56/60 Mbit/s) : inutile, levee
let d8 = core.dir_new('dl', { open_kbit: 60000, min_kbit: 8000, sat_min_kbit: 4000, burst_probe: 0, release_s: 100 });
t = 0;
let tk8 = (thr, sat) => { t += 500; return core.dir_tick(d8, t, thr, sat, 100); };
tk8(50000, true); tk8(50000, true);   // bride a 45000
let o8;
for (let i = 0; i < 4 && d8.state == 'clamp'; i++) o8 = tk8(d8.ceiling, false);
eq(d8.state, 'open', 'bride >= 90 % du plafond ouvert : levee');
eq(o8?.event?.why, 'plafond remonté', 'levee pres du plafond : motif');
// sonde « plus haut » qui donne une bride pres du plafond ouvert : levee, les deux evenements gardes
let d9 = core.dir_new('ul', { open_kbit: 30000, min_kbit: 2000, sat_min_kbit: 1000, burst_probe: 1, burst_probe_s: 0, burst_probe_ms: 1000, release_s: 100, up_pct: 0 });
t = 0;
let tk9 = (thr, sat) => { t += 500; return core.dir_tick(d9, t, thr, sat, 80); };
tk9(5000, true); tk9(5000, true);
tk9(4500, false);                     // sonde lancee
tk9(30000, false);
let o9 = tk9(28000, false);           // fin de sonde : 90 % de 30000 = 27000 = 90 % du plafond
eq(d9.state, 'open', 'sonde pres du plafond ouvert : levee');
eq(length(o9.events ?? []), 2, 'sonde puis levee : deux evenements');
eq(o9.events?.[0]?.type, 'probe', 'premier evenement : sonde');
eq(o9.event?.type, 'release', 'dernier evenement : levee');

// reconfiguration a chaud
core.dir_reconfigure(d5, { open_kbit: 40000, min_kbit: 5000 });
eq(d5.ceiling, 5000, 'reconfiguration : plancher applique a la bride en cours');

// --- activite des appareils (liste stable dans LuCI)
let ac = core.activity_new({ active_kbit: 64, hold_ms: 30000, tau_ms: 30000 });
let a1 = core.activity_update(ac, { '10.0.0.5': { dl: 3000, ul: 100 }, '10.0.0.6': { dl: 5, ul: 0 } }, 0);
eq(a1['10.0.0.5'].active, true, 'activite : au-dessus du seuil = actif');
eq(a1['10.0.0.6'].active, false, 'activite : bavardage de fond (5 kbit/s) = inactif');
eq(a1['10.0.0.5'].avg, 3100, 'activite : premiere mesure = moyenne');
let a2 = core.activity_update(ac, { '10.0.0.5': { dl: 0, ul: 0 }, '10.0.0.6': { dl: 0, ul: 0 } }, 2000);
eq(a2['10.0.0.5'].active, true, 'activite : un creux de 2 s ne retire pas l\'appareil');
ok(a2['10.0.0.5'].avg > 2800 && a2['10.0.0.5'].avg < 3000, 'activite : moyenne lissee apres un creux ' + a2['10.0.0.5'].avg);
let a3 = core.activity_update(ac, { '10.0.0.5': { dl: 0, ul: 0 } }, 31000);
eq(a3['10.0.0.5'].active, false, 'activite : inactif 30 s apres le dernier passage au-dessus du seuil');
eq(a3['10.0.0.6'], null, 'activite : appareil disparu des compteurs = oublie');
let a4 = core.activity_update(ac, { '10.0.0.6': { dl: 40, ul: 30 } }, 33000);
eq(a4['10.0.0.6'].active, true, 'activite : nouvel appareil au-dessus du seuil');

// --- seuil appris (bruit normal de la ligne)
let z = core.noise_new({ bin_ms: 2, max_ms: 400, half_ms: 3600000, min_n: 600 });
for (let i = 0; i < 599; i++) core.noise_push(z, 0, 10);
eq(core.noise_quantile(z, 99), null, 'bruit : rien avant min_n echantillons');
core.noise_push(z, 0, 10);
eq(core.noise_quantile(z, 99), 12, 'bruit : centile = borne haute de la case (10 ms -> 12)');
for (let i = 0; i < 400; i++) core.noise_push(z, 0, i < 390 ? 10 : 300);
eq(core.noise_quantile(z, 99), 12, 'bruit : 1 % de pics n\'atteint pas le 99e centile');
eq(core.noise_quantile(z, 99.5), 302, 'bruit : les pics comptent au-dela');
core.noise_push(z, 0, null);
core.noise_push(z, 0, -5);
eq(z.n, 1001, 'bruit : valeur absente ignoree, negative comptee a 0');
let zc = core.noise_new({ min_n: 10 });
for (let i = 0; i < 10; i++) core.noise_push(zc, 0, 5000);
eq(core.noise_quantile(zc, 50), 400, 'bruit : au-dela de max_ms, derniere case');
let zd = core.noise_new({ half_ms: 1000, min_n: 1 });
for (let i = 0; i < 100; i++) core.noise_push(zd, 0, 20);
core.noise_push(zd, 1000, 20);
eq(zd.n, 51, 'bruit : oubli de moitie apres half_ms');
core.noise_push(zd, 3500, 20);
eq(zd.n, 13.75, 'bruit : deux demi-vies d\'un coup apres une longue pause');
eq(core.sat_threshold(80, null, 20, 250), 80, 'seuil : pas encore appris = plancher');
eq(core.sat_threshold(80, 108, 20, 250), 128, 'seuil : bruit + marge');
eq(core.sat_threshold(80, 30, 20, 250), 80, 'seuil : jamais sous le plancher');
eq(core.sat_threshold(80, 400, 20, 250), 250, 'seuil : borne haute');
eq(core.sat_threshold(300, 400, 20, 250), 300, 'seuil : plancher au-dessus de la borne = plancher');
let zs = core.noise_new();
for (let i = 0; i < 700; i++) core.noise_push(zs, 0, 40);
let zr = core.noise_new();
eq(core.noise_import(zr, json(sprintf('%J', zs))), true, 'bruit : relecture apres redemarrage');
eq(core.noise_quantile(zr, 99), core.noise_quantile(zs, 99), 'bruit : meme centile apres relecture');
eq(core.noise_import(zr, { bins: 'x' }), false, 'bruit : fichier invalide refuse');
eq(core.noise_import(core.noise_new({ bin_ms: 5 }), json(sprintf('%J', zs))), false, 'bruit : autre pas de case refuse');

print(sprintf('%d tests OK, %d echecs\n', passes, fails));
exit(fails ? 1 : 0);
