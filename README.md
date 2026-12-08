# homeqos – anti-saturation pour OpenWrt sur box 4G/5G

🇫🇷 Français · [🇬🇧 English below](#english)

Sur une connexion 4G/5G, le débit change sans arrêt : 30 Mbit/s à un moment, 5 quelques secondes plus tard.
Quand un appareil remplit la ligne (mise à jour, sauvegarde, envoi de photos), la file d'attente de la box
déborde et **tout le monde** subit la latence : appels qui hachent, visio qui gèle, jeux qui sautent.

Les solutions habituelles (SQM, cake) fixent un débit maximum. Elles brident donc le réseau **en permanence**,
même quand la ligne pourrait aller plus vite. Et sur une box EN-DC (4G + 5G en même temps), brider l'envoi
l'empêche de basculer sur la 5G : chez nous, l'envoi tombait de 16-20 à 5 Mbit/s avec SQM.

homeqos fait l'inverse : **la ligne reste ouverte, et il ne bride que quand elle sature vraiment**, le temps qu'il
faut, puis rouvre. Il est livré en paquets OpenWrt avec une interface LuCI.

> ⚠️ Ce paquet n'est pas officiel : il n'est ni fait ni validé par le projet OpenWrt. Tu l'utilises à tes risques.
> Testé sur un Linksys WRT3200ACM (OpenWrt 25.12) derrière une box 5G Huawei, avec des liens jusqu'à ~60 Mbit/s.

---

## 1. Ce que fait homeqos

- **Il mesure chaque sens à part.** Deux fois par seconde quand il y a du trafic, il envoie des requêtes
  d'horodatage ICMP à 5 serveurs publics. Il en tire le **retard à l'aller** (envoi) et le **retard au retour**
  (réception). Il sait donc quel sens sature, au lieu de deviner à partir d'un ping. Si ces serveurs ne
  répondent plus, il se replie sur le ping simple.
- **Ouvert par défaut.** Le plafond de chaque sens est placé au-dessus de la capacité de la ligne : chacun prend
  ce qui est libre.
- **Bride seulement sur une vraie saturation** : retard au-dessus du seuil pendant 1 seconde, vu par au moins
  2 serveurs, **et** du vrai trafic dans ce sens (au moins 4 Mbit/s reçus ou 1 Mbit/s envoyés en moyenne sur 2 s).
  Un pic radio isolé ou une courte rafale ne bride pas.
- **Seuil appris sur la ligne** (2.3.0) : quand aucun sens ne porte de vraie demande, homeqos mesure la variation
  normale du retard et garde le seuil au-dessus (99e centile + 20 ms, au plus 250 ms). Il ne descend jamais sous
  le seuil réglé (50 ms le jour, 120 ms la nuit par défaut). Sur une fibre, rien ne change ; en 4G/5G, où
  l'opérateur ajoute des pics de 100 ms et plus même ligne vide, les fausses brides disparaissent.
  Chaque sens apprend à part : chez nous, la réception a appris 135-145 ms (pics de l'opérateur au retour) et
  l'envoi est resté à son seuil réglé (retard très stable). Résultat : 5 brides en 21 heures, toutes de vraies
  saturations de l'envoi, contre 115 en 6 heures avec un seuil fixe de 50 ms. Il faut ~10 minutes de ligne
  calme avant le premier seuil appris ; jusque-là, homeqos utilise le seuil réglé. Les vieilles mesures pèsent
  moitié moins à chaque heure, donc le seuil suit les changements de la ligne.
- **Pendant la bride** : plafond à 90 % du débit atteint, −10 % si ça sature encore, +5 % par demi-seconde quand
  le retard redevient bon. La bride est levée après 10 s de demande faible, ou dès qu'elle remonte près du
  plafond ouvert.
- **Sonde de rafale pour les box EN-DC.** Sous bride, toutes les 15 s, le plafond s'ouvre 1 seconde. Si la ligne
  donne plus (la box est passée en 5G), la bride repart de ce nouveau débit.
- **Partage pendant la bride** (HTB + fq_codel) : par service (temps réel, interactif, streaming, transferts de
  masse) et par niveau d'appareil (prioritaire, normal, secondaire), avec un partage équitable entre appareils.
- **Tableau de bord LuCI** : état de chaque sens, retards, graphique des 5 dernières minutes, appareils actifs
  (niveau modifiable sur place), événements. Les réglages sont dans LuCI aussi.
- Mode nuit, auto-réparation (règles ou files disparues), journal système `homeqos`.

## 2. Installation

Il faut **OpenWrt 25.12 ou plus récent** (gestionnaire de paquets `apk`). Les paquets marchent sur toutes les
architectures. En SSH sur le routeur :

```sh
wget -O /etc/apk/keys/homeqos.pem https://skynet-marwen.github.io/homeqos-openwrt/homeqos.pem
echo https://skynet-marwen.github.io/homeqos-openwrt/packages.adb > /etc/apk/repositories.d/homeqos.list
apk update
apk add luci-app-homeqos
```

`apk add homeqos` installe le service seul, sans l'interface.
Une fois le dépôt ajouté, homeqos apparaît dans **LuCI → Système → Logiciels** comme les autres paquets, et ses
mises à jour arrivent avec `apk upgrade`.

Ensuite, dans **LuCI → Réseau → Anti-saturation → Réglages** :
1. **Plafond ouvert** de chaque sens : un peu **au-dessus** du meilleur débit de ta ligne (60 Mbit/s en réception
   et 30 en envoi par défaut). S'il est en dessous, homeqos bride en permanence, ce qu'il veut justement éviter.
2. Interfaces : `wan` et `br-lan` par défaut.
3. Niveau de tes appareils (prioritaire, normal, secondaire) : aussi modifiable depuis le tableau de bord.

## 3. Mises à niveau d'OpenWrt

Un paquet ajouté à la main disparaît d'habitude quand on met le firmware à niveau. homeqos se réinstalle seul.

- **Mise à niveau en gardant les réglages** (LuCI → Système → Sauvegarder / mettre à jour le firmware, ou
  `sysupgrade` sans `-n`) : la mise à niveau garde la clé, le dépôt et un petit script
  (`/etc/hotplug.d/iface/95-homeqos-restore`). Au premier démarrage, dès que le réseau monte, ce script
  réinstalle homeqos depuis le dépôt (1 à 2 minutes ; message `homeqos` dans le journal). Tes réglages
  (`/etc/config/homeqos`) sont conservés.
- **owut** (mise à niveau assistée en ligne de commande) : le serveur public qui construit les firmwares
  n'accepte pas les dépôts externes. À l'installation, homeqos règle donc owut dans
  `/etc/config/attendedsysupgrade`, en ne touchant que les options vides :
  - homeqos est retiré de la liste des paquets à construire ;
  - les dépôts externes ne sont pas envoyés au serveur ;
  - un script de premier démarrage, inclus dans le nouveau firmware, remet le dépôt, sa clé et la réinstallation.

  Ces réglages sont annulés si tu désinstalles homeqos.
  À savoir : owut lit la liste `remove` dans sa configuration, et l'option `-r` en ligne de commande
  donne alors une erreur. Ajoute plutôt le paquet avec `uci add_list attendedsysupgrade.owut.remove=<paquet>`.
- **Sans garder les réglages** (`sysupgrade -n`) : avec owut, le script de premier démarrage remet tout ; sinon,
  refais l'installation de la section 2.
- Le module LuCI **Attended Sysupgrade** envoie tous les paquets installés au serveur, qui ne connaît pas homeqos :
  la construction peut échouer. Utilise owut, ou retire homeqos avant la mise à niveau et réinstalle-le après.

## 4. Réglages principaux

| Réglage | Réception | Envoi | Rôle |
|---|---|---|---|
| Plafond ouvert | 60 000 kbit/s | 30 000 kbit/s | À placer au-dessus de la capacité de la ligne |
| Plancher | 8 000 kbit/s | 2 000 kbit/s | La bride ne descend jamais en dessous |
| Débit minimal pour brider | 4 000 kbit/s | 1 000 kbit/s | En dessous, un retard n'est pas attribué à ce sens |
| Seuil de retard (jour / nuit) | 50 / 120 ms | 50 / 120 ms | Retard en plus de la normale qui signale une saturation ; avec l'apprentissage, c'est le minimum |
| Apprendre le bruit de la ligne | oui | oui | Relève le seuil au-dessus des pics normaux de la ligne (`sat_adapt`) |
| Marge au-dessus du bruit | 20 ms | 20 ms | Ajoutée au 99e centile du bruit (`sat_adapt_margin_ms`) |
| Plafond du seuil appris | 250 ms | 250 ms | Même sur une ligne très instable, le seuil appris reste en dessous (`sat_delay_max_ms`) |
| Levée de la bride | 10 s | 10 s | Durée de demande faible avant de rouvrir |
| Sonde de rafale | toutes les 15 s | toutes les 15 s | Laisse la box passer en 5G (désactivable) |

Les appareils inconnus (absents de la configuration et des baux DHCP fixes) sont en niveau « secondaire ».
Nuit : 01:00-07:00 par défaut.

Sur une ligne 4G/5G bruitée, un seuil réglé de 80 ms le jour et 150 ms la nuit, avec l'apprentissage, donne
de bons résultats chez nous. Le centile se change avec `sat_adapt_pct` (99 par défaut, en UCI seulement).

## 5. Vérifier que ça marche

- LuCI → Réseau → Anti-saturation : « Ligne fluide : aucune bride » en temps normal. Sous le retard de chaque
  sens, « seuil 144 ms, appris » indique un seuil relevé par l'apprentissage ; « seuil 80 ms » seul, le seuil
  réglé.
- En SSH : `ubus call homeqos status`, `ubus call homeqos events`, `logread -e homeqos`. Dans `status`, chaque
  sens donne `threshold_ms` (seuil en cours), `floor_ms` (seuil réglé), `noise_ms` (bruit appris, `null` tant
  qu'il n'y a pas assez de mesures) et `noise_n` (nombre de mesures).
- Chaque bride est journalisée avec le retard mesuré et le seuil : `saturation (+170 ms, seuil 144 ms)`.
- Le fichier `/tmp/homeqos.status` (lu par les outils de métriques) contient aussi `seuil_dl=` et `seuil_ul=`.
- Le bruit appris est gardé dans `/tmp/homeqos.noise` : il survit à un redémarrage du service, mais repart de
  zéro au redémarrage du routeur (ou s'il a plus de 6 heures).

## 6. Désinstaller

```sh
apk del luci-app-homeqos homeqos
```

Cela retire aussi le script de réinstallation et les réglages owut ajoutés. Pour retirer le dépôt :
`rm /etc/apk/repositories.d/homeqos.list /etc/apk/keys/homeqos.pem`. Tes réglages restent dans
`/etc/config/homeqos` tant que tu ne l'effaces pas.

## 7. Limites

- Les niveaux d'appareils se règlent par adresse **IPv4**. Le trafic IPv6 est mesuré et bridé, mais trié par service seulement.
- Il faut que des serveurs répondent aux horodatages ICMP (5 par défaut, modifiables). Sinon, homeqos se replie
  sur le ping, moins précis : il ne sait plus quel sens sature.
- Pensé pour les liens à débit variable (4G/5G, ADSL/VDSL). Pas testé au-delà de ~60 Mbit/s.
- Interface en anglais, et en français quand LuCI est en français.
- Paquets signés avec la clé du projet ([`build/keys/homeqos.pem`](build/keys/homeqos.pem)).

## 8. Versions

- **2.3.0** : seuil de saturation appris sur le bruit de la ligne (réglages `sat_adapt`, `sat_adapt_margin_ms`,
  `sat_delay_max_ms`, `sat_adapt_pct`) ; seuil affiché dans le tableau de bord, journalisé avec chaque bride et
  écrit dans `/tmp/homeqos.status`.
- **2.2.0** : textes de l'interface en anglais avec traduction française ; liste des appareils actifs stable
  (plus de 64 kbit/s sur les 30 dernières secondes, ordre conservé) ; interface épurée ; paquets prêts pour les
  feeds officiels d'OpenWrt (fichiers propres au dépôt GitHub mis à part).

## 9. Pour les développeurs

| Dossier | Contenu |
|---|---|
| `package/homeqos` | Service `homeqosd` (ucode) : sondes, détection, régulation, files tc, règles nftables, objet ubus |
| `package/luci-app-homeqos` | Tableau de bord et réglages LuCI (JavaScript, sans bibliothèque) |
| `build/` | Construction des paquets sans SDK et du dépôt apk |
| `design-system/` | Système de design de l'interface |
| `outils/banc-luci/` | Banc d'essai du tableau de bord, sans routeur |

- Tests de la logique : `ucode -L "$PWD/package/homeqos/files/usr/share/ucode" package/homeqos/tests/test_core.uc`
  (lancés aussi par GitHub Actions).
- Sur le routeur, `sh package/homeqos/tests/test_ubus_http.sh` vérifie que LuCI peut interroger le service.
- Paquets sans SDK (apk-tools 3 ou plus) : `sh build/build-apk.sh package <clé privée> out`, puis
  `sh build/mkfeed.sh feed <clé privée> build/keys/homeqos.pem out/*.apk`, puis `sh build/publier-feed.sh feed`.
  La version se change à deux endroits seulement : `PKG_VERSION` du `Makefile` de homeqos et `VERSION` de `homeqosd`.
- Ce qui ne sert qu'au dépôt GitHub (survie aux mises à niveau, réglages owut) est dans `build/github-feed/` :
  `build-apk.sh` l'ajoute par défaut ; `HQ_GITHUB_FEED=0` construit les paquets tels qu'un feed officiel les livrerait.
- Textes de l'interface : en anglais dans le code (`_()`), traduction française dans
  `package/luci-app-homeqos/po/fr/homeqos.po`. Après un changement de texte :
  `python build/i18n.py scan package/luci-app-homeqos > package/luci-app-homeqos/po/templates/homeqos.pot`,
  `python build/i18n.py update package/luci-app-homeqos/po/templates/homeqos.pot package/luci-app-homeqos/po/fr/homeqos.po`,
  traduire, vérifier avec `python build/i18n.py check …` (mêmes arguments), puis
  `python build/i18n.py lmo package/luci-app-homeqos/po/fr/homeqos.po build/lmo/homeqos.fr.lmo`.
- Avec le SDK OpenWrt : les `Makefile` de `package/` sont au format des feeds (essai automatique : workflow `sdk-build`).
  `sh build/export-openwrt.sh <dossier>` prépare les copies pour openwrt/packages et openwrt/luci.
- Banc d'essai : `python outils/banc-luci/make.py package/luci-app-homeqos [fr|en]`, puis ouvrir
  `outils/banc-luci/index.html` (paramètres `?dark=1`, `?off=1`, `?scen=0`).

Licence : [GPL-2.0](LICENSE).

---

<a id="english"></a>
# 🇬🇧 English

**homeqos** is anti-bufferbloat QoS for OpenWrt routers on **variable-rate links** such as 4G/5G boxes.
It ships as OpenWrt packages with a LuCI app.

Fixed-rate shapers (SQM, cake) throttle the network all the time, even when the link could go faster. On EN-DC
boxes (LTE + 5G NR), shaping the upload also keeps the modem from moving traffic to 5G: in our tests the upload fell
from 16-20 to 5 Mbit/s with SQM. homeqos does the opposite: **the link stays open, and it only clamps a direction
while that direction really saturates**, then opens again.

> ⚠️ Unofficial package, not made or endorsed by the OpenWrt project. Use at your own risk.
> Tested on a Linksys WRT3200ACM (OpenWrt 25.12) behind a Huawei 5G box, links up to ~60 Mbit/s.
> The user interface is in English, and in French when LuCI is set to French.

## How it works

- **Per-direction one-way delay.** Twice a second under load, ICMP timestamp requests to 5 public servers give
  the upload and download delays separately, so homeqos knows which direction saturates. It falls back to plain
  RTT if the timestamp servers stop answering.
- **Open by default.** Each direction's ceiling sits above the link capacity.
- **Clamp only on real saturation**: extra delay above the threshold for 1 s, seen by at least 2 servers, **and** real
  traffic in that direction (≥ 4 Mbit/s down or 1 Mbit/s up, 2 s average). A lone radio spike or a short burst does
  not clamp.
- **Threshold learned from the line** (2.3.0): while no direction carries real demand, homeqos measures the normal
  delay variation and keeps the threshold above it (99th percentile + 20 ms, at most 250 ms). It never goes below the
  configured threshold (50 ms by day, 120 ms at night by default). Nothing changes on fibre; on 4G/5G, where the
  operator adds 100 ms spikes even on an idle line, false clamps go away. Each direction learns on its own: on our
  line the download learned 135-145 ms and the upload stayed at its configured threshold, giving 5 clamps in 21 hours
  (all real upload saturation) instead of 115 in 6 hours with a fixed 50 ms. The first learned threshold needs about
  10 minutes of quiet line; older samples lose half their weight every hour, so the threshold follows the line.
- **While clamped**: ceiling at 90 % of the measured peak, −10 % while still saturated, +5 % per half second when the
  delay is good again. The clamp is released after 10 s of low demand, or once it has climbed back near the open ceiling.
- **Burst probe for EN-DC modems**: every 15 s while clamped, the ceiling opens for 1 s. If the link delivers more
  (the modem moved to 5G), the clamp restarts from that rate.
- **Sharing while clamped** (HTB + fq_codel): by service (real-time, interactive, streaming, bulk) and by device tier
  (priority, normal, low), with per-device fairness.
- **LuCI dashboard** (Network → Anti-saturation QoS): live state, delays, 5-minute chart, active devices with editable tier,
  events; settings page.

## Install (OpenWrt 25.12 or newer, apk)

```sh
wget -O /etc/apk/keys/homeqos.pem https://skynet-marwen.github.io/homeqos-openwrt/homeqos.pem
echo https://skynet-marwen.github.io/homeqos-openwrt/packages.adb > /etc/apk/repositories.d/homeqos.list
apk update
apk add luci-app-homeqos
```

After adding the feed, homeqos is listed in LuCI → System → Software like any other package, and `apk upgrade`
updates it. Then set each direction's **open ceiling slightly above your link's best rate** (defaults: 60 Mbit/s
down, 30 up).

## Main settings

| Setting (UCI option) | Download | Upload | Purpose |
|---|---|---|---|
| Open ceiling (`open_kbit`) | 60 000 kbit/s | 30 000 kbit/s | Set it above the link capacity |
| Floor (`min_kbit`) | 8 000 kbit/s | 2 000 kbit/s | A clamp never goes below it |
| Minimum rate to clamp (`sat_min_kbit`) | 4 000 kbit/s | 1 000 kbit/s | Below it, delay is not blamed on this direction |
| Delay threshold, day / night (`sat_delay_ms`, `sat_delay_night_ms`) | 50 / 120 ms | 50 / 120 ms | Extra delay that means saturation; the minimum when learning is on |
| Learn the line noise (`sat_adapt`) | on | on | Raises the threshold above the line's normal spikes |
| Margin above the noise (`sat_adapt_margin_ms`) | 20 ms | 20 ms | Added to the 99th percentile of the noise (`sat_adapt_pct`, UCI only) |
| Learned threshold cap (`sat_delay_max_ms`) | 250 ms | 250 ms | The learned threshold stays below it |
| Release (`release_s`) | 10 s | 10 s | Low demand needed before opening again |
| Burst probe (`burst_probe_s`) | every 15 s | every 15 s | Lets an EN-DC modem move to 5G (can be turned off) |

Night is 01:00-07:00 by default. On a noisy 4G/5G line, 80 ms by day and 150 ms at night with learning on works well
for us.

## Check it works

- LuCI → Network → Anti-saturation QoS shows "Line flowing: no clamp" most of the time. Under each direction's delay,
  "threshold 144 ms, learned" means learning raised it; "threshold 80 ms" alone is the configured value.
- Over SSH: `ubus call homeqos status` (per direction: `threshold_ms`, `floor_ms`, `noise_ms`, `noise_n`),
  `ubus call homeqos events`, `logread -e homeqos`. Each clamp is logged with the measured delay and the threshold.
- `/tmp/homeqos.status` (for metrics scripts) also carries `seuil_dl=` and `seuil_ul=`.
- The learned noise is kept in `/tmp/homeqos.noise`: it survives a service restart, starts again after a reboot or
  when older than 6 hours.

## Surviving OpenWrt upgrades

- **sysupgrade keeping settings**: the feed key, the feed and a small hook (`/etc/hotplug.d/iface/95-homeqos-restore`)
  are kept. On first boot, as soon as the network is up, the hook reinstalls homeqos from the feed. Your
  `/etc/config/homeqos` is kept.
- **owut**: the public build server rejects external feeds. On install, homeqos configures owut (only empty options in
  `/etc/config/attendedsysupgrade`): it removes itself from the build list, disables sending external feeds, and adds
  a first-boot script to the image that restores the feed and the reinstall hook. Uninstalling homeqos reverts this.
  Note: with `remove` set in owut's config, the `-r` command-line option errors out; use
  `uci add_list attendedsysupgrade.owut.remove=<pkg>` instead.
- **sysupgrade -n** (no settings kept): owut's first-boot script still restores everything; otherwise reinstall as above.
- The LuCI **Attended Sysupgrade** app sends every installed package to the server, which doesn't know homeqos,
  so the build may fail: use owut, or remove homeqos before upgrading and reinstall it afterwards.

## Uninstall

`apk del luci-app-homeqos homeqos` (also removes the reinstall hook and the owut settings it added). Remove the feed with
`rm /etc/apk/repositories.d/homeqos.list /etc/apk/keys/homeqos.pem`.

## Limits

Device tiers are matched by IPv4 address (IPv6 traffic is shaped but classified by service only). It needs servers that
answer ICMP timestamps (falls back to RTT otherwise). Designed for variable-rate links; not tested above ~60 Mbit/s.

## Changes

- **2.3.0**: saturation threshold learned from the line noise (`sat_adapt`, `sat_adapt_margin_ms`, `sat_delay_max_ms`,
  `sat_adapt_pct`); the threshold is shown on the dashboard, logged with each clamp and written to `/tmp/homeqos.status`.
- **2.2.0**: English UI strings with a French translation; stable active-device list (over 64 kbit/s in the last 30 s,
  order kept); cleaner UI; packages ready for the official OpenWrt feeds (GitHub-only files kept apart).

## Development

Logic tests: `ucode -L "$PWD/package/homeqos/files/usr/share/ucode" package/homeqos/tests/test_core.uc` (also run by GitHub
Actions). On a router, `sh package/homeqos/tests/test_ubus_http.sh` checks that LuCI can query the service. Build without
the SDK (apk-tools ≥ 3): `build/build-apk.sh`, then `build/mkfeed.sh`, then `build/publier-feed.sh`. The `package/`
Makefiles use the OpenWrt feed format (checked by the `sdk-build` workflow). Files only needed by the GitHub feed (upgrade
survival, owut settings) live in `build/github-feed/`; `HQ_GITHUB_FEED=0 build/build-apk.sh ...` builds the packages as an
official feed would ship them. UI strings are English `_()` calls; the French translation is
`package/luci-app-homeqos/po/fr/homeqos.po`, handled with `build/i18n.py` (scan / update / check / lmo).

License: [GPL-2.0](LICENSE).
