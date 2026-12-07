// homeqos — files HTB (tc) et classement (nftables).
// Arbre par sens : 1:1 plafond -> services 1:10..1:40 -> niveaux 1:s1..1:s3,
// fq_codel par feuille avec equite par appareil (hachage IP LAN, nfct-src en envoi).
'use strict';
import * as fs from 'fs';

const SVC_NAMES = ['temps_reel', 'interactif', 'streaming', 'masse'];
const TIER_KEYS = ['prio', 'normal', 'low'];
export const SERVICES = SVC_NAMES;

function run(cmd) {
	let p = fs.popen(cmd + ' 2>/dev/null', 'r');
	if (!p)
		return null;
	let out = p.read('all');
	p.close();
	return out;
}

function feed(cmd, text) {
	let p = fs.popen(cmd + ' 2>&1', 'w');
	if (!p)
		return -1;
	p.write(text);
	return p.close();
}

function svc_spec(s) {
	let out = [];
	for (let sp in split(trim(s), /\s+/)) {
		let p = split(sp, ':');
		push(out, { rate: +p[0], ceil: +(p[1] ?? 100) });
	}
	while (length(out) < 4)
		push(out, { rate: 10, ceil: 100 });
	return slice(out, 0, 4);
}

function tier_rates(s) {
	let out = map(split(trim(s), /\s+/), x => +x);
	while (length(out) < 3)
		push(out, 10);
	return slice(out, 0, 3);
}

// rafale HTB en octets : burst_ms de debit, jamais moins d'un paquet
function burst(kbit, ms) {
	let b = int(kbit * ms / 8);
	return b < 1600 ? 1600 : b;
}

function rate_lines(verb, dev, R, cls, bms) {
	let L = [];
	push(L, sprintf('class %s dev %s parent 1: classid 1:1 htb rate %dkbit ceil %dkbit burst %d cburst %d quantum 1514',
		verb, dev, R, R, burst(R, bms), burst(R, bms)));
	let svc = svc_spec(cls.svc_spec), tr = tier_rates(cls.tier_rate);
	for (let s = 1; s <= 4; s++) {
		let sr = int(R * svc[s - 1].rate / 100), sc = int(R * svc[s - 1].ceil / 100);
		if (sr < 16) sr = 16;
		if (sc < sr) sc = sr;
		push(L, sprintf('class %s dev %s parent 1:1 classid 1:%d0 htb rate %dkbit ceil %dkbit burst %d cburst %d prio %d quantum 1514',
			verb, dev, s, sr, sc, burst(sr, bms), burst(sc, bms), s - 1));
		for (let t = 1; t <= 3; t++) {
			let x = int(sr * tr[t - 1] / 100);
			if (x < 8) x = 8;
			// priorite HTB : le service d'abord ; le niveau secondaire passe apres
			let p = 2 * (s - 1) + (t == 3 ? 1 : 0);
			// le niveau prioritaire emprunte deux fois plus vite
			let q = (t == 1) ? 3028 : 1514;
			push(L, sprintf('class %s dev %s parent 1:%d0 classid 1:%d%d htb rate %dkbit ceil %dkbit burst %d cburst %d prio %d quantum %d',
				verb, dev, s, s, t, x, sc, burst(x, bms), burst(sc, bms), p, q));
		}
	}
	return L;
}

export function set_rates(dev, R, cls, bms) {
	return feed('tc -batch -', join('\n', rate_lines('change', dev, R, cls, bms)) + '\n');
}

// dir : 'ul' (WAN, defaut 1:22, hachage nfct-src) ou 'dl' (LAN, defaut 1:99 non limite)
export function build_tree(dev, dir, R, cls, dcfg) {
	system(sprintf('tc qdisc del dev %s root >/dev/null 2>&1', dev));
	let L = [];
	let def = (dir == 'dl') ? '99' : '22';
	let key = (dir == 'dl') ? 'dst' : 'nfct-src';
	push(L, sprintf('qdisc add dev %s root handle 1: htb default %s r2q 1000', dev, def));
	push(L, sprintf('class add dev %s parent 1: classid 1:1 htb rate %dkbit ceil %dkbit quantum 1514', dev, R, R));
	if (dir == 'dl')
		// trafic du routeur et LAN<->LAN : jamais limite
		push(L, sprintf('class add dev %s parent 1: classid 1:99 htb rate 1000mbit ceil 1000mbit quantum 15140', dev));
	for (let s = 1; s <= 4; s++) {
		push(L, sprintf('class add dev %s parent 1:1 classid 1:%d0 htb rate 100kbit ceil %dkbit prio %d quantum 1514', dev, s, R, s - 1));
		for (let t = 1; t <= 3; t++) {
			push(L, sprintf('class add dev %s parent 1:%d0 classid 1:%d%d htb rate 50kbit ceil %dkbit quantum 1514', dev, s, s, t, R));
			push(L, sprintf('qdisc add dev %s parent 1:%d%d handle %d%d: fq_codel target %s interval 100ms', dev, s, t, s, t, dcfg.fq_target));
			push(L, sprintf('filter add dev %s parent %d%d: handle 1 protocol all flow hash keys %s divisor 1024', dev, s, t, key));
		}
	}
	let rc = feed('tc -batch -', join('\n', L) + '\n');
	if (rc != 0)
		return rc;
	return set_rates(dev, R, cls, dcfg.burst_ms);
}

export function teardown(cfg) {
	system(sprintf('tc qdisc del dev %s root >/dev/null 2>&1', cfg.wan_if));
	system(sprintf('tc qdisc del dev %s root >/dev/null 2>&1', cfg.lan_if));
	system('nft delete table inet homeqos >/dev/null 2>&1');
}

export function tree_ok(dev) {
	let o = run(sprintf('tc qdisc show dev %s root', dev));
	return o != null && index(o, 'htb 1:') >= 0;
}

export function table_ok() {
	return system('nft list table inet homeqos >/dev/null 2>&1') == 0;
}

function elems(l) {
	return length(l) ? sprintf('elements = { %s }', join(', ', l)) : '';
}

function uniq(l) {
	let seen = {}, out = [];
	for (let x in l)
		if (!seen[x]) { seen[x] = true; push(out, x); }
	return out;
}

// Regles nftables generees depuis la config.
export function ruleset(cfg) {
	let c = cfg.classes;
	let single = {}, range = {};
	for (let t in TIER_KEYS) { single[t] = []; range[t] = []; }
	let known = [], servers = [], rt = [];
	for (let d in cfg.devices) {
		push(index(d.ip, '-') >= 0 ? range[d.tier] : single[d.tier], d.ip);
		push(known, d.ip);
		if (d.server) push(servers, d.ip);
		if (d.realtime) push(rt, d.ip);
	}
	for (let h in cfg.static_hosts) push(known, h.ip);
	for (let k in c.known) push(known, k);

	let mark = { prio: '0x21', normal: '0x22', low: '0x23' };
	let cls = [];
	for (let s = 1; s <= 4; s++)
		for (let t = 1; t <= 3; t++)
			push(cls, sprintf('0x%d%d : 1:%d%d', s, t, s, t));

	let sets = '';
	for (let t in TIER_KEYS) {
		sets += sprintf('\tset hq_%s_r { type ipv4_addr; flags interval; auto-merge; %s }\n', t, elems(uniq(range[t])));
		sets += sprintf('\tset hq_%s { type ipv4_addr; flags interval; auto-merge; %s }\n', t, elems(uniq(single[t])));
	}

	// marquage du niveau : defaut, puis plages, puis IP precises (l'IP precise gagne)
	let tier_rules = function(fld) {
		let r = sprintf('\t\t%s %s meta mark set %s\n', fld, cfg.lan_subnet, mark[c.default_tier]);
		for (let t in TIER_KEYS) r += sprintf('\t\t%s @hq_%s_r meta mark set %s\n', fld, t, mark[t]);
		for (let t in TIER_KEYS) r += sprintf('\t\t%s @hq_%s meta mark set %s\n', fld, t, mark[t]);
		r += sprintf('\t\t%s %s %s != @hq_known meta mark set %s\n', fld, cfg.lan_subnet, fld, mark[c.unknown_tier]);
		return r;
	};

	return `table inet homeqos {
${sets}	set hq_known { type ipv4_addr; flags interval; auto-merge; ${elems(uniq(known))} }
	set hq_servers { type ipv4_addr; flags interval; auto-merge; ${elems(uniq(servers))} }
	set hq_rt { type ipv4_addr; flags interval; auto-merge; ${elems(uniq(rt))} }
	set hq_rt_udp { type inet_service; flags interval; auto-merge; ${elems(c.rt_udp_ports)} }
	set hq_bulk_ports { type inet_service; flags interval; auto-merge; ${elems(c.bulk_ports)} }
	set hq_acct_dl { type ipv4_addr; flags dynamic, timeout; timeout 15m; size 4096; counter; }
	set hq_acct_ul { type ipv4_addr; flags dynamic, timeout; timeout 15m; size 4096; counter; }
	map hq_cls { type mark : classid; elements = { ${join(', ', cls)} } }

	# marque : quartet bas = niveau (1 prioritaire, 2 normal, 3 secondaire),
	#          quartet haut = service (1 temps reel, 2 interactif, 3 streaming, 4 masse)
	chain to_rt { meta mark set meta mark & 0x0f | 0x10; }
	chain to_stream { meta mark set meta mark & 0x0f | 0x30; }
	chain to_bulk { meta mark set meta mark & 0x0f | 0x40; }

	chain ul {
		type filter hook postrouting priority mangle; policy accept;
		oifname != "${cfg.wan_if}" return
		ip saddr ${cfg.lan_subnet} update @hq_acct_ul { ip saddr }
		meta mark set 0x22
${tier_rules('ip saddr')}		jump svc_ul
		meta priority set meta mark map @hq_cls
	}
	chain svc_ul {
		ip saddr @hq_rt goto to_rt
		meta l4proto { icmp, ipv6-icmp } goto to_rt
		meta l4proto { tcp, udp } th dport { 53, 853 } goto to_rt
		tcp flags & (fin|syn|rst|psh|ack|urg) == ack meta length <= 100 goto to_rt
		tcp flags & (syn|rst) == syn goto to_rt
		udp dport @hq_rt_udp goto to_rt
		udp dport != 443 meta length <= 400 goto to_rt
		tcp dport 22 ct original bytes < 1000000 goto to_rt
		ip dscp ef goto to_rt
		ip saddr @hq_servers ct direction original ct original bytes > ${c.server_bytes} goto to_bulk
		ip saddr @hq_servers ct direction reply ct reply bytes > ${c.server_bytes} goto to_bulk
		meta l4proto { tcp, udp } th dport @hq_bulk_ports goto to_bulk
		meta l4proto { tcp, udp } th sport @hq_bulk_ports goto to_bulk
		ct direction original ct original bytes > ${c.ul_bulk_bytes} goto to_bulk
		ct direction reply ct reply bytes > ${c.ul_bulk_bytes} goto to_bulk
		ct direction original ct original bytes > ${c.ul_stream_bytes} goto to_stream
		ct direction reply ct reply bytes > ${c.ul_stream_bytes} goto to_stream
	}

	chain dl {
		type filter hook postrouting priority mangle; policy accept;
		oifname != "${cfg.lan_if}" return
		iifname != "${cfg.wan_if}" return
		ip daddr ${cfg.lan_subnet} update @hq_acct_dl { ip daddr }
		meta mark set 0x22
${tier_rules('ip daddr')}		jump svc_dl
		meta priority set meta mark map @hq_cls
	}
	chain svc_dl {
		ip daddr @hq_rt goto to_rt
		meta l4proto { icmp, ipv6-icmp } goto to_rt
		meta l4proto { tcp, udp } th sport { 53, 853 } goto to_rt
		tcp flags & (fin|syn|rst|psh|ack|urg) == ack meta length <= 100 goto to_rt
		tcp flags & (syn|rst) == syn goto to_rt
		udp sport @hq_rt_udp goto to_rt
		udp sport != 443 meta length <= 400 goto to_rt
		tcp sport 22 ct reply bytes < 1000000 goto to_rt
		ip dscp ef goto to_rt
		ip daddr @hq_servers ct direction original ct original bytes > ${c.server_bytes} goto to_bulk
		ip daddr @hq_servers ct direction reply ct reply bytes > ${c.server_bytes} goto to_bulk
		meta l4proto { tcp, udp } th dport @hq_bulk_ports goto to_bulk
		meta l4proto { tcp, udp } th sport @hq_bulk_ports goto to_bulk
		# telechargement HTTP en clair (Windows Update, Steam, jeux, depots) : masse
		tcp sport 80 ct direction reply ct reply bytes > ${c.http_bulk_bytes} goto to_bulk
		ct direction reply ct reply bytes > ${c.dl_bulk_bytes} goto to_bulk
		ct direction original ct original bytes > ${c.dl_bulk_bytes} goto to_bulk
		ct direction reply ct reply bytes > ${c.dl_stream_bytes} goto to_stream
		ct direction original ct original bytes > ${c.dl_stream_bytes} goto to_stream
	}
}
`;
}

// Charge les regles : la table est remplacee d'un bloc (pas de trou de classement).
export function load_rules(cfg) {
	let txt = ruleset(cfg);
	let exists = table_ok();
	let pre = exists ? 'flush table inet homeqos\ndelete table inet homeqos\n' : '';
	let rc = feed('nft -f -', pre + txt);
	if (rc != 0) {
		fs.writefile('/tmp/homeqos.nft.err', txt);
		return rc;
	}
	return 0;
}

// Octets par classe HTB : { '1:21': n, ... }
export function class_bytes(dev) {
	let o = run(sprintf('tc -s -j class show dev %s', dev));
	let out = {};
	if (!o)
		return out;
	let j = json(o);
	for (let c in (j ?? []))
		if (c.handle && c.stats)
			out[c.handle] = c.stats.bytes;
	return out;
}

// Octets par IP depuis les ensembles de comptage
export function acct(set) {
	let o = run(sprintf('nft -j list set inet homeqos %s', set));
	let out = {};
	if (!o)
		return out;
	let j = json(o);
	for (let e in (j?.nftables ?? []))
		if (e.set)
			for (let el in (e.set.elem ?? []))
				if (el.elem?.counter)
					out[el.elem.val] = el.elem.counter.bytes;
	return out;
}

// Debit par service (kbit/s) a partir de deux releves de class_bytes
export function services_rate(prev, cur, dt_ms) {
	let out = {};
	for (let s = 1; s <= 4; s++) {
		let sum = 0;
		for (let t = 1; t <= 3; t++) {
			let h = sprintf('1:%d%d', s, t);
			if (prev[h] != null && cur[h] != null && cur[h] >= prev[h])
				sum += cur[h] - prev[h];
		}
		out[SVC_NAMES[s - 1]] = dt_ms > 0 ? int(sum * 8 / dt_ms) : 0;
	}
	return out;
}
