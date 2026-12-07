// homeqos — sonde de latence : fping en continu, lu en flux dans la boucle uloop.
// Mode « ts » : horodatages ICMP (retard par sens) ; mode « rtt » : echo classique
// (repli si moins de 2 reflecteurs a horodatage repondent).
'use strict';
import * as fs from 'fs';
import * as io from 'io';
import * as uloop from 'uloop';
import { parse_fping } from 'homeqos.core';

function now_ms() {
	let t = clock(true);
	return t[0] * 1000 + int(t[1] / 1000000);
}

// on_sample(sample, kind) pour chaque reponse ; on_log(msg) pour le journal.
export function probe_new(pcfg, on_sample, on_log) {
	return {
		cfg: pcfg, on_sample, on_log: on_log ?? (() => null),
		kind: 'ts', interval: pcfg.interval_idle_ms,
		p: null, io: null, h: null, pid: 0, buf: '',
		started: 0, last: {}, samples: 0, restarts: 0,
		ts_retry_at: 0,
	};
}

export function probe_stop(P) {
	if (P.h) {
		P.h.delete();
		P.h = null;
	}
	if (P.pid > 1)
		system(sprintf('kill %d 2>/dev/null', P.pid));
	if (P.p)
		P.p.close();
	P.p = null;
	P.io = null;
	P.pid = 0;
	P.buf = '';
}

function on_line(P, l) {
	if (!P.pid) {
		P.pid = +l;     // premiere ligne : PID du shell, remplace par fping (exec)
		return;
	}
	let s = parse_fping(l);
	if (!s)
		return;
	P.last[s.host] = now_ms();
	P.samples++;
	P.on_sample(s, P.kind);
}

export function probe_start(P) {
	probe_stop(P);
	let hosts = (P.kind == 'ts') ? P.cfg.reflectors : P.cfg.reflectors_rtt;
	let cmd = sprintf('echo $$; exec fping -l -p %d %s%s 2>/dev/null',
		P.interval, (P.kind == 'ts') ? '--icmp-timestamp ' : '', join(' ', hosts));
	let p = fs.popen(cmd, 'r');
	if (!p) {
		P.on_log('sonde : fping impossible a lancer');
		return false;
	}
	P.p = p;
	P.io = io.new(p.fileno(), false);
	P.started = now_ms();
	P.last = {};
	P.h = uloop.handle(p.fileno(), function() {
		// lecture directe du descripteur : aucune ligne ne reste dans un tampon
		let d = P.io ? P.io.read(4096) : null;
		if (d == null || d == '') {
			P.on_log('sonde : fping s\'est arrete, relance');
			probe_stop(P);
			P.restarts++;
			return;
		}
		P.buf += d;
		let i;
		while ((i = index(P.buf, '\n')) >= 0) {
			let l = substr(P.buf, 0, i);
			P.buf = substr(P.buf, i + 1);
			on_line(P, l);
		}
		if (length(P.buf) > 8192)
			P.buf = '';
	}, uloop.ULOOP_READ);
	return true;
}

// Reflecteurs ayant repondu dans les max_age_ms dernieres millisecondes.
export function probe_alive(P, max_age_ms) {
	let t = now_ms(), n = 0;
	for (let h, v in P.last)
		if (t - v <= max_age_ms)
			n++;
	return n;
}

// Appele chaque seconde : relance si arrete, change de cadence ou de mode si besoin.
//   active : trafic en cours (sondes rapides)
export function probe_check(P, active) {
	let t = now_ms();
	let want = active ? P.cfg.interval_active_ms : P.cfg.interval_idle_ms;
	let restart = !P.p || want != P.interval;
	P.interval = want;

	// grace au demarrage : 3 periodes
	let grace = 3 * P.interval + 1500;
	if (P.p && t - P.started > grace) {
		let alive = probe_alive(P, 3 * P.interval + 1500);
		if (P.kind == 'ts' && alive < 2) {
			P.kind = 'rtt';
			P.ts_retry_at = t + 120000;
			// une seule ligne de journal par panne, pas a chaque nouvel essai
			if (!P.fallback_logged)
				P.on_log(sprintf('sonde : %d réflecteur(s) à horodatage, repli sur l\'aller-retour', alive));
			P.fallback_logged = true;
			restart = true;
		}
		else if (P.kind == 'ts' && alive >= 2 && P.fallback_logged) {
			P.fallback_logged = false;
			P.on_log('sonde : horodatages de retour');
		}
		else if (P.kind == 'rtt' && t >= P.ts_retry_at) {
			P.kind = 'ts';
			restart = true;
		}
		else if (alive == 0) {
			restart = true;
		}
	}
	if (restart) {
		probe_start(P);
		return true;
	}
	return false;
}

export function probe_reconfigure(P, pcfg) {
	P.cfg = pcfg;
	P.kind = 'ts';
	probe_start(P);
}
