# Genere index.html : dashboard.js reel + CSS reels (theme bootstrap du routeur) + donnees ubus
# capturees, avec des cales qui imitent LuCI (E, dom, rpc, poll, ui, L, _, N_, format).
# Langue : ?lang=fr (defaut, traductions de po/fr/homeqos.po) ou ?lang=en (chaines source) ;
#   python make.py <package luci> [fr|en] [sortie.html]  (la page file:// perd parfois ?lang=)
import importlib.util, json, pathlib, re, sys

H = pathlib.Path(__file__).parent
PKG = pathlib.Path(sys.argv[1])
dash = (PKG / 'htdocs/luci-static/resources/view/homeqos/dashboard.js').read_text(encoding='utf-8')
css = (PKG / 'htdocs/luci-static/resources/homeqos/homeqos.css').read_text(encoding='utf-8')
cascade = (H / 'cascade.css').read_text(encoding='utf-8')
data = {m: json.loads((H / f'{m}.json').read_text(encoding='utf-8')) for m in ['status', 'history', 'devices', 'events']}

# traductions francaises : cle = msgid tel que _() le cherche (sans le hachage de LuCI)
spec = importlib.util.spec_from_file_location('i18n', H.parent.parent / 'build/i18n.py')
i18n = importlib.util.module_from_spec(spec)
spec.loader.exec_module(i18n)
def po_unescape(x):
    return re.sub(r'\\(.)', lambda m: {'n': '\n', 't': '\t'}.get(m.group(1), m.group(1)), x)
tr = {}
_, entries = i18n.parse_po(str(PKG / 'po/fr/homeqos.po'))
for e in entries:
    key = po_unescape(e.id)
    if e.plural is None:
        if e.strs.get(0):
            tr[key] = po_unescape(e.strs[0])
    else:
        for i, v in e.strs.items():
            if v:
                tr[key + '\x02' + str(i)] = po_unescape(v)

page = r"""<!DOCTYPE html>
<html lang="__LANG__"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>homeqos — banc d'essai du tableau de bord</title>
<style>__CASCADE__</style>
<style>__CSS__</style>
<style>
 .bench { font: 13px system-ui; padding: 6px 12px; background: #333; color: #fff; display: flex; gap: 12px; align-items: center; }
 .bench label { display: inline-flex; gap: 4px; align-items: center; }
</style>
</head>
<body>
<div class="bench">Banc d'essai (hors LuCI) :
 <label><input type="checkbox" id="dark"> sombre</label>
 <label><input type="checkbox" id="scen" checked> scénario de saturation</label>
 <label><input type="checkbox" id="off"> service arrêté</label>
 <label><input type="checkbox" id="en"> anglais (chaînes source)</label>
</div>
<div id="maincontent" class="container"><div id="view"></div></div>
<script>
const DATA = __DATA__;
const DASH = __DASH__;
const params = new URLSearchParams(location.search);
const LANG = (params.get('lang') || document.documentElement.lang) == 'en' ? 'en' : 'fr';
document.documentElement.lang = LANG;
document.body.className = 'lang_' + LANG;
document.getElementById('en').checked = LANG == 'en';
const TR = LANG == 'fr' ? __TR__ : {};
function trimws(s) { return String(s).trim().replace(/[ \t\n]+/g, ' '); }
window._ = (s, c) => TR[(c != null ? trimws(c) + '\u0001' : '') + trimws(s)] || s;
window.N_ = (n, s, p, c) => {
  const i = LANG == 'fr' ? (n > 1 ? 1 : 0) : (n != 1 ? 1 : 0);
  return TR[(c != null ? trimws(c) + '\u0001' : '') + trimws(s) + '\u0002' + i] || (i ? p : s);
};
/* sous-ensemble de String.prototype.format de LuCI : %s %d %% */
String.prototype.format = function(...args) {
  let k = 0;
  return this.replace(/%(%|s|d)/g, (m, t) => t == '%' ? '%' : (t == 'd' ? String(Math.trunc(+args[k++] || 0)) : String(args[k++])));
};
if (params.get('dark') == '1') { document.documentElement.setAttribute('data-darkmode', 'true'); document.getElementById('dark').checked = true; }
const SCEN = params.get('scen') != '0';
const OFF = params.get('off') == '1';
document.getElementById('scen').checked = SCEN;
document.getElementById('off').checked = OFF;
for (const id of ['dark', 'scen', 'off', 'en'])
  document.getElementById(id).addEventListener('change', () => {
    const q = new URLSearchParams();
    q.set('lang', document.getElementById('en').checked ? 'en' : 'fr');
    q.set('dark', document.getElementById('dark').checked ? 1 : 0);
    q.set('scen', document.getElementById('scen').checked ? 1 : 0);
    q.set('off', document.getElementById('off').checked ? 1 : 0);
    location.search = q.toString();
  });

/* ---- cales LuCI (memes regles que luci.js : une chaine seule -> innerHTML) ---- */
function isNode(x) { return x instanceof Node; }
const dom = {
  append(node, c) {
    if (Array.isArray(c)) { for (const x of c) { if (isNode(x)) node.appendChild(x); else if (x != null) node.appendChild(document.createTextNode('' + x)); } return node.lastChild; }
    if (typeof c == 'function') return dom.append(node, c(node));
    if (isNode(c)) return node.appendChild(c);
    if (c != null) { node.innerHTML = '' + c; return node.lastChild; }
    return null;
  },
  content(node, c) { while (node.firstChild) node.removeChild(node.firstChild); return dom.append(node, c); },
  attr(node, k, v) {
    if (v == null) return;
    if (typeof v == 'function') node.addEventListener(k, v);
    else if (typeof v == 'object') node.setAttribute(k, JSON.stringify(v));
    else node.setAttribute(k, v);
  }
};
function E(tag, attr, data) {
  if (attr != null && (typeof attr != 'object' || Array.isArray(attr) || isNode(attr))) { data = attr; attr = null; }
  const el = document.createElement(tag);
  for (const k in (attr || {})) dom.attr(el, k, attr[k]);
  dom.append(el, data);
  return el;
}
const L = {
  resource: p => 'data:text/css,',
  resolveDefault: (p, d) => Promise.resolve(p).catch(() => d),
  bind: (f, c) => f.bind(c)
};
const view = { extend: o => o };
const poll = { add: (fn, s) => setInterval(fn, s * 1000) };
const ui = {
  createHandlerFn: (ctx, fn) => (typeof fn == 'string' ? ctx[fn] : fn).bind(ctx),
  addNotification: (t, el, cls) => console.log('notification', cls, el.textContent)
};

/* ---- donnees : capture reelle + scenario synthetique ---- */
const now = Math.floor(Date.now() / 1000);
function rnd(a, b) { return a + Math.random() * (b - a); }
function synth(t, i) {
  // i = secondes avant maintenant
  let dl = rnd(120, 700), ul = rnd(30, 260), cdl = 0, cul = 0, odl = Math.round(rnd(0, 9)), oul = Math.round(rnd(2, 16));
  if (i % 5 == 0) dl += rnd(2500, 6500);
  if (i <= 230 && i >= 120) dl = rnd(25500, 28500);
  if (i <= 205 && i >= 178) { cdl = 24300 + (205 - i) * 120; dl = Math.min(dl, cdl * rnd(0.93, 0.99)); }
  if (i <= 207 && i >= 204) odl = Math.round(rnd(70, 130));
  if (i <= 95 && i >= 40) ul = rnd(6000, 9000);
  if (i <= 88 && i >= 60) { cul = i > 75 ? 6300 : 8800; ul = Math.min(ul, cul * rnd(0.9, 0.99)); }
  if (i <= 90 && i >= 88) oul = Math.round(rnd(60, 95));
  return [t, Math.round(dl), Math.round(cdl), Math.round(ul), Math.round(cul), odl, oul];
}
let hist = SCEN ? Array.from({ length: 300 }, (_, k) => synth(now - 299 + k, 299 - k)) : DATA.history.points.slice();
let last = hist.length ? hist[hist.length - 1][0] : now;
function liveStatus() {
  const s = JSON.parse(JSON.stringify(DATA.status));
  s.time = Math.floor(Date.now() / 1000);
  if (SCEN) {
    s.download.state = 'clamp'; s.download.ceiling = 18400; s.download.thr = Math.round(rnd(16800, 18300));
    s.download.load = Math.round(s.download.thr * 100 / 18400); s.download.since = s.time - 47; s.download.owd = Math.round(rnd(18, 34));
    s.download.clamps_today = 4; s.upload.clamps_today = 1; s.upload.thr = Math.round(rnd(300, 900)); s.upload.owd = Math.round(rnd(3, 12));
    s.services = { download: { temps_reel: 84, interactif: 2210, streaming: 15900, masse: 410 }, upload: { temps_reel: 61, interactif: 520, streaming: 0, masse: 140 } };
    if (ACT.t != null) s.devices_active = Object.values(ACT.devs).filter(x => x.last != null && Date.now() - x.last <= 30000).length;
  }
  return s;
}
/* appareils : debits qui sautent a chaque lecture comme sur le routeur (deux machines
   chargees aux debits proches, du bavardage de fond de 0 a 70 kbit/s) ; "active" et "avg"
   calcules comme homeqosd (core.activity_update : > 64 kbit/s sur 30 s, moyenne ~30 s) */
const ACT = { t: null, devs: {} };
function liveDevices() {
  const res = JSON.parse(JSON.stringify(DATA.devices));
  if (!SCEN) return res;
  const t = Date.now(), dt = ACT.t != null ? t - ACT.t : 0;
  res.devices.forEach((d, k) => {
    if (k == 0) { d.dl = Math.round(rnd(90, 5300)); d.ul = Math.round(rnd(20, 300)); }
    else if (k == 1) { d.dl = Math.round(rnd(1500, 3800)); d.ul = Math.round(rnd(50, 200)); }
    else if (k < 9) { const on = Math.random() < 0.5; d.dl = on ? Math.round(rnd(1, 70)) : 0; d.ul = on ? Math.round(rnd(0, 9)) : 0; }
    else { d.dl = 0; d.ul = 0; }
    const v = d.dl + d.ul, p = ACT.devs[d.ip];
    const avg = p && dt ? p.avg + (v - p.avg) * dt / (30000 + dt) : v;
    const seen = v > 64 ? t : (p ? p.last : null);
    ACT.devs[d.ip] = { avg, last: seen };
    d.avg = Math.round(avg); d.active = seen != null && t - seen <= 30000;
  });
  ACT.t = t;
  const n = ip => ip.split('.').reduce((a, x) => a * 256 + +x, 0);
  res.devices.sort((a, b) => (b.active - a.active) || (b.avg - a.avg) || (n(a.ip) - n(b.ip)));
  return res;
}
const MOCK = {
  status: () => OFF ? Promise.reject(new Error('Object not found')) : Promise.resolve(liveStatus()),
  history: since => {
    if (OFF) return Promise.reject(new Error('Object not found'));
    const t = Math.floor(Date.now() / 1000);
    while (last < t) { last++; hist.push(synth(last, 0)); }
    return Promise.resolve({ fields: DATA.history.fields, step_s: 1, window_s: 300, points: hist.filter(p => p[0] > (since || 0)) });
  },
  devices: () => OFF ? Promise.reject(new Error('x')) : Promise.resolve(liveDevices()),
  events: () => {
    if (OFF) return Promise.reject(new Error('x'));
    if (!SCEN) return Promise.resolve(DATA.events);
    const t = Math.floor(Date.now() / 1000);
    return Promise.resolve({ today: { date: '2026-12-07', clamps: { download: 4, upload: 1 } }, events: [
      { t: t - 205, type: 'clamp', dir: 'download', thr: 27000, ceiling: 24300, delay_ms: 112, text: 'réception : saturation (+112 ms) à 27,0 Mbit/s, bride à 24,3 Mbit/s' },
      { t: t - 177, type: 'release', dir: 'download', why: 'demande retombée', duration_ms: 28000, ceiling: 27600, text: 'réception : bride levée (demande retombée) après 28 s' },
      { t: t - 88, type: 'clamp', dir: 'upload', thr: 7000, ceiling: 6300, delay_ms: 81, text: 'envoi : saturation (+81 ms) à 7,0 Mbit/s, bride à 6,3 Mbit/s' },
      { t: t - 75, type: 'probe', dir: 'upload', result: 'plus haut', peak: 9800, ceiling: 8800, text: 'envoi : sonde de rafale plus haut (pic 9,8 Mbit/s), bride 8,8 Mbit/s' },
      { t: t - 60, type: 'release', dir: 'upload', why: 'demande retombée', duration_ms: 28000, ceiling: 8800, text: 'envoi : bride levée (demande retombée) après 28 s' },
      { t: t - 47, type: 'clamp', dir: 'download', thr: 20400, ceiling: 18400, delay_ms: 74, text: 'réception : saturation (+74 ms) à 20,4 Mbit/s, bride à 18,4 Mbit/s' }
    ] });
  },
  set_device: (ip, tier) => new Promise(r => setTimeout(() => {
    const d = DATA.devices.devices.find(x => x.ip == ip); if (d) { d.tier = tier; d.rule = 'appareil'; }
    r({ ok: true });
  }, 400)),
  setInitAction: () => Promise.resolve(true)
};
const rpc = { declare: o => (...a) => MOCK[o.method](...a) };

const mod = new Function('view', 'rpc', 'poll', 'ui', 'dom', 'E', 'L', DASH)(view, rpc, poll, ui, dom, E, L);
Promise.resolve(mod.load()).then(d => document.getElementById('view').appendChild(mod.render(d)));
</script>
</body></html>
"""
page = (page.replace('__CASCADE__', cascade).replace('__CSS__', css).replace('__LANG__', sys.argv[2] if len(sys.argv) > 2 else 'fr')
        .replace('__TR__', json.dumps(tr, ensure_ascii=False))
        .replace('__DATA__', json.dumps(data, ensure_ascii=False)).replace('__DASH__', json.dumps(dash, ensure_ascii=False)))
out = pathlib.Path(sys.argv[3]) if len(sys.argv) > 3 else H / 'index.html'
out.write_text(page, encoding='utf-8')
print('index.html', len(page))
