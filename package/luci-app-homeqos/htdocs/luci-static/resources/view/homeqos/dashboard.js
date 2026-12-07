'use strict';
'require view';
'require rpc';
'require poll';
'require ui';
'require dom';

/*
 * homeqos dashboard.
 * State per direction, 5-minute rate chart (clamp as a dotted line + "clamp active"
 * lanes), added delay per direction with its threshold, active devices (tier editable
 * in place), recent saturations. Refreshed every second without layout jumps.
 */

const callStatus = rpc.declare({ object: 'homeqos', method: 'status' });
const callHistory = rpc.declare({ object: 'homeqos', method: 'history', params: ['since'] });
const callDevices = rpc.declare({ object: 'homeqos', method: 'devices' });
const callEvents = rpc.declare({ object: 'homeqos', method: 'events' });
const callSetDevice = rpc.declare({ object: 'homeqos', method: 'set_device', params: ['ip', 'tier'] });
const callInit = rpc.declare({ object: 'luci', method: 'setInitAction', params: ['name', 'action'], expect: { result: false } });

const SVG_NS = 'http://www.w3.org/2000/svg';
const WINDOW_S = 300;
const TIERS = [['prio', _('Priority')], ['normal', _('Normal')], ['low', _('Secondary')]];
/* keys of the daemon's "rule" field (devices method) */
const RULES = {
	appareil: [_('configured'), _('Tier set for this device')],
	plage: [_('range'), _('Tier inherited from an address range')],
	connu: [_('known'), _('Known device (static lease): default tier')],
	inconnu: [_('unknown'), _('Unknown device: tier for unknown devices')]
};
/* keys of the daemon's per-service rates (status method) */
const SVC = [['temps_reel', _('Real-time')], ['interactif', _('Interactive')], ['streaming', _('Streaming')], ['masse', _('Bulk')]];
const DIRS = {
	download: { label: _('Download'), delay: _('Added download delay'), icon: 'down', s: 1, arrow: '↓' },
	upload: { label: _('Upload'), delay: _('Added upload delay'), icon: 'up', s: 2, arrow: '↑' }
};
/* values of the daemon's event fields "why" (release) and "result" (probe) */
const WHY = { 'sonde': _('probe'), 'demande retombée': _('demand dropped'), 'plafond remonté': _('ceiling back up') };
const PROBE_RESULT = { 'saturée': _('saturated'), 'identique': _('unchanged'), 'plus haut': _('higher') };

/* Lucide icons (ISC licence), 1.5 stroke set in homeqos.css */
const ICONS = {
	down: '<path d="M12 5v14"/><path d="m19 12-7 7-7-7"/>',
	up: '<path d="m5 12 7-7 7 7"/><path d="M12 19V5"/>',
	latency: '<path d="M22 12h-2.48a2 2 0 0 0-1.93 1.46l-2.35 8.36a.25.25 0 0 1-.48 0L9.24 2.18a.25.25 0 0 0-.48 0l-2.35 8.36A2 2 0 0 1 4.49 12H2"/>',
	pause: '<rect x="14" y="4" width="4" height="16" rx="1"/><rect x="6" y="4" width="4" height="16" rx="1"/>',
	play: '<path d="M6 4.5v15a1 1 0 0 0 1.5.86l12-7.5a1 1 0 0 0 0-1.72l-12-7.5A1 1 0 0 0 6 4.5z"/>',
	off: '<path d="M12 2v10"/><path d="M18.4 6.6a9 9 0 1 1-12.77.04"/>',
	moon: '<path d="M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z"/>'
};

function icon(name, cls) {
	const s = document.createElementNS(SVG_NS, 'svg');
	s.setAttribute('viewBox', '0 0 24 24');
	s.setAttribute('class', 'hq-icon' + (cls ? ' ' + cls : ''));
	s.setAttribute('aria-hidden', 'true');
	s.setAttribute('focusable', 'false');
	s.innerHTML = ICONS[name];
	return s;
}

function S(tag, attrs, parent) {
	const el = document.createElementNS(SVG_NS, tag);
	for (const k in (attrs || {}))
		el.setAttribute(k, attrs[k]);
	if (parent)
		parent.appendChild(el);
	return el;
}

/* ---------- formats (language of the LuCI page) ---------- */
let LANG;
try {
	LANG = Intl.getCanonicalLocales(String(document.documentElement.lang || '').replace(/_/g, '-'))[0];
}
catch (e) {
	LANG = undefined;
}
const NF0 = new Intl.NumberFormat(LANG, { maximumFractionDigits: 0, useGrouping: false });
const NF1 = new Intl.NumberFormat(LANG, { minimumFractionDigits: 1, maximumFractionDigits: 1, useGrouping: false });
const NFT = new Intl.NumberFormat(LANG, { maximumFractionDigits: 3, useGrouping: false });

function num1(v) {
	return (v >= 100 ? NF0 : NF1).format(v);
}
function mbit(k) {
	if (k == null || isNaN(k)) return '–';
	return k >= 1000 ? num1(k / 1000) + ' Mbit/s' : Math.round(k) + ' kbit/s';
}
function mbitParts(k) {
	if (k >= 1000) return [num1(k / 1000), 'Mbit/s'];
	return [String(Math.round(k || 0)), 'kbit/s'];
}
function hms(t) {
	const d = new Date(t * 1000);
	return d.toLocaleTimeString(LANG, { hour: '2-digit', minute: '2-digit', second: '2-digit' });
}
function duration(s) {
	if (s < 60) return s + ' s';
	if (s < 3600) return Math.floor(s / 60) + ' min ' + (s % 60) + ' s';
	return Math.floor(s / 3600) + ' h ' + Math.floor((s % 3600) / 60) + ' min';
}
function niceMax(v) {
	if (!(v > 0)) return 1;
	const p = Math.pow(10, Math.floor(Math.log10(v)));
	for (const m of [1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10])
		if (m * p >= v) return m * p;
	return 10 * p;
}
function ticks(max, n) {
	const raw = max / n, p = Math.pow(10, Math.floor(Math.log10(raw)));
	let step = p;
	for (const m of [1, 2, 2.5, 5, 10])
		if (m * p >= raw) { step = m * p; break; }
	const out = [];
	for (let v = 0; v <= max + 1e-9; v += step) out.push(+v.toFixed(6));
	return out;
}

return view.extend({
	handleSave: null,
	handleSaveApply: null,
	handleReset: null,

	load() {
		return Promise.all([
			L.resolveDefault(callStatus(), null),
			L.resolveDefault(callHistory(0), null),
			L.resolveDefault(callDevices(), null),
			L.resolveDefault(callEvents(), null)
		]);
	},

	/* ================= initial rendering ================= */
	render(data) {
		this.points = (data[1] && data[1].points) || [];
		this.paused = false;
		this.hover = null;
		this.devRows = {};
		this.showAll = false;
		this.tick = 0;

		this.offlineEl = E('div', { 'class': 'hq-offline', 'role': 'alert', 'hidden': true }, [
			icon('off', 'hq-icon-lg'),
			E('div', {}, [
				E('strong', {}, _('The homeqos service is not responding')),
				E('div', { 'class': 'hq-meta' }, _('Without it there is no clamp and no priority: the network works normally, without protection against saturation'))
			]),
			E('button', { 'class': 'btn cbi-button cbi-button-action hq-btn', 'click': ui.createHandlerFn(this, 'handleStart') }, _('Start service'))
		]);

		this.summaryEl = E('div', { 'class': 'hq-summary', 'role': 'status', 'aria-live': 'polite' });
		this.metaEl = E('div', { 'class': 'hq-meta' });

		this.cards = {};
		const kpis = E('div', { 'class': 'hq-kpis' }, [
			this.renderDirCard('download'),
			this.renderDirCard('upload'),
			this.renderLatencyCard()
		]);

		const chartPanel = this.renderChartPanel();
		const cols = E('div', { 'class': 'hq-cols' }, [
			this.renderDevicesPanel(),
			this.renderEventsPanel()
		]);
		this.dataEls = [kpis, chartPanel, cols];

		const root = E('div', { 'class': 'hq-root' }, [
			E('link', { 'rel': 'stylesheet', 'href': L.resource('homeqos/homeqos.css') }),
			E('div', { 'class': 'hq-head' }, [
				E('h2', {}, 'homeqos'),
				this.summaryEl
			]),
			E('p', { 'class': 'hq-lead' }, _('Open by default: every device gets all the free bandwidth. The clamp only acts when the line really saturates, one direction at a time; priorities only matter then.')),
			this.offlineEl,
			kpis,
			chartPanel,
			cols,
			this.metaEl
		]);

		this.updateStatus(data[0]);
		this.updateDevices(data[2]);
		this.updateEvents(data[3]);
		requestAnimationFrame(() => this.drawCharts());

		this.resizeObs = new ResizeObserver(() => this.drawCharts());
		this.resizeObs.observe(this.chartEl);
		poll.add(L.bind(this.refresh, this), 1);
		return root;
	},

	renderDirCard(dir) {
		const d = DIRS[dir];
		const c = {};
		c.badge = E('span', { 'class': 'hq-state' });
		c.big = E('div', { 'class': 'hq-big' });
		c.ceil = E('span', {});
		c.load = E('span', {});
		c.meterBar = E('span', {});
		c.meterMark = E('i', {});
		c.meter = E('div', { 'class': 'hq-meter', 'role': 'meter', 'aria-valuemin': '0', 'aria-label': d.delay }, [c.meterBar, c.meterMark]);
		c.delay = E('span', {});
		c.thr = E('span', {});
		c.today = E('span', {});
		c.burst = E('span', {});
		c.svc = {};
		const svc = E('div', { 'class': 'hq-svc', 'aria-label': _('Rate per service') }, [
			E('div', { 'class': 'hq-svc-cap' }, _('Per service, Mbit/s')),
			...SVC.map(([k, label]) => E('div', {}, [c.svc[k] = E('b', {}, '–'), label]))
		]);
		this.cards[dir] = c;
		return E('section', { 'class': 'hq-card hq-dir-' + (dir == 'download' ? 'down' : 'up'), 'aria-label': d.label }, [
			E('div', { 'class': 'hq-card-head' }, [
				E('h3', { 'class': 'hq-card-title' }, [icon(d.icon), d.label]),
				c.badge
			]),
			c.big,
			E('div', { 'class': 'hq-line' }, [c.ceil, c.load]),
			c.meter,
			E('div', { 'class': 'hq-line' }, [c.delay, c.thr]),
			E('div', { 'class': 'hq-line' }, [c.today, c.burst]),
			svc
		]);
	},

	renderLatencyCard() {
		const c = {};
		c.big = E('div', { 'class': 'hq-big' });
		c.base = E('span', {});
		c.probe = E('span', {});
		c.refl = E('span', {});
		c.mode = E('span', {});
		c.devs = E('span', {});
		c.badge = E('span', { 'class': 'hq-state' });
		this.cards.latency = c;
		return E('section', { 'class': 'hq-card', 'aria-label': _('Latency') }, [
			E('div', { 'class': 'hq-card-head' }, [
				E('h3', { 'class': 'hq-card-title' }, [icon('latency'), _('Latency')]),
				c.badge
			]),
			c.big,
			E('div', { 'class': 'hq-line' }, [c.base, c.devs]),
			E('div', { 'class': 'hq-line' }, [c.probe]),
			E('div', { 'class': 'hq-line' }, [c.refl]),
			E('div', { 'class': 'hq-line' }, [c.mode])
		]);
	},

	renderChartPanel() {
		this.pauseBtn = E('button', {
			'class': 'btn cbi-button hq-btn',
			'aria-pressed': 'false',
			'click': () => this.togglePause()
		}, [icon('pause'), _('Pause')]);

		this.chartEl = E('div', {
			'class': 'hq-chart',
			'tabindex': '0',
			'role': 'img',
			'aria-label': _('Rates and delays over the last 5 minutes. Use the left and right arrow keys to browse the values.')
		});
		this.svgMain = S('svg', { 'height': 210, 'aria-hidden': 'true' });
		this.lanesTitle = E('div', { 'class': 'hq-sub' }, _('Clamp active'));
		this.svgLanes = S('svg', { 'height': 34, 'aria-hidden': 'true' });
		this.delayTitle = E('div', { 'class': 'hq-sub' }, _('Added delay per direction (ms)'));
		this.svgDelay = S('svg', { 'height': 96, 'aria-hidden': 'true' });
		this.tipEl = E('div', { 'class': 'hq-tip', 'hidden': true });
		this.chartEl.appendChild(this.svgMain);
		this.chartEl.appendChild(this.lanesTitle);
		this.chartEl.appendChild(this.svgLanes);
		this.chartEl.appendChild(this.delayTitle);
		this.chartEl.appendChild(this.svgDelay);
		this.chartEl.appendChild(this.tipEl);

		this.chartEl.addEventListener('pointermove', ev => this.onPointer(ev));
		this.chartEl.addEventListener('pointerleave', () => { this.hover = null; this.drawHover(); });
		this.chartEl.addEventListener('keydown', ev => this.onKey(ev));
		this.chartEl.addEventListener('blur', () => { this.hover = null; this.drawHover(); });

		this.valuesBody = E('tbody', {});
		this.valuesEl = E('details', { 'class': 'hq-values', 'toggle': () => this.renderValues() }, [
			E('summary', {}, _('Values of the last 60 seconds')),
			E('div', { 'class': 'hq-table-wrap' }, E('table', { 'class': 'hq-table' }, [
				E('thead', {}, E('tr', {}, [
					E('th', {}, _('Time')), E('th', { 'class': 'num' }, _('Download')), E('th', { 'class': 'num' }, _('Clamp ↓')),
					E('th', { 'class': 'num' }, _('Upload')), E('th', { 'class': 'num' }, _('Clamp ↑')),
					E('th', { 'class': 'num' }, _('Delay ↓')), E('th', { 'class': 'num' }, _('Delay ↑'))
				])),
				this.valuesBody
			]))
		]);

		return E('section', { 'class': 'hq-panel', 'aria-label': _('Rate over the last 5 minutes') }, [
			E('div', { 'class': 'hq-panel-head' }, [
				E('h3', {}, _('Rate — last 5 minutes')),
				E('ul', { 'class': 'hq-legend' }, [
					E('li', {}, [E('span', { 'class': 'hq-sw hq-sw-s1' }), _('Download')]),
					E('li', {}, [E('span', { 'class': 'hq-sw hq-sw-s2' }), _('Upload')]),
					E('li', {}, [E('span', { 'class': 'hq-sw hq-sw-ceil' }), _('Clamp ceiling')]),
					E('li', {}, [E('span', { 'class': 'hq-sw hq-sw-zone' }), _('Clamp active')])
				]),
				this.pauseBtn
			]),
			this.chartEl,
			this.valuesEl
		]);
	},

	renderDevicesPanel() {
		this.devBody = E('tbody', {});
		this.devEmpty = E('div', { 'class': 'hq-empty', 'hidden': true }, _('No device has exchanged data with the Internet recently'));
		this.devToggle = E('button', { 'class': 'btn cbi-button hq-btn', 'click': () => { this.showAll = !this.showAll; this.updateDevices(this.lastDevices); } }, '');
		this.devCount = E('span', {});
		this.devLive = E('span', { 'class': 'hq-sr', 'role': 'status', 'aria-live': 'polite' });
		return E('section', { 'class': 'hq-panel', 'aria-label': _('Active devices') }, [
			E('div', { 'class': 'hq-panel-head' }, [
				E('h3', {}, _('Active devices')),
				E('span', { 'class': 'hq-meta' }, _('The tier only matters when the line saturates'))
			]),
			E('div', { 'class': 'hq-table-wrap' }, E('table', { 'class': 'hq-table hq-dev' }, [
				E('thead', {}, E('tr', {}, [
					E('th', {}, _('Device')),
					E('th', {}, _('Tier')),
					E('th', { 'class': 'num' }, [icon('down'), ' ', _('Download')]),
					E('th', { 'class': 'num' }, [icon('up'), ' ', _('Upload')]),
					E('th', { 'class': 'hq-col-rule' }, _('Rule'))
				])),
				this.devBody
			])),
			this.devEmpty,
			E('div', { 'class': 'hq-foot' }, [this.devCount, this.devToggle]),
			this.devLive
		]);
	},

	renderEventsPanel() {
		this.evList = E('ul', { 'class': 'hq-events' });
		this.evToday = E('span', {});
		return E('section', { 'class': 'hq-panel', 'aria-label': _('Recent saturations') }, [
			E('div', { 'class': 'hq-panel-head' }, [
				E('h3', {}, _('Recent saturations')),
				this.evToday
			]),
			this.evList
		]);
	},

	/* ================= updates ================= */
	refresh() {
		this.tick++;
		const since = this.points.length ? this.points[this.points.length - 1][0] : 0;
		const jobs = [
			L.resolveDefault(callStatus(), null).then(st => this.updateStatus(st)),
			L.resolveDefault(callHistory(since), null).then(h => this.appendHistory(h))
		];
		if (this.tick % 2 == 0)
			jobs.push(L.resolveDefault(callDevices(), null).then(d => this.updateDevices(d)));
		if (this.tick % 5 == 0)
			jobs.push(L.resolveDefault(callEvents(), null).then(e => this.updateEvents(e)));
		return Promise.all(jobs);
	},

	handleStart() {
		return callInit('homeqos', 'start').then(() => {
			ui.addNotification(null, E('p', _('homeqos service started')), 'info');
		});
	},

	/* status = a lamp and its words (the words carry the meaning, the lamp the colour) */
	setState(el, kind, text) {
		el.className = 'hq-state hq-' + kind;
		dom.content(el, [E('span', { 'class': 'hq-lamp', 'aria-hidden': 'true' }), text]);
	},

	updateStatus(st) {
		this.status = st;
		const online = !!(st && st.download);
		this.offlineEl.hidden = online;
		for (const el of this.dataEls)
			el.hidden = !online;
		if (!online) {
			this.metaEl.textContent = '';
			this.setState(this.summaryEl, 'crit', _('Service stopped'));
			return;
		}

		const clamped = ['download', 'upload'].filter(d => st[d].state == 'clamp');
		if (!clamped.length)
			this.setState(this.summaryEl, 'ok', _('Line flowing: no clamp'));
		else if (clamped.length == 2)
			this.setState(this.summaryEl, 'warn', _('Saturation contained: download and upload clamped'));
		else if (clamped[0] == 'download')
			this.setState(this.summaryEl, 'warn', _('Saturation contained: download clamped'));
		else
			this.setState(this.summaryEl, 'warn', _('Saturation contained: upload clamped'));

		for (const dir of ['download', 'upload']) {
			const s = st[dir], c = this.cards[dir];
			const [v, unit] = mbitParts(s.thr);
			dom.content(c.big, [v, E('small', {}, unit)]);

			if (s.state == 'clamp' && s.probing)
				this.setState(c.badge, 'info', _('Burst probe'));
			else if (s.state == 'clamp')
				this.setState(c.badge, 'warn', _('Clamped'));
			else
				this.setState(c.badge, 'ok', _('Open'));

			if (s.state == 'clamp') {
				const since = s.since ? duration(Math.max(0, st.time - s.since)) : '';
				dom.content(c.ceil, [_('Clamp'), ' ', E('b', {}, mbit(s.ceiling)), since ? ' ' + _('for %s').format(since) : '']);
				c.load.textContent = _('load %s%%').format(s.load);
			}
			else {
				dom.content(c.ceil, [_('Open ceiling'), ' ', E('b', {}, mbit(s.open_kbit))]);
				c.load.textContent = '';
			}

			const thr = s.threshold_ms || 50;
			const scale = thr * 1.5;
			const pct = Math.min(100, Math.max(0, s.owd / scale * 100));
			c.meterBar.style.transform = 'scaleX(' + (pct / 100).toFixed(3) + ')';
			c.meterMark.style.left = (thr / scale * 100).toFixed(1) + '%';
			c.meter.style.setProperty('--hq-c', s.owd >= thr ? 'var(--hq-crit)' : (s.owd >= thr * 0.6 ? 'var(--hq-warn)' : 'var(--hq-ok)'));
			c.meter.setAttribute('aria-valuenow', s.owd);
			c.meter.setAttribute('aria-valuemax', Math.round(scale));
			c.meter.setAttribute('aria-valuetext', _('+%s ms, threshold %s ms').format(s.owd, thr));
			dom.content(c.delay, [_('Added delay'), ' ', E('b', {}, '+' + s.owd + ' ms')]);
			c.thr.textContent = (s.adapt && s.noise_ms != null && thr > s.floor_ms)
				? _('threshold %s ms, learned').format(thr) : _('threshold %s ms').format(thr);
			dom.content(c.today, [_('Saturations today'), ' ', E('b', {}, String(s.clamps_today))]);
			c.burst.textContent = _('burst %s ms').format(s.burst_ms) + (s.burst_probe ? ' · ' + _('probe') : '');

			const sv = (st.services && st.services[dir]) || {};
			for (const [k] of SVC)
				c.svc[k].textContent = sv[k] != null ? NF1.format(sv[k] / 1000) : '–';
		}

		const l = this.cards.latency;
		dom.content(l.big, [String(st.rtt || '–'), E('small', {}, _('ms round trip'))]);
		dom.content(l.base, [_('Base'), ' ', E('b', {}, (st.rtt_base || '–') + ' ms')]);
		dom.content(l.devs, [_('Active devices'), ' ', E('b', {}, String(st.devices_active))]);
		const p = st.probe || {};
		l.probe.textContent = _('Probe: %s · every %s s').format(
			p.kind == 'ts' ? _('timestamps (delay per direction)') : _('round trip (fallback)'),
			NFT.format((p.interval_ms || 0) / 1000));
		const alive = (st.reflectors || []).filter(r => r.alive).length;
		l.refl.textContent = _('Reflectors: %d of %d responding').format(alive, (st.reflectors || []).length);
		dom.content(l.mode, st.night ? [icon('moon'), ' ', _('Night mode: relaxed thresholds')] : [_('Day mode')]);
		if (p.kind == 'ts' && alive >= 2)
			this.setState(l.badge, 'ok', _('Reliable measurement'));
		else if (alive >= 1)
			this.setState(l.badge, 'warn', _('Degraded measurement'));
		else
			this.setState(l.badge, 'crit', _('No measurement'));

		this.metaEl.textContent = 'homeqos ' + st.version + ' · ' + st.wan_if + ' → ' + st.lan_if +
			' · ' + _('up for %s').format(duration(st.uptime || 0));
	},

	appendHistory(h) {
		if (!h || !h.points)
			return;
		if (h.points.length) {
			const last = this.points.length ? this.points[this.points.length - 1][0] : 0;
			for (const p of h.points)
				if (p[0] > last) this.points.push(p);
			const cut = this.points[this.points.length - 1][0] - WINDOW_S;
			while (this.points.length && this.points[0][0] < cut)
				this.points.shift();
		}
		if (!this.paused)
			this.drawCharts();
		if (this.valuesEl.open && !this.paused)
			this.renderValues();
	},

	togglePause() {
		this.paused = !this.paused;
		this.pauseBtn.setAttribute('aria-pressed', this.paused ? 'true' : 'false');
		dom.content(this.pauseBtn, this.paused ? [icon('play'), _('Resume')] : [icon('pause'), _('Pause')]);
		if (!this.paused)
			this.drawCharts();
	},

	/* ================= charts (SVG, no library) ================= */
	geom() {
		const w = Math.max(300, this.chartEl.clientWidth || 600);
		const narrow = w < 520;
		return { w, pl: 44, pr: narrow ? 12 : 100, narrow };
	},

	drawCharts() {
		if (!this.chartEl || !this.chartEl.isConnected)
			return;
		const P = this.points, g = this.geom();
		const tEnd = P.length ? P[P.length - 1][0] : Math.floor(Date.now() / 1000);
		const tStart = tEnd - WINDOW_S;
		const X = t => g.pl + (t - tStart) / WINDOW_S * (g.w - g.pl - g.pr);
		this.view = { tStart, tEnd, X, g };

		/* --- rate --- */
		const H = 210, pt = 20, pb = 22;
		let maxK = 0;
		for (const p of P) maxK = Math.max(maxK, p[1], p[2], p[3], p[4]);
		const yMax = niceMax(maxK / 1000 * 1.08);
		const Y = v => pt + (1 - v / 1000 / yMax) * (H - pt - pb);
		const svg = this.svgMain;
		svg.textContent = '';
		svg.setAttribute('width', g.w);
		const grid = S('g', { 'class': 'hq-grid' }, svg);
		for (const tv of ticks(yMax, 4)) {
			const y = pt + (1 - tv / yMax) * (H - pt - pb);
			S('line', { x1: g.pl, x2: g.w - g.pr, y1: y, y2: y }, grid);
			S('text', { x: g.pl - 6, y: y + 4, 'text-anchor': 'end' }, svg).textContent = NFT.format(tv);
		}
		S('text', { x: g.pl - 6, y: 9, 'text-anchor': 'end' }, svg).textContent = 'Mbit/s';
		S('line', { 'class': 'hq-axis', x1: g.pl, x2: g.w - g.pr, y1: H - pb, y2: H - pb }, svg);
		for (let m = 5; m >= 0; m--) {
			const x = X(tEnd - m * 60);
			if (!g.narrow || m % 2 == 0)
				S('text', { x, y: H - 6, 'text-anchor': m == 5 ? 'start' : (m == 0 ? 'end' : 'middle') }, svg)
					.textContent = m ? '−' + m + ' min' : _('now');
		}

		const path = (idx, cond) => {
			let d = '', prev = null;
			for (const p of P) {
				if (cond && !cond(p)) { prev = null; continue; }
				const gap = prev && (p[0] - prev[0] > 3);
				d += ((!prev || gap) ? 'M' : 'L') + X(p[0]).toFixed(1) + ' ' + Y(p[idx]).toFixed(1);
				prev = p;
			}
			return d;
		};
		S('path', { 'class': 'hq-ceil1', d: path(2, p => p[2] > 0) }, svg);
		S('path', { 'class': 'hq-ceil2', d: path(4, p => p[4] > 0) }, svg);
		S('path', { 'class': 'hq-s2', d: path(3) }, svg);
		S('path', { 'class': 'hq-s1', d: path(1) }, svg);

		/* direct labels at the end of each line (identity never by colour alone) */
		if (P.length && !g.narrow) {
			const last = P[P.length - 1];
			// two 24 px "name + value" blocks: spread them apart, then keep them inside the frame
			let y1 = Y(last[1]), y2 = Y(last[3]);
			const top = 12, bottom = H - 24, up = y1 <= y2;
			let a = Math.min(y1, y2), b = Math.max(y1, y2);
			if (b - a < 26) { const mid = (a + b) / 2; a = mid - 13; b = mid + 13; }
			if (b > bottom) { a -= b - bottom; b = bottom; }
			if (a < top) { b += top - a; a = top; }
			y1 = up ? a : b;
			y2 = up ? b : a;
			const lx = g.w - g.pr + 8;
			const lab = (y, name, val) => {
				S('text', { x: lx, y: y - 2, 'class': 'hq-lbl' }, svg).textContent = name;
				S('text', { x: lx, y: y + 10 }, svg).textContent = val;
			};
			lab(y1, _('Download'), mbit(last[1]));
			lab(y2, _('Upload'), mbit(last[3]));
		}

		/* --- "clamp active" lanes --- */
		const L2 = this.svgLanes;
		L2.textContent = '';
		L2.setAttribute('width', g.w);
		const lanes = [['↓', 2, 3], ['↑', 4, 19]];
		for (const [arrow, idx, y] of lanes) {
			S('rect', { 'class': 'hq-lane-bg', x: g.pl, y, width: g.w - g.pl - g.pr, height: 12, rx: 2 }, L2);
			S('text', { x: g.pl - 6, y: y + 10, 'text-anchor': 'end' }, L2).textContent = arrow;
			let run = null;
			const flush = endT => {
				if (run == null) return;
				const x0 = X(run), x1 = Math.max(X(endT), x0 + 2);
				S('rect', { 'class': 'hq-zone', x: x0, y, width: x1 - x0, height: 12, rx: 2 }, L2);
				run = null;
			};
			let prevT = null;
			for (const p of P) {
				if (prevT != null && p[0] - prevT > 3) flush(prevT + 1);
				if (p[idx] > 0) { if (run == null) run = p[0] - 1; }
				else flush(p[0]);
				prevT = p[0];
			}
			if (P.length) flush(P[P.length - 1][0]);
		}

		/* --- added delay per direction --- */
		const st = this.status;
		const thrD = st && st.download ? st.download.threshold_ms : 50;
		const thrU = st && st.upload ? st.upload.threshold_ms : 50;
		const thrMax = Math.max(thrD, thrU);
		const DH = 96, dpt = 6, dpb = 6;
		let maxD = thrMax * 1.4;
		for (const p of P) maxD = Math.max(maxD, p[5], p[6]);
		const dMax = niceMax(maxD);
		const DY = v => dpt + (1 - Math.min(v, dMax) / dMax) * (DH - dpt - dpb);
		const D = this.svgDelay;
		D.textContent = '';
		D.setAttribute('width', g.w);
		const dg = S('g', { 'class': 'hq-grid' }, D);
		for (const tv of ticks(dMax, 2)) {
			S('line', { x1: g.pl, x2: g.w - g.pr, y1: DY(tv), y2: DY(tv) }, dg);
			S('text', { x: g.pl - 6, y: DY(tv) + 4, 'text-anchor': 'end' }, D).textContent = String(Math.round(tv));
		}
		const thrs = thrD == thrU ? [[thrD, _('threshold %s ms').format(thrD)]]
			: [[thrD, _('threshold ↓ %s ms').format(thrD)], [thrU, _('threshold ↑ %s ms').format(thrU)]];
		for (const [v, label] of thrs) {
			S('line', { 'class': 'hq-thr', x1: g.pl, x2: g.w - g.pr, y1: DY(v), y2: DY(v) }, D);
			if (!g.narrow)
				S('text', { x: g.w - g.pr + 8, y: DY(v) + 4 }, D).textContent = label;
		}
		const dpath = idx => {
			let d = '', prev = null;
			for (const p of P) {
				const gap = prev && (p[0] - prev[0] > 3);
				d += ((!prev || gap) ? 'M' : 'L') + X(p[0]).toFixed(1) + ' ' + DY(Math.max(0, p[idx])).toFixed(1);
				prev = p;
			}
			return d;
		};
		S('path', { 'class': 'hq-s2', d: dpath(6) }, D);
		S('path', { 'class': 'hq-s1', d: dpath(5) }, D);
		this.scales = { Y, DY };
		this.drawHover();
	},

	onPointer(ev) {
		if (!this.view || !this.points.length) return;
		const r = this.chartEl.getBoundingClientRect();
		const x = ev.clientX - r.left;
		const { g, tStart } = this.view;
		if (x < g.pl || x > g.w - g.pr) { this.hover = null; this.drawHover(); return; }
		const t = tStart + (x - g.pl) / (g.w - g.pl - g.pr) * WINDOW_S;
		this.hover = this.nearest(t);
		this.drawHover();
	},

	onKey(ev) {
		if (!this.points.length) return;
		let i = this.hover == null ? this.points.length - 1 : this.hover;
		if (ev.key == 'ArrowLeft') i = Math.max(0, i - (ev.shiftKey ? 10 : 1));
		else if (ev.key == 'ArrowRight') i = Math.min(this.points.length - 1, i + (ev.shiftKey ? 10 : 1));
		else if (ev.key == 'Home') i = 0;
		else if (ev.key == 'End') i = this.points.length - 1;
		else if (ev.key == 'Escape') { this.hover = null; this.drawHover(); return; }
		else return;
		ev.preventDefault();
		this.hover = i;
		this.drawHover();
	},

	nearest(t) {
		const P = this.points;
		let best = 0, bd = Infinity;
		for (let i = 0; i < P.length; i++) {
			const d = Math.abs(P[i][0] - t);
			if (d < bd) { bd = d; best = i; }
		}
		return best;
	},

	drawHover() {
		for (const svg of [this.svgMain, this.svgLanes, this.svgDelay])
			svg && svg.querySelectorAll('.hq-hov').forEach(n => n.remove());
		if (this.hover == null || !this.view || !this.points[this.hover]) {
			this.tipEl.hidden = true;
			return;
		}
		const p = this.points[this.hover], { X, g } = this.view, { Y, DY } = this.scales;
		const x = X(p[0]);
		S('line', { 'class': 'hq-cross hq-hov', x1: x, x2: x, y1: 20, y2: 188 }, this.svgMain);
		S('circle', { 'class': 'hq-dot2 hq-hov', cx: x, cy: Y(p[3]), r: 4 }, this.svgMain);
		S('circle', { 'class': 'hq-dot1 hq-hov', cx: x, cy: Y(p[1]), r: 4 }, this.svgMain);
		S('line', { 'class': 'hq-cross hq-hov', x1: x, x2: x, y1: 0, y2: 34 }, this.svgLanes);
		S('line', { 'class': 'hq-cross hq-hov', x1: x, x2: x, y1: 0, y2: 96 }, this.svgDelay);
		S('circle', { 'class': 'hq-dot2 hq-hov', cx: x, cy: DY(Math.max(0, p[6])), r: 3.5 }, this.svgDelay);
		S('circle', { 'class': 'hq-dot1 hq-hov', cx: x, cy: DY(Math.max(0, p[5])), r: 3.5 }, this.svgDelay);

		const row = (cls, label, value) => E('div', { 'class': 'hq-tip-r' }, [
			E('span', {}, [cls ? E('i', { 'style': 'background:var(' + cls + ')' }) : '', label]), E('b', {}, value)
		]);
		dom.content(this.tipEl, [
			E('div', { 'class': 'hq-tip-t' }, hms(p[0])),
			row('--hq-s1', _('Download'), mbit(p[1])),
			p[2] > 0 ? row('', _('clamp ceiling ↓'), mbit(p[2])) : '',
			row('--hq-s2', _('Upload'), mbit(p[3])),
			p[4] > 0 ? row('', _('clamp ceiling ↑'), mbit(p[4])) : '',
			row('', _('Delay ↓ / ↑'), '+' + p[5] + ' / +' + p[6] + ' ms')
		]);
		this.tipEl.hidden = false;
		const tw = this.tipEl.offsetWidth;
		let left = x + 14;
		if (left + tw > g.w) left = x - tw - 14;
		this.tipEl.style.left = Math.max(0, left) + 'px';
		this.tipEl.style.top = '12px';
	},

	renderValues() {
		if (!this.valuesEl.open) return;
		const rows = this.points.slice(-60).reverse().map(p => E('tr', {}, [
			E('td', {}, hms(p[0])),
			E('td', { 'class': 'num' }, mbit(p[1])),
			E('td', { 'class': 'num' }, p[2] > 0 ? mbit(p[2]) : '—'),
			E('td', { 'class': 'num' }, mbit(p[3])),
			E('td', { 'class': 'num' }, p[4] > 0 ? mbit(p[4]) : '—'),
			E('td', { 'class': 'num' }, '+' + p[5] + ' ms'),
			E('td', { 'class': 'num' }, '+' + p[6] + ' ms')
		]));
		dom.content(this.valuesBody, rows);
	},

	/* ================= devices ================= */
	/* Display order kept from one refresh to the next: a row only moves above the one
	 * before it when it is clearly busier over ~30 s, so close rates do not swap places
	 * at every refresh. Active devices always come first. */
	orderDevices(all) {
		const by = {};
		for (const d of all) by[d.ip] = d;
		const order = (this.devOrder || []).filter(ip => by[ip]);
		const placed = {};
		for (const ip of order) placed[ip] = true;
		for (const d of all)
			if (!placed[d.ip]) order.push(d.ip);
		const ahead = (a, b) => a.active != b.active ? a.active : a.avg > b.avg * 1.25 + 16;
		for (let i = 1; i < order.length; i++)
			for (let j = i; j > 0 && ahead(by[order[j]], by[order[j - 1]]); j--)
				[order[j - 1], order[j]] = [order[j], order[j - 1]];
		this.devOrder = order;
		return order.map(ip => by[ip]);
	},

	updateDevices(res) {
		if (!res || !res.devices)
			return;
		this.lastDevices = res;
		/* "active" and "avg" come from homeqosd (>64 kbit/s in the last 30 s, 30-s average);
		 * the fallback only serves an older daemon */
		const all = this.orderDevices(res.devices.map(d => Object.assign({}, d, {
			active: d.active != null ? d.active : d.dl + d.ul > 64,
			avg: d.avg != null ? d.avg : d.dl + d.ul
		})));
		const active = all.filter(d => d.active);
		const list = this.showAll ? all : active.slice(0, 15);
		/* bar scale follows the busiest row but shrinks slowly, so bars do not all jump */
		const peak = Math.max(1, ...list.map(d => Math.max(d.dl, d.ul)));
		const maxRate = this.devScale = Math.max(peak, (this.devScale || 0) * 0.85);

		this.devEmpty.hidden = list.length > 0;
		this.devCount.textContent = N_(active.length, '%d active device', '%d active devices').format(active.length) + ' · ' +
			N_(all.length, '%d device seen (15 min)', '%d devices seen (15 min)').format(all.length);
		this.devToggle.textContent = this.showAll ? _('Active only') : _('All devices seen');

		const focusInside = this.devBody.contains(document.activeElement);
		const seen = {};
		for (const d of list) {
			seen[d.ip] = true;
			let r = this.devRows[d.ip];
			if (!r)
				r = this.devRows[d.ip] = this.makeDevRow(d);
			this.fillDevRow(r, d, maxRate);
			if (!focusInside)
				this.devBody.appendChild(r.tr);
		}
		if (!focusInside)
			for (const ip in this.devRows)
				if (!seen[ip]) {
					this.devRows[ip].tr.remove();
					delete this.devRows[ip];
				}
	},

	makeDevRow(d) {
		const r = { ip: d.ip };
		r.name = E('span', { 'class': 'hq-dev-name' });
		r.tags = E('span', {});
		r.sub = E('span', { 'class': 'hq-dev-sub' });
		r.sel = E('select', {
			'class': 'cbi-input-select hq-tier',
			'aria-label': _('Tier of %s').format(d.ip),
			'change': ev => this.changeTier(r, ev.target.value)
		}, TIERS.map(([v, l]) => E('option', { 'value': v }, l)));
		r.saved = E('span', { 'class': 'hq-saved' });
		const rate = cls => {
			const bar = E('span', {});
			const txt = E('span', {});
			return { bar, txt, el: E('div', { 'class': 'hq-rate' }, [txt, E('div', { 'class': 'hq-rate-bar ' + cls, 'aria-hidden': 'true' }, bar)]) };
		};
		r.dl = rate('hq-rate-down');
		r.ul = rate('hq-rate-up');
		r.rule = E('td', { 'class': 'hq-col-rule hq-muted' });
		r.tr = E('tr', {}, [
			E('td', {}, [r.name, r.tags, r.sub]),
			E('td', {}, [r.sel, r.saved]),
			E('td', { 'class': 'num' }, r.dl.el),
			E('td', { 'class': 'num' }, r.ul.el),
			r.rule
		]);
		return r;
	},

	fillDevRow(r, d, maxRate) {
		r.name.textContent = d.name || d.ip;
		dom.content(r.tags, [
			d.realtime ? E('span', { 'class': 'hq-tag', 'title': _('Always treated as real-time') }, _('real-time')) : '',
			d.server ? E('span', { 'class': 'hq-tag', 'title': _('Its large transfers go to “bulk”') }, _('server')) : ''
		]);
		dom.content(r.sub, [d.ip, d.mac ? E('span', { 'class': 'hq-dev-mac' }, [' · ' + d.mac]) : '']);
		if (!r.busy && document.activeElement !== r.sel)
			r.sel.value = d.tier;
		r.dl.txt.textContent = mbit(d.dl);
		r.ul.txt.textContent = mbit(d.ul);
		r.dl.bar.style.transform = 'scaleX(' + Math.min(1, d.dl / maxRate).toFixed(3) + ')';
		r.ul.bar.style.transform = 'scaleX(' + Math.min(1, d.ul / maxRate).toFixed(3) + ')';
		const rule = RULES[d.rule] || [d.rule, ''];
		r.rule.textContent = rule[0] + (d.range ? ' ' + d.range : '');
		r.rule.title = rule[1];
	},

	changeTier(r, tier) {
		r.busy = true;
		r.sel.disabled = true;
		r.saved.textContent = _('saving…');
		return callSetDevice(r.ip, tier).then(res => {
			if (!res || res.error)
				throw new Error(res ? res.error : _('no response'));
			r.saved.textContent = _('saved');
			this.devLive.textContent = _('Tier of %s saved: %s').format(r.ip, TIERS.find(t => t[0] == tier)[1]);
			window.setTimeout(() => { r.saved.textContent = ''; }, 2500);
		}).catch(err => {
			r.saved.textContent = '';
			ui.addNotification(null, E('p', _('Unable to save the tier of %s: %s').format(r.ip, err.message)), 'danger');
		}).finally(() => {
			r.busy = false;
			r.sel.disabled = false;
			return callDevices().then(d => this.updateDevices(d)).catch(() => null);
		});
	},

	/* ================= events ================= */
	eventText(e) {
		const d = DIRS[e.dir] ? DIRS[e.dir].label : e.dir;
		const mb = k => NF1.format((k || 0) / 1000) + ' Mbit/s';
		if (e.type == 'clamp')
			return _('%s: saturation (+%d ms) at %s, clamped to %s').format(d, e.delay_ms, mb(e.thr), mb(e.ceiling));
		if (e.type == 'release')
			return _('%s: clamp lifted (%s) after %d s').format(d, WHY[e.why] || e.why, Math.floor((e.duration_ms || 0) / 1000));
		if (e.type == 'probe')
			return _('%s: burst probe %s (peak %s), clamp %s').format(d, PROBE_RESULT[e.result] || e.result, mb(e.peak), mb(e.ceiling));
		return e.text || String(e.type);
	},

	updateEvents(res) {
		if (!res || !res.events)
			return;
		const ev = res.events.slice(-12).reverse();
		const t = res.today && res.today.clamps ? res.today.clamps : { download: 0, upload: 0 };
		this.evToday.className = 'hq-meta';
		this.evToday.textContent = _('today: ↓ %d · ↑ %d').format(t.download, t.upload);
		if (!ev.length) {
			dom.content(this.evList, E('li', { 'class': 'hq-empty', 'style': 'display:block' }, _('No saturation since the service started')));
			return;
		}
		dom.content(this.evList, ev.map(e => E('li', { 'class': 'hq-ev-' + e.type }, [
			E('time', { 'datetime': new Date(e.t * 1000).toISOString() }, hms(e.t)),
			E('span', { 'class': 'hq-lamp', 'aria-hidden': 'true' }),
			E('span', {}, this.eventText(e))
		])));
	}
});
