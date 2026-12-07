// homeqos — logique pure (aucune entree/sortie) : analyse des sondes,
// lignes de base, detection de saturation et machine d'etat par sens.
// Teste par tests/test_core.uc.
'use strict';

const DAY_MS = 86400000;

// Ecart entre deux horodatages ICMP (ms depuis minuit UTC), passage de minuit compris.
export function wrap_ms(d) {
	if (d > DAY_MS / 2)
		d -= DAY_MS;
	else if (d < -DAY_MS / 2)
		d += DAY_MS;
	return d;
}

// Ligne fping (-l, avec ou sans --icmp-timestamp) -> { host, seq, rtt, ul?, dl? } ou null.
// ul = retard aller (Receive - Originate), dl = retard retour (Localreceive - Transmit),
// a une constante pres (decalage d'horloge) que la ligne de base absorbe.
export function parse_fping(line) {
	let m = match(line, /^(\S+)\s*: \[(\d+)\], \d+ bytes, ([0-9.]+) ms/);
	if (!m)
		return null;
	let r = { host: m[1], seq: +m[2], rtt: +m[3] };
	let t = match(line, /Originate=(\d+) Receive=(\d+) Transmit=(\d+) Localreceive=(\d+)/);
	// horodatage non standard (bit de poids fort, RFC 792) : inutilisable
	if (t && +t[2] < DAY_MS && +t[3] < DAY_MS) {
		r.ul = wrap_ms(+t[2] - +t[1]);
		r.dl = wrap_ms(+t[4] - +t[3]);
	}
	return r;
}

// Ligne de base : descend vite (nouveau minimum), monte lentement (derive d'horloge,
// changement de route). Renvoie le retard en plus de la base.
export function baseline_update(b, key, v, a_up, a_down) {
	let cur = b[key];
	if (cur == null) {
		b[key] = v;
		return 0;
	}
	cur += (v - cur) * (v < cur ? a_down : a_up);
	b[key] = cur;
	return v - cur;
}

// Detecteur par sens : fenetre des n derniers echantillons (tous reflecteurs confondus).
// Saturation si au moins k echantillons recents depassent le seuil ET viennent d'au moins
// min_hosts reflecteurs differents (un seul serveur lent ne suffit pas).
export function detector_new(n, k, max_age_ms, min_hosts) {
	return { n, k, max_age: max_age_ms, min_hosts, win: [] };
}

export function detector_push(d, now, host, delta, thr_ms) {
	push(d.win, { t: now, host, delta, bad: delta > thr_ms });
	while (length(d.win) > d.n)
		shift(d.win);
}

// Retard typique du moment : mediane des echantillons recents (>= 0).
export function detector_level(d, now) {
	let v = [];
	for (let s in d.win)
		if (now - s.t <= d.max_age)
			push(v, s.delta > 0 ? s.delta : 0);
	if (!length(v))
		return 0;
	v = sort(v, (a, b) => a - b);
	return int(v[int(length(v) / 2)]);
}

export function detector_reset(d) {
	d.win = [];
}

export function detector_state(d, now, alive_hosts) {
	let bad = 0, cnt = 0, worst = 0, hosts = {};
	for (let s in d.win) {
		if (now - s.t > d.max_age)
			continue;
		cnt++;
		if (s.delta > worst)
			worst = s.delta;
		if (s.bad) {
			bad++;
			hosts[s.host] = true;
		}
	}
	let need_hosts = d.min_hosts;
	if (alive_hosts != null && alive_hosts < need_hosts)
		need_hosts = alive_hosts > 0 ? alive_hosts : 1;
	return {
		sat: bad >= d.k && length(keys(hosts)) >= need_hosts,
		bad, cnt, worst: int(worst)
	};
}

function clampv(v, lo, hi) {
	v = int(v);
	return v < lo ? lo : (v > hi ? hi : v);
}

// Reglages d'un sens (valeurs par defaut, remplacees par la config UCI).
export const DIR_DEFAULTS = {
	open_kbit: 60000,      // plafond « ouvert » : au-dessus de la capacite de la ligne
	min_kbit: 8000,        // plancher de la bride
	sat_min_kbit: 4000,    // debit moyen (2 s) minimal du sens pour lui attribuer une saturation
	sat_ticks: 2,          // tics satures consecutifs avant de brider (un pic 4G isole ne suffit pas)
	clamp_pct: 90,         // bride = 90 % du pic recent
	down_pct: 90,          // saturation persistante : -10 %
	up_pct: 5,             // remontee par tic quand la latence est correcte
	release_load: 60,      // en dessous de cette charge (%), la demande est retombee
	release_s: 10,         // ... pendant ce temps : bride levee
	peak_ticks: 4,         // pic mesure sur 4 tics (2 s a 500 ms)
	tick_ms: 500,
	burst_probe: 1,        // sonde de rafale (box EN-DC : la 5G s'ouvre sous saturation 4G)
	burst_probe_s: 15,     // intervalle entre deux sondes
	burst_probe_ms: 1000,  // duree d'une sonde (plafond ouvert)
	open_near_pct: 90,     // bride remontee a 90 % du plafond ouvert : elle ne sert plus, levee
};

export function dir_new(name, cfg) {
	let c = { ...DIR_DEFAULTS, ...(cfg ?? {}) };
	return {
		name, cfg: c, state: 'open', ceiling: c.open_kbit, calm: 0, hist: [], sat_run: 0,
		since: 0, probe_until: 0, probe_base: 0, probe_peak: 0, next_probe: 0,
		clamps_total: 0
	};
}

// Met a jour la config sans perdre l'etat (rechargement a chaud).
export function dir_reconfigure(d, cfg) {
	d.cfg = { ...DIR_DEFAULTS, ...(cfg ?? {}) };
	if (d.state == 'open')
		d.ceiling = d.cfg.open_kbit;
	else
		d.ceiling = clampv(d.ceiling, d.cfg.min_kbit, d.cfg.open_kbit);
}

// Ajoute un evenement au resultat du tic : out.events garde l'ordre, out.event = le dernier.
function emit(out, e) {
	out.events ??= [];
	push(out.events, e);
	out.event = e;
}

function near_open(d) {
	return d.ceiling * 100 >= d.cfg.open_kbit * d.cfg.open_near_pct;
}

function open_now(d, now, out, why) {
	emit(out, { type: 'release', dir: d.name, why, duration_ms: now - d.since, ceiling: d.ceiling });
	d.state = 'open';
	d.ceiling = d.cfg.open_kbit;
	d.calm = 0;
	d.probe_until = 0;
}

// Un tic de regulation. thr = debit mesure du sens (kbit/s), sat = detection de ce sens.
// Renvoie { reset_detector, event?, events? } (events : tous les evenements du tic, dans l'ordre).
export function dir_tick(d, now, thr, sat, worst_ms) {
	let c = d.cfg;
	let out = { reset_detector: false };

	push(d.hist, thr);
	while (length(d.hist) > c.peak_ticks)
		shift(d.hist);
	let peak = 0, sum = 0;
	for (let v in d.hist) {
		sum += v;
		if (v > peak)
			peak = v;
	}
	// moyenne sur la fenetre du pic (2 s) : une rafale de 500 ms ne fait pas une demande
	let avg = sum / length(d.hist);
	d.sat_run = sat ? d.sat_run + 1 : 0;

	if (d.state == 'open') {
		d.ceiling = c.open_kbit;
		if (d.sat_run >= c.sat_ticks && avg >= c.sat_min_kbit) {
			d.state = 'clamp';
			d.since = now;
			d.calm = 0;
			d.clamps_total++;
			d.ceiling = clampv(peak * c.clamp_pct / 100, c.min_kbit, c.open_kbit);
			d.next_probe = now + c.burst_probe_s * 1000;
			out.reset_detector = true;
			emit(out, { type: 'clamp', dir: d.name, thr: peak, ceiling: d.ceiling, delay_ms: worst_ms });
		}
		return out;
	}

	// --- bride active : sonde de rafale en cours ?
	if (d.probe_until) {
		if (thr > d.probe_peak)
			d.probe_peak = thr;
		if (sat) {
			// la rafale a sature : on revient a la bride d'avant
			d.ceiling = d.probe_base;
			d.probe_until = 0;
			d.next_probe = now + c.burst_probe_s * 1000;
			out.reset_detector = true;
			emit(out, { type: 'probe', dir: d.name, result: 'saturée', peak: d.probe_peak, ceiling: d.ceiling });
		}
		else if (now >= d.probe_until) {
			let res = 'identique';
			if (d.probe_peak * 100 > d.probe_base * 110) {
				d.ceiling = clampv(d.probe_peak * c.clamp_pct / 100, c.min_kbit, c.open_kbit);
				res = 'plus haut';
			}
			else
				d.ceiling = d.probe_base;
			d.probe_until = 0;
			d.next_probe = now + c.burst_probe_s * 1000;
			emit(out, { type: 'probe', dir: d.name, result: res, peak: d.probe_peak, ceiling: d.ceiling });
			if (near_open(d))
				open_now(d, now, out, 'sonde');
		}
		return out;
	}

	let load = d.ceiling > 0 ? thr * 100 / d.ceiling : 0;
	let load_avg = d.ceiling > 0 ? avg * 100 / d.ceiling : 0;

	if (sat && load >= 50) {
		d.ceiling = clampv(d.ceiling * c.down_pct / 100, c.min_kbit, c.open_kbit);
		d.calm = 0;
		out.reset_detector = true;
	}
	else if (load_avg < c.release_load) {
		// demande retombee (en moyenne : des rafales periodiques n'empechent pas la levee)
		d.calm++;
	}
	else if (!sat && load >= c.release_load) {
		d.ceiling = clampv(d.ceiling * (100 + c.up_pct) / 100 + 100, c.min_kbit, c.open_kbit);
		d.calm = 0;
	}
	else {
		d.calm = 0;
	}

	if (d.calm * c.tick_ms >= c.release_s * 1000) {
		open_now(d, now, out, 'demande retombée');
		return out;
	}
	if (near_open(d)) {
		open_now(d, now, out, 'plafond remonté');
		return out;
	}

	// rafale : routeur goulot, latence correcte -> on rouvre brievement pour que la box
	// repasse en 5G et pour mesurer la vraie capacite
	if (c.burst_probe && !sat && load >= 90 && now >= d.next_probe) {
		d.probe_base = d.ceiling;
		d.probe_peak = 0;
		d.probe_until = now + c.burst_probe_ms;
		d.ceiling = c.open_kbit;
	}
	return out;
}

// ---------- activite des appareils ----------
// Un appareil est « actif » s'il a depasse active_kbit (envoi + reception) dans les
// hold_ms dernieres ms : un creux de 2 s ou le bavardage de fond (quelques kbit/s) ne le
// font ni apparaitre ni disparaitre. avg = moyenne glissante (constante tau_ms) de
// envoi + reception, qui donne un ordre d'affichage stable.
export function activity_new(o) {
	return {
		t: null, devs: {},
		active_kbit: o?.active_kbit ?? 64, hold_ms: o?.hold_ms ?? 30000, tau_ms: o?.tau_ms ?? 30000
	};
}

// rates : { ip: { dl, ul } } en kbit/s, mesures a l'instant now (ms).
// Retourne { ip: { avg, active } } ; les appareils absents de rates sont oublies.
export function activity_update(a, rates, now) {
	let dt = (a.t != null && now > a.t) ? now - a.t : 0;
	let devs = {}, out = {};
	for (let ip, r in rates) {
		let v = (r.dl ?? 0) + (r.ul ?? 0), p = a.devs[ip];
		let avg = (p && dt) ? p.avg + (v - p.avg) * dt / (a.tau_ms + dt) : v;
		let last = v > a.active_kbit ? now : p?.last;
		devs[ip] = { avg, last };
		out[ip] = { avg: int(avg + 0.5), active: last != null && now - last <= a.hold_ms };
	}
	a.devs = devs;
	a.t = now;
	return out;
}

// ---------- seuil appris ----------
// Bruit normal de la ligne : histogramme du retard ajoute (cases de bin_ms), alimente
// seulement quand aucun sens ne porte de demande (le retard ne vient alors pas de nous).
// Les comptes sont divises par deux toutes les half_ms : la ligne d'il y a quelques heures
// pese moins que celle de maintenant. Pas de centile avant min_n echantillons.
export function noise_new(o) {
	let bin_ms = o?.bin_ms ?? 2, max_ms = o?.max_ms ?? 400;
	let bins = [];
	for (let i = 0; i < int(max_ms / bin_ms); i++)
		push(bins, 0);
	return {
		bin_ms, max_ms, half_ms: o?.half_ms ?? 3600000, min_n: o?.min_n ?? 600,
		bins, n: 0, decayed_at: null
	};
}

export function noise_push(z, now, v) {
	if (v == null)
		return;
	if (z.decayed_at == null)
		z.decayed_at = now;
	while (now - z.decayed_at >= z.half_ms) {
		for (let i = 0; i < length(z.bins); i++)
			z.bins[i] *= 0.5;
		z.n *= 0.5;
		z.decayed_at += z.half_ms;
	}
	let i = int((v > 0 ? v : 0) / z.bin_ms);
	if (i >= length(z.bins))
		i = length(z.bins) - 1;
	z.bins[i]++;
	z.n++;
}

// Centile pct du bruit (borne haute de la case, en ms) ; null tant que l'echantillon est trop petit.
export function noise_quantile(z, pct) {
	if (z.n < z.min_n)
		return null;
	let want = z.n * pct / 100, cum = 0;
	for (let i = 0; i < length(z.bins); i++) {
		cum += z.bins[i];
		if (cum >= want)
			return (i + 1) * z.bin_ms;
	}
	return z.max_ms;
}

// Relit un etat sauve (redemarrage du service) ; refuse ce qui ne correspond pas.
export function noise_import(z, s) {
	if (type(s) != 'object' || type(s.bins) != 'array' || s.bin_ms != z.bin_ms ||
	    length(s.bins) != length(z.bins) || !(type(s.n) in ['int', 'double']))
		return false;
	for (let v in s.bins)
		if (!(type(v) in ['int', 'double']))
			return false;
	z.bins = s.bins;
	z.n = s.n;
	// horloge monotone : l'oubli repart d'ici
	z.decayed_at = null;
	return true;
}

// Seuil de saturation : bruit appris + marge, borne par cap, jamais sous le plancher du mode.
export function sat_threshold(floor, q, margin, cap) {
	if (q == null)
		return floor;
	let v = q + margin;
	if (v > cap)
		v = cap;
	return v > floor ? v : floor;
}
