'use strict';
'require view';
'require form';
'require uci';
'require tools.widgets as widgets';

/* homeqos settings (/etc/config/homeqos). "Save & Apply" reloads the service
 * live through its procd trigger: no interruption. */

const IP = '(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])';
const IP_RE = new RegExp('^' + IP + '\\.' + IP + '\\.' + IP + '\\.' + IP + '$');

function ipToNum(s) {
	return s.split('.').reduce((a, b) => a * 256 + (+b), 0);
}

function validIpSpec(section_id, value) {
	if (value == null || value === '')
		return _('Address required');
	const p = String(value).split('-');
	if (p.length == 1 && IP_RE.test(p[0]))
		return true;
	if (p.length == 2 && IP_RE.test(p[0]) && IP_RE.test(p[1]))
		return ipToNum(p[0]) <= ipToNum(p[1]) ? true : _('The range must go from the lowest to the highest address');
	return _('IPv4 address (192.168.1.20) or range (192.168.1.100-192.168.1.149)');
}

function validPortSpec(section_id, value) {
	if (value == null || value === '')
		return true;
	const m = String(value).match(/^(\d{1,5})(-(\d{1,5}))?$/);
	if (!m || +m[1] > 65535 || (m[3] && (+m[3] > 65535 || +m[3] < +m[1])))
		return _('Port (3074) or range (27000-27100)');
	return true;
}

const TIERS = [['prio', _('Priority')], ['normal', _('Normal')], ['low', _('Secondary')]];

function directionSection(m, name, title, desc) {
	const s = m.section(form.NamedSection, name, 'direction', title, desc);
	s.addremove = false;
	let o;

	o = s.option(form.Value, 'open_kbit', _('Open ceiling (kbit/s)'),
		_('Ceiling while nothing saturates: set it above the real capacity of the line, so that it never throttles for nothing.'));
	o.datatype = 'range(1000,1000000)';
	o.placeholder = name == 'download' ? '60000' : '30000';

	o = s.option(form.Value, 'min_kbit', _('Clamp floor (kbit/s)'),
		_('The clamp never goes below this rate.'));
	o.datatype = 'range(100,1000000)';
	o.placeholder = name == 'download' ? '8000' : '2000';

	o = s.option(form.Value, 'sat_delay_ms', _('Saturation threshold, day (ms)'),
		_('Added delay in this direction above which the line is considered saturated. With learning on, the threshold never goes below this value.'));
	o.datatype = 'range(5,1000)';
	o.placeholder = '50';

	o = s.option(form.Value, 'sat_delay_night_ms', _('Saturation threshold, night (ms)'),
		_('During the night window: a more tolerant threshold, so that backups go through faster.'));
	o.datatype = 'range(5,2000)';
	o.placeholder = '120';

	o = s.option(form.Flag, 'sat_adapt', _('Learn the line noise'),
		_('Measures the normal delay variation of the line while no direction carries real demand, and keeps the threshold above it (99th percentile + margin). Useful on 4G/5G, where latency spikes come from the operator.'));
	o.default = '1';
	o.rmempty = false;

	o = s.option(form.Value, 'sat_adapt_margin_ms', _('Margin above the noise (ms)'));
	o.datatype = 'range(0,500)';
	o.placeholder = '20';
	o.depends('sat_adapt', '1');

	o = s.option(form.Value, 'sat_delay_max_ms', _('Learned threshold cap (ms)'),
		_('However noisy the line, the learned threshold stays below this value.'));
	o.datatype = 'range(10,2000)';
	o.placeholder = '250';
	o.depends('sat_adapt', '1');

	o = s.option(form.Value, 'sat_min_kbit', _('Minimum rate to clamp (kbit/s)'),
		_('A delay is only attributed to this direction if it carries at least this rate (latency spikes from the operator are ignored).'));
	o.datatype = 'range(0,1000000)';
	o.placeholder = name == 'download' ? '4000' : '1000';

	o = s.option(form.Value, 'release_s', _('Clamp release (s)'),
		_('The clamp is lifted when demand stays below 60% of the ceiling for this long.'));
	o.datatype = 'range(1,600)';
	o.placeholder = '10';

	o = s.option(form.Value, 'burst_ms', _('Allowed burst (ms of rate)'),
		_('While clamped, lets bursts through: a 4G/5G modem must see queued data before it opens 5G.'));
	o.datatype = 'range(1,200)';
	o.placeholder = name == 'download' ? '5' : '25';

	o = s.option(form.Flag, 'burst_probe', _('Burst probe'),
		_('While clamped, briefly reopens the ceiling to measure the real capacity (4G → 5G switch).'));
	o.default = '1';
	o.rmempty = false;

	o = s.option(form.Value, 'burst_probe_s', _('Interval between probes (s)'));
	o.datatype = 'range(5,600)';
	o.placeholder = '15';
	o.depends('burst_probe', '1');
	return s;
}

return view.extend({
	load() {
		return uci.load('homeqos');
	},

	render() {
		const m = new form.Map('homeqos', _('homeqos — settings'),
			_('Anti-saturation for the Internet link. Open by default; the clamp only applies on real saturation, one direction at a time. Changes apply live, without interruption.'));
		let s, o;

		/* --- general --- */
		s = m.section(form.NamedSection, 'main', 'homeqos', _('General'));
		s.addremove = false;
		o = s.option(form.Flag, 'enabled', _('Enable homeqos'));
		o.default = '1';
		o.rmempty = false;
		o = s.option(widgets.DeviceSelect, 'wan_if', _('Internet interface (WAN)'),
			_('Interface towards the modem: upload queue.'));
		o.noaliases = true;
		o.nocreate = true;
		o = s.option(widgets.DeviceSelect, 'lan_if', _('Local network interface'),
			_('Interface towards the devices: download queue. Local ↔ local traffic is never limited.'));
		o.noaliases = true;
		o.nocreate = true;
		o = s.option(form.Value, 'night', _('Night window'),
			_('Format HH:MM-HH:MM. Empty: no night mode.'));
		o.placeholder = '01:00-07:00';
		o.validate = function(section_id, value) {
			if (!value) return true;
			return /^([01]\d|2[0-3]):[0-5]\d-([01]\d|2[0-3]):[0-5]\d$/.test(value) ? true : _('Expected format: 01:00-07:00');
		};

		/* --- directions --- */
		directionSection(m, 'download', _('Download (Internet → local network)'));
		directionSection(m, 'upload', _('Upload (local network → Internet)'));

		/* --- devices --- */
		s = m.section(form.GridSection, 'device', _('Devices'),
			_('Tier of each device or address range when the line saturates. A single address takes precedence over a range. The tier can also be changed directly from the dashboard.'));
		s.addremove = true;
		s.anonymous = true;
		s.sortable = true;
		s.nodescriptions = true;
		s.addbtntitle = _('Add device');
		o = s.option(form.Value, 'name', _('Name'));
		o.rmempty = false;
		o = s.option(form.Value, 'ip', _('Address or range'));
		o.rmempty = false;
		o.validate = validIpSpec;
		o = s.option(form.ListValue, 'tier', _('Tier'));
		TIERS.forEach(([v, l]) => o.value(v, l));
		o.default = 'normal';
		o = s.option(form.Flag, 'realtime', _('Real-time'),
			_('All of its traffic is treated as real-time (IP phone, DNS server).'));
		o = s.option(form.Flag, 'server', _('Server'),
			_('Its large transfers (backups, video surveillance) go to “bulk”.'));

		/* --- classes --- */
		s = m.section(form.NamedSection, 'classes', 'classes', _('Traffic classification'));
		s.addremove = false;
		s.tab('tiers', _('Tiers'));
		s.tab('ports', _('Ports'));
		s.tab('advanced', _('Advanced'));

		o = s.taboption('tiers', form.ListValue, 'default_tier', _('Known device without a setting'),
			_('Device with a static DHCP lease or in the list of known addresses.'));
		TIERS.forEach(([v, l]) => o.value(v, l));
		o.default = 'normal';
		o = s.taboption('tiers', form.ListValue, 'unknown_tier', _('Unknown device'),
			_('Guests and new devices.'));
		TIERS.forEach(([v, l]) => o.value(v, l));
		o.default = 'low';
		o = s.taboption('tiers', form.DynamicList, 'known', _('Known addresses'),
			_('In addition to static leases and configured devices.'));
		o.validate = function(section_id, value) { return value ? validIpSpec(section_id, value) : true; };

		o = s.taboption('ports', form.DynamicList, 'rt_udp_port', _('Real-time UDP ports'),
			_('Games, video calls, VoIP: always at the head of the queue.'));
		o.validate = validPortSpec;
		o = s.taboption('ports', form.DynamicList, 'bulk_port', _('Bulk ports'),
			_('Peer-to-peer downloads: served after everything else.'));
		o.validate = validPortSpec;

		o = s.taboption('advanced', form.Value, 'svc_spec', _('Service shares (%)'),
			_('Real-time, interactive, streaming, bulk: “guaranteed:ceiling”. Real-time is capped so that it cannot take everything.'));
		o.placeholder = '15:50 40:100 30:100 15:100';
		o.validate = function(section_id, value) {
			if (!value) return true;
			return /^\d{1,3}(:\d{1,3})?( \d{1,3}(:\d{1,3})?){3}$/.test(value.trim()) ? true : _('Four “guaranteed:ceiling” values separated by spaces');
		};
		o = s.taboption('advanced', form.Value, 'tier_rate', _('Tier shares (%)'),
			_('Priority, normal, secondary, within each service.'));
		o.placeholder = '50 35 15';
		o.validate = function(section_id, value) {
			if (!value) return true;
			return /^\d{1,3} \d{1,3} \d{1,3}$/.test(value.trim()) ? true : _('Three numbers separated by spaces');
		};
		const bytes = [
			['server_bytes', _('Server: “bulk” flow above (bytes)'), '2000000'],
			['ul_stream_bytes', _('Upload: streaming above (bytes)'), '5000000'],
			['ul_bulk_bytes', _('Upload: bulk above (bytes)'), '15000000'],
			['dl_stream_bytes', _('Download: streaming above (bytes)'), '20000000'],
			['dl_bulk_bytes', _('Download: bulk above (bytes)'), '2000000000'],
			['http_bulk_bytes', _('Plain HTTP (updates): bulk above (bytes)'), '5000000']
		];
		for (const [k, label, ph] of bytes) {
			o = s.taboption('advanced', form.Value, k, label);
			o.datatype = 'uinteger';
			o.placeholder = ph;
		}

		/* --- probes --- */
		s = m.section(form.NamedSection, 'probe', 'probe', _('Latency measurement'),
			_('ICMP timestamp reflectors measure the delay of each direction separately. With fewer than two responding reflectors, falls back to the round-trip time.'));
		s.addremove = false;
		o = s.option(form.DynamicList, 'reflector', _('Timestamp reflectors'));
		o.datatype = 'ip4addr("nomask")';
		o = s.option(form.DynamicList, 'reflector_rtt', _('Fallback reflectors (round trip)'));
		o.datatype = 'ip4addr("nomask")';
		o = s.option(form.Value, 'interval_active_ms', _('Interval when active (ms)'),
			_('While traffic flows: fast measurements.'));
		o.datatype = 'range(200,5000)';
		o.placeholder = '500';
		o = s.option(form.Value, 'interval_idle_ms', _('Interval when idle (ms)'),
			_('Quiet line: sparse measurements (spares the mobile data plan).'));
		o.datatype = 'range(500,30000)';
		o.placeholder = '2000';
		o = s.option(form.Value, 'active_kbit', _('Activity threshold (kbit/s)'));
		o.datatype = 'range(0,100000)';
		o.placeholder = '1500';

		return m.render();
	}
});
