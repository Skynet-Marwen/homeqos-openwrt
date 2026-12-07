// homeqos — lecture de /etc/config/homeqos (UCI) avec valeurs par defaut,
// appareils connus (config + baux DHCP statiques) et noms d'appareils.
'use strict';
import { cursor } from 'uci';
import * as fs from 'fs';

const TIERS = { prio: 1, normal: 2, low: 3 };
export const TIER_NAMES = { prio: 'prioritaire', normal: 'normal', low: 'secondaire' };

function num(v, d) {
	if (v == null || v == '')
		return d;
	let n = +v;
	return (n == n) ? n : d;    // NaN -> defaut
}

function bool(v, d) {
	if (v == null || v == '')
		return d;
	return (v == '1' || v == 'true' || v == 'on' || v == 'yes') ? 1 : 0;
}

function list(v, d) {
	if (v == null)
		return d;
	if (type(v) == 'array')
		return length(v) ? v : d;
	let l = split(trim(v), /\s+/);
	return (length(l) && l[0] != '') ? l : d;
}

// IP unique ou plage « a-b » valide pour un ensemble nft
export function valid_ip_spec(s) {
	let ip = '(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])';
	let one = regexp(sprintf('^%s\\.%s\\.%s\\.%s$', ip, ip, ip, ip));
	if (match(s, one))
		return true;
	let p = split(s, '-');
	return length(p) == 2 && match(p[0], one) && match(p[1], one);
}

function lan_subnet(u, lan_if) {
	// reseau LAN depuis /etc/config/network (interface « lan »)
	let addr = u.get('network', 'lan', 'ipaddr');
	let mask = u.get('network', 'lan', 'netmask') ?? '255.255.255.0';
	if (type(addr) == 'array')
		addr = addr[0];
	if (!addr)
		return '192.168.1.0/24';
	let pfx = null;
	if (index(addr, '/') >= 0) {
		let p = split(addr, '/');
		addr = p[0];
		pfx = +p[1];
	}
	let a = map(split(addr, '.'), x => +x);
	let m = map(split(mask, '.'), x => +x);
	if (pfx == null) {
		pfx = 0;
		for (let o in m)
			for (let b = 7; b >= 0; b--)
				if (o & (1 << b)) pfx++;
	}
	let mm = [];
	for (let i = 0, rem = pfx; i < 4; i++, rem -= 8)
		push(mm, rem >= 8 ? 255 : (rem <= 0 ? 0 : (0xff << (8 - rem)) & 0xff));
	return sprintf('%d.%d.%d.%d/%d', a[0] & mm[0], a[1] & mm[1], a[2] & mm[2], a[3] & mm[3], pfx);
}

function dir_cfg(s, d) {
	s = s ?? {};
	return {
		open_kbit: num(s.open_kbit, d.open_kbit),
		min_kbit: num(s.min_kbit, d.min_kbit),
		sat_min_kbit: num(s.sat_min_kbit, d.sat_min_kbit),
		sat_ticks: num(s.sat_ticks, 2),
		sat_delay_ms: num(s.sat_delay_ms, d.sat_delay_ms),
		sat_delay_night_ms: num(s.sat_delay_night_ms, d.sat_delay_night_ms),
		// seuil appris : centile du bruit hors charge + marge, borne, jamais sous le seuil du mode
		sat_adapt: bool(s.sat_adapt, 1),
		sat_adapt_pct: num(s.sat_adapt_pct, 99),
		sat_adapt_margin_ms: num(s.sat_adapt_margin_ms, 20),
		sat_delay_max_ms: num(s.sat_delay_max_ms, 250),
		release_s: num(s.release_s, 10),
		clamp_pct: num(s.clamp_pct, 90),
		down_pct: num(s.down_pct, 90),
		up_pct: num(s.up_pct, 5),
		burst_ms: num(s.burst_ms, d.burst_ms),
		burst_probe: bool(s.burst_probe, 1),
		burst_probe_s: num(s.burst_probe_s, 15),
		burst_probe_ms: num(s.burst_probe_ms, 1000),
		fq_target: s.fq_target ?? d.fq_target,
	};
}

// confdir : autre repertoire UCI (tests) ; par defaut /etc/config
export function load(confdir) {
	let u = confdir ? cursor(confdir) : cursor();
	let g = u.get_all('homeqos', 'main') ?? {};
	let lan_if = g.lan_if ?? 'br-lan';
	let cfg = {
		enabled: bool(g.enabled, 1),
		wan_if: g.wan_if ?? 'wan',
		lan_if,
		lan_subnet: g.lan_subnet ?? lan_subnet(u, lan_if),
		night: g.night ?? '01:00-07:00',
		status_file: g.status_file ?? '/tmp/homeqos.status',
		history_s: num(g.history_s, 300),
	};

	cfg.download = dir_cfg(u.get_all('homeqos', 'download'), {
		open_kbit: 60000, min_kbit: 8000, sat_min_kbit: 4000,
		sat_delay_ms: 50, sat_delay_night_ms: 120, burst_ms: 5, fq_target: '5ms'
	});
	cfg.upload = dir_cfg(u.get_all('homeqos', 'upload'), {
		open_kbit: 30000, min_kbit: 2000, sat_min_kbit: 1000,
		sat_delay_ms: 50, sat_delay_night_ms: 120, burst_ms: 25, fq_target: '8ms'
	});

	let p = u.get_all('homeqos', 'probe') ?? {};
	cfg.probe = {
		reflectors: list(p.reflector, ['94.140.14.14', '94.140.15.15', '45.90.28.0', '84.200.69.80', '185.222.222.222']),
		reflectors_rtt: list(p.reflector_rtt, ['1.1.1.1', '9.9.9.9', '8.8.8.8']),
		interval_active_ms: num(p.interval_active_ms, 500),
		interval_idle_ms: num(p.interval_idle_ms, 2000),
		active_kbit: num(p.active_kbit, 1500),
		detect_n: num(p.detect_n, 8),
		detect_k: num(p.detect_k, 4),
		detect_hosts: num(p.detect_hosts, 2),
		baseline_up: num(p.baseline_up, 0.002),
		baseline_down: num(p.baseline_down, 0.9),
	};

	let c = u.get_all('homeqos', 'classes') ?? {};
	cfg.classes = {
		svc_spec: c.svc_spec ?? '15:50 40:100 30:100 15:100',
		tier_rate: c.tier_rate ?? '50 35 15',
		server_bytes: num(c.server_bytes, 2000000),
		ul_stream_bytes: num(c.ul_stream_bytes, 5000000),
		ul_bulk_bytes: num(c.ul_bulk_bytes, 15000000),
		dl_stream_bytes: num(c.dl_stream_bytes, 20000000),
		dl_bulk_bytes: num(c.dl_bulk_bytes, 2000000000),
		http_bulk_bytes: num(c.http_bulk_bytes, 5000000),
		rt_udp_ports: list(c.rt_udp_port, ['3478-3481', '19302-19309']),
		bulk_ports: list(c.bulk_port, ['6881-6889', '51413']),
		default_tier: TIERS[c.default_tier] ? c.default_tier : 'normal',
		unknown_tier: TIERS[c.unknown_tier] ? c.unknown_tier : 'low',
		known: filter(list(c.known, []), valid_ip_spec),
	};

	// appareils configures
	cfg.devices = [];
	u.foreach('homeqos', 'device', function(s) {
		if (!s.ip || !valid_ip_spec(s.ip) || bool(s.enabled, 1) == 0)
			return;
		push(cfg.devices, {
			sid: s['.name'],
			name: s.name ?? s.ip,
			ip: s.ip,
			mac: s.mac ? lc(s.mac) : null,
			tier: TIERS[s.tier] ? s.tier : cfg.classes.default_tier,
			realtime: bool(s.realtime, 0),
			server: bool(s.server, 0),
		});
	});

	// baux statiques : appareils « connus » meme sans config homeqos
	cfg.static_hosts = [];
	u.foreach('dhcp', 'host', function(s) {
		let ip = s.ip;
		if (type(ip) == 'array')
			ip = ip[0];
		if (!ip || !valid_ip_spec(ip))
			return;
		let mac = s.mac;
		if (type(mac) == 'array')
			mac = mac[0];
		push(cfg.static_hosts, { ip, name: s.name, mac: mac ? lc(mac) : null });
	});

	return cfg;
}

// Nom lisible de chaque IP : config homeqos > bail statique > bail dynamique.
export function host_names(cfg) {
	let names = {};
	let leases = fs.readfile('/tmp/dhcp.leases') ?? '';
	for (let l in split(leases, '\n')) {
		let f = split(l, ' ');
		if (length(f) >= 4 && f[3] != '*')
			names[f[2]] = { name: f[3], mac: lc(f[1]), source: 'bail' };
	}
	for (let h in cfg.static_hosts)
		if (h.name)
			names[h.ip] = { name: h.name, mac: h.mac ?? names[h.ip]?.mac, source: 'bail statique' };
	for (let d in cfg.devices)
		if (index(d.ip, '-') < 0)
			names[d.ip] = { name: d.name, mac: d.mac ?? names[d.ip]?.mac, source: 'homeqos' };
	return names;
}

export function tier_mark(t) {
	return TIERS[t] ?? 2;
}
