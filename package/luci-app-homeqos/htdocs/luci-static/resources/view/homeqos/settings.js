'use strict';
'require view';
'require form';
'require uci';
'require tools.widgets as widgets';

/* homeqos — reglages (/etc/config/homeqos). « Enregistrer et appliquer » recharge le
 * service a chaud (declencheur procd) : aucune coupure. */

const IP = '(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])';
const IP_RE = new RegExp('^' + IP + '\\.' + IP + '\\.' + IP + '\\.' + IP + '$');

function ipToNum(s) {
	return s.split('.').reduce((a, b) => a * 256 + (+b), 0);
}

function validIpSpec(section_id, value) {
	if (value == null || value === '')
		return 'Adresse requise';
	const p = String(value).split('-');
	if (p.length == 1 && IP_RE.test(p[0]))
		return true;
	if (p.length == 2 && IP_RE.test(p[0]) && IP_RE.test(p[1]))
		return ipToNum(p[0]) <= ipToNum(p[1]) ? true : 'La plage doit aller de la plus petite à la plus grande adresse';
	return 'Adresse IPv4 (192.168.1.20) ou plage (192.168.1.100-192.168.1.149)';
}

function validPortSpec(section_id, value) {
	if (value == null || value === '')
		return true;
	const m = String(value).match(/^(\d{1,5})(-(\d{1,5}))?$/);
	if (!m || +m[1] > 65535 || (m[3] && (+m[3] > 65535 || +m[3] < +m[1])))
		return 'Port (3074) ou plage (27000-27100)';
	return true;
}

const TIERS = [['prio', 'Prioritaire'], ['normal', 'Normal'], ['low', 'Secondaire']];

function directionSection(m, name, title, desc) {
	const s = m.section(form.NamedSection, name, 'direction', title, desc);
	s.addremove = false;
	let o;

	o = s.option(form.Value, 'open_kbit', 'Plafond ouvert (kbit/s)',
		'Plafond quand rien ne sature : à régler au-dessus de la capacité réelle de la ligne, pour ne jamais brider pour rien.');
	o.datatype = 'range(1000,1000000)';
	o.placeholder = name == 'download' ? '60000' : '30000';

	o = s.option(form.Value, 'min_kbit', 'Plancher de la bride (kbit/s)',
		'La bride ne descend jamais en dessous.');
	o.datatype = 'range(100,1000000)';
	o.placeholder = name == 'download' ? '8000' : '2000';

	o = s.option(form.Value, 'sat_delay_ms', 'Seuil de saturation, jour (ms)',
		'Retard ajouté, dans ce sens, au-delà duquel la ligne est considérée comme saturée.');
	o.datatype = 'range(5,1000)';
	o.placeholder = '50';

	o = s.option(form.Value, 'sat_delay_night_ms', 'Seuil de saturation, nuit (ms)',
		'Pendant la plage de nuit : seuil plus tolérant, les sauvegardes passent plus vite.');
	o.datatype = 'range(5,2000)';
	o.placeholder = '120';

	o = s.option(form.Value, 'sat_min_kbit', 'Débit minimal pour brider (kbit/s)',
		'Un retard n\'est attribué à ce sens que s\'il transporte au moins ce débit (les pics de latence de l\'opérateur sont ignorés).');
	o.datatype = 'range(0,1000000)';
	o.placeholder = name == 'download' ? '4000' : '1000';

	o = s.option(form.Value, 'release_s', 'Levée de la bride (s)',
		'La bride est levée quand la demande reste sous 60 % du plafond pendant ce temps.');
	o.datatype = 'range(1,600)';
	o.placeholder = '10';

	o = s.option(form.Value, 'burst_ms', 'Rafale autorisée (ms de débit)',
		'Pendant une bride, laisse passer des rafales : une box 4G/5G doit voir des données en attente pour ouvrir la 5G.');
	o.datatype = 'range(1,200)';
	o.placeholder = name == 'download' ? '5' : '25';

	o = s.option(form.Flag, 'burst_probe', 'Sonde de rafale',
		'Pendant une bride, rouvre brièvement le plafond pour mesurer la vraie capacité (bascule 4G → 5G).');
	o.default = '1';
	o.rmempty = false;

	o = s.option(form.Value, 'burst_probe_s', 'Intervalle entre deux sondes (s)');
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
		const m = new form.Map('homeqos', 'homeqos — réglages',
			'Anti-saturation du lien Internet. Ouvert par défaut ; la bride ne s\'applique qu\'en cas de vraie saturation, sens par sens. ' +
			'Les modifications s\'appliquent à chaud, sans coupure.');
		let s, o;

		/* --- general --- */
		s = m.section(form.NamedSection, 'main', 'homeqos', 'Général');
		s.addremove = false;
		o = s.option(form.Flag, 'enabled', 'Activer homeqos');
		o.default = '1';
		o.rmempty = false;
		o = s.option(widgets.DeviceSelect, 'wan_if', 'Interface Internet (WAN)',
			'Interface vers la box : file d\'envoi.');
		o.noaliases = true;
		o.nocreate = true;
		o = s.option(widgets.DeviceSelect, 'lan_if', 'Interface réseau local',
			'Interface vers les appareils : file de réception. Le trafic local ↔ local n\'est jamais limité.');
		o.noaliases = true;
		o.nocreate = true;
		o = s.option(form.Value, 'night', 'Plage de nuit',
			'Format HH:MM-HH:MM. Vide : pas de mode nuit.');
		o.placeholder = '01:00-07:00';
		o.validate = function(section_id, value) {
			if (!value) return true;
			return /^([01]\d|2[0-3]):[0-5]\d-([01]\d|2[0-3]):[0-5]\d$/.test(value) ? true : 'Format attendu : 01:00-07:00';
		};

		/* --- sens --- */
		directionSection(m, 'download', 'Réception (Internet → réseau local)');
		directionSection(m, 'upload', 'Envoi (réseau local → Internet)');

		/* --- appareils --- */
		s = m.section(form.GridSection, 'device', 'Appareils',
			'Niveau de chaque appareil ou plage d\'adresses lorsque la ligne sature. Une adresse précise l\'emporte sur une plage. ' +
			'Le niveau se change aussi directement depuis le tableau de bord.');
		s.addremove = true;
		s.anonymous = true;
		s.sortable = true;
		s.nodescriptions = true;
		s.addbtntitle = 'Ajouter un appareil';
		o = s.option(form.Value, 'name', 'Nom');
		o.rmempty = false;
		o = s.option(form.Value, 'ip', 'Adresse ou plage');
		o.rmempty = false;
		o.validate = validIpSpec;
		o = s.option(form.ListValue, 'tier', 'Niveau');
		TIERS.forEach(([v, l]) => o.value(v, l));
		o.default = 'normal';
		o = s.option(form.Flag, 'realtime', 'Temps réel',
			'Tout son trafic passe en temps réel (téléphone IP, serveur DNS).');
		o = s.option(form.Flag, 'server', 'Serveur',
			'Ses gros transferts (sauvegardes, vidéosurveillance) passent en « masse ».');

		/* --- classes --- */
		s = m.section(form.NamedSection, 'classes', 'classes', 'Classement du trafic');
		s.addremove = false;
		s.tab('tiers', 'Niveaux');
		s.tab('ports', 'Ports');
		s.tab('advanced', 'Avancé');

		o = s.taboption('tiers', form.ListValue, 'default_tier', 'Appareil connu non réglé',
			'Appareil avec un bail DHCP statique ou dans la liste des adresses connues.');
		TIERS.forEach(([v, l]) => o.value(v, l));
		o.default = 'normal';
		o = s.taboption('tiers', form.ListValue, 'unknown_tier', 'Appareil inconnu',
			'Invités et nouveaux appareils.');
		TIERS.forEach(([v, l]) => o.value(v, l));
		o.default = 'low';
		o = s.taboption('tiers', form.DynamicList, 'known', 'Adresses connues',
			'En plus des baux statiques et des appareils réglés.');
		o.validate = function(section_id, value) { return value ? validIpSpec(section_id, value) : true; };

		o = s.taboption('ports', form.DynamicList, 'rt_udp_port', 'Ports UDP temps réel',
			'Jeux, appels vidéo, VoIP : toujours en tête de file.');
		o.validate = validPortSpec;
		o = s.taboption('ports', form.DynamicList, 'bulk_port', 'Ports « masse »',
			'Téléchargements pair-à-pair : passent après tout le reste.');
		o.validate = validPortSpec;

		o = s.taboption('advanced', form.Value, 'svc_spec', 'Parts des services (%)',
			'Temps réel, interactif, streaming, masse : « garanti:plafond ». Le temps réel est plafonné pour ne pas tout prendre.');
		o.placeholder = '15:50 40:100 30:100 15:100';
		o.validate = function(section_id, value) {
			if (!value) return true;
			return /^\d{1,3}(:\d{1,3})?( \d{1,3}(:\d{1,3})?){3}$/.test(value.trim()) ? true : 'Quatre valeurs « garanti:plafond » séparées par des espaces';
		};
		o = s.taboption('advanced', form.Value, 'tier_rate', 'Parts des niveaux (%)',
			'Prioritaire, normal, secondaire, à l\'intérieur de chaque service.');
		o.placeholder = '50 35 15';
		o.validate = function(section_id, value) {
			if (!value) return true;
			return /^\d{1,3} \d{1,3} \d{1,3}$/.test(value.trim()) ? true : 'Trois nombres séparés par des espaces';
		};
		const bytes = [
			['server_bytes', 'Serveur : flux « masse » au-delà de (octets)', '2000000'],
			['ul_stream_bytes', 'Envoi : streaming au-delà de (octets)', '5000000'],
			['ul_bulk_bytes', 'Envoi : masse au-delà de (octets)', '15000000'],
			['dl_stream_bytes', 'Réception : streaming au-delà de (octets)', '20000000'],
			['dl_bulk_bytes', 'Réception : masse au-delà de (octets)', '2000000000'],
			['http_bulk_bytes', 'HTTP en clair (mises à jour) : masse au-delà de (octets)', '5000000']
		];
		for (const [k, label, ph] of bytes) {
			o = s.taboption('advanced', form.Value, k, label);
			o.datatype = 'uinteger';
			o.placeholder = ph;
		}

		/* --- sondes --- */
		s = m.section(form.NamedSection, 'probe', 'probe', 'Mesure de la latence',
			'Réflecteurs ICMP à horodatage : mesurent le retard de chaque sens séparément. ' +
			'Avec moins de deux réflecteurs qui répondent, repli sur l\'aller-retour.');
		s.addremove = false;
		o = s.option(form.DynamicList, 'reflector', 'Réflecteurs à horodatage');
		o.datatype = 'ip4addr("nomask")';
		o = s.option(form.DynamicList, 'reflector_rtt', 'Réflecteurs de repli (aller-retour)');
		o.datatype = 'ip4addr("nomask")';
		o = s.option(form.Value, 'interval_active_ms', 'Intervalle en activité (ms)',
			'Quand du trafic passe : mesures rapides.');
		o.datatype = 'range(200,5000)';
		o.placeholder = '500';
		o = s.option(form.Value, 'interval_idle_ms', 'Intervalle au repos (ms)',
			'Ligne calme : mesures espacées (forfait mobile ménagé).');
		o.datatype = 'range(500,30000)';
		o.placeholder = '2000';
		o = s.option(form.Value, 'active_kbit', 'Seuil d\'activité (kbit/s)');
		o.datatype = 'range(0,100000)';
		o.placeholder = '1500';

		return m.render();
	}
});
