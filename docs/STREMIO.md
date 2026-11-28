# Stremio sur la TV : le guide complet, automatisé

*EN summary: `tools/stremio.sh` installs the Android TV APK matching the TV's ABI, opens add-on
install links on the TV and pins Stremio to the launcher dock. This page maps the community setup
from r/Stremio_France onto those commands, and says which steps must stay manual.*

Ce document transpose le [guide complet d'installation et de configuration de Stremio](https://www.reddit.com/r/Stremio_France/comments/1i8t37q/)
(publié sur r/Stremio_France) au flux de ce dépôt : la TV vient d'être débloquée de son bloat et
porte le lanceur épuré, reste à y mettre le média-center et ses add-ons. Aucune étape ci-dessous
n'a besoin de root ; rien n'est désinstallé ; tout se pilote par `tools/stremio.sh` ou, à la main,
par `tools/tv.py`.

## Ce que le script couvre, ce qu'il ne couvre pas

| Étape du guide Reddit | Automatisée par | Comment |
|---|---|---|
| Télécharger la bonne version (Windows/macOS/Linux/Android/TV) | `stremio.sh install` | détecte l'ABI (`ro.product.cpu.abi`) et prend l'APK correspondant sur la page officielle ; via `pm install` pour éviter le blocage d'`adb install` sur Android 14 |
| Créer un compte | manuel | une saisie clavier à la télécommande ; le compte est ce qui synchronise add-ons, bibliothèque et calendrier |
| Installer les add-ons de base | `stremio.sh addons <nom>` | ouvre le lien d'installation directement dans l'appli TV |
| Configurer Torrentio + Real-Debrid / AllDebrid | semi-automatique | construire le lien sur torrentio.strem.fun (ordinateur), l'ouvrir sur la TV avec `stremio.sh addons <url>` |
| Qualité vidéo, langue des sous-titres, lecteur | manuel | les préférences vivent dans `/data/data`, inaccessible sans root ; réglages → Sous-titres → français |
| Épingler Stremio au nouvel écran d'accueil | `stremio.sh dock` | pousse un thème léger (`dock_apps` + `fill_dock`) sans recompiler le lanceur |

La voie la plus fiable pour les add-ons reste celle du guide : les ajouter depuis un navigateur
(stremio.com) en étant connecté à votre compte, puis ouvrir Stremio sur la TV et se connecter — ils
arrivent tout seuls. `stremio.sh addons` sert au scénario inverse : une TV sur laquelle personne ne
se connecte jamais.

## Les add-ons, dans l'ordre du guide

Base officielle (le catalogue et ses confort) :

| Nom du guide | Lien de manifestation | Commande |
|---|---|---|
| Cinemeta (le catalogue films/séries) | `https://v3-cinemeta.strem.fun/manifest.json` | `tools/stremio.sh addons cinemeta` |
| OpenSubtitles v3 (sous-titres) | `https://opensubtitles-v3.strem.fun/manifest.json` | `tools/stremio.sh addons opensubtitles` |
| Trakt (listes et calendrier) | `https://trakt.strem.fun/manifest.json` | `tools/stremio.sh addons trakt` |
| WatchHub (où est dispo chaque titre) | `https://watchhub.strem.fun/manifest.json` | `tools/stremio.sh addons watchhub` |

Communauté — là où le guide dit « c'est là que se trouvent les modules les plus intéressants » :

| Nom | Lien | Remarques |
|---|---|---|
| Torrentio | `https://torrentio.strem.fun/manifest.json` | à configurer d'abord (voir ci-dessous) ; la variante nue fonctionne aussi |
| Catalogues MDBList (« Ultra Streaming », méta-données TMDB) | généré sur mdblist.com | chaque liste a sa propre URL ; même commande `addons <url>` |
| Anime Kitsu (si vous regardez des animes) | `https://anime-kitsu.strem.fun/manifest.json` | catalogue anime |

Le guide signale les deux pièges à garder en tête : certains contenus de la communauté sont soumis
aux droits d'auteur (un VPN reste une bonne idée, recommande-t-il), et quelques sources ne sont pas
filtrables NSFW.

## Torrentio + débrideur, la partie semi-manuelle

Le manifeste de Torrentio annonce lui-même comment faire : « To configure providers,
RealDebrid/Premiumize/AllDebrid/DebridLink support visit https://torrentio.strem.fun ». Le flux concret :

1. Depuis un ordinateur, ouvrez `https://torrentio.strem.fun`, cochez fournisseurs, tri et votre
   débrideur (collez la clé API Real-Debrid / AllDebrid — elle vit sur leur site, « account »).
2. Copiez le **manifest link** que la page génère (une URL `torrentio.strem.fun/.../manifest.json`
   avec votre configuration encodée dedans, clé comprise).
3. Passez cette URL au script : `TV_HOST=... tools/stremio.sh addons '<l'url générée>'`, et validez
   à la télécommande sur l'écran d'installation.
4. Renouvelez quand vous changez la configuration (l'ancienne entrée se supprime depuis l'écran
   Add-ons de Stremio sur la TV).

« No streams found » dans les tests du guide veut presque toujours dire : Torrentio installé mais le
débrideur non connecté — l'étape 1 a été sautée.

## Bibliothèque et calendrier (le point 4 du guide)

Ça se joue dans l'appli, pas dans ce dépôt : ajouter une série à la bibliothèque alimente le
calendrier intégré. Avec l'add-on Trakt en plus, les listes publiques (y compris les listes Reddit
mentionnées dans les commentaires du fil) se suivent depuis trakt.tv et se retrouvent sur la TV au
moment de la connexion.

## Le dock, une fois tout installé

```bash
TV_HOST=192.168.1.50 tools/stremio.sh dock                        # Stremio seul en tête de dock
TV_HOST=192.168.1.50 tools/stremio.sh dock org.videolan.vlc       # Stremio puis VLC
TV_HOST=192.168.1.50 tools/theme.sh --reset                       # revenir au dock précédent
```

Le dock utilise le même contrat que `launcher/app/src/main/res/values/config.xml` (`dock_apps`,
`fill_dock`), poussé en overlay via `tools/theme.sh` : pas de rebuild, et le retour en arrière est
une seule ligne.

## Dépannage rapide (repris du fil Reddit, traduit en gestes ici)

| Problème | À faire |
|---|---|
| `adb install` reste bloqué (Android 14) | passez par le script : il installe avec `pm install -r` côté TV, pas avec `adb install` |
| Téléchargement des releases introuvable | le script vous imprime le geste manuel (page officielle + `tools/b64push.py`) plutôt que de choisir un mauvais APK |
| « No streams found » | le débrideur n'est pas connecté à Torrentio (voir section débrideur) |
| Add-ons absents malgré le compte | forcez une fermeture : `tools/tv.py 'am force-stop com.stremio.one'` puis `tools/stremio.sh launch` |
| Le lanceur épuré a repris la main après une mise à jour firmware | relancez `launcher/build-and-install.sh`, puis `tools/stremio.sh dock` |

## Limites volontaires

- Pas d'injection de préférences (lecteur, sous-titres, thème sombre) : sans root, `/data/data`
  est inaccessible en lecture/écriture, et le guide prévoit de toute façon un passage par les
  réglages. Ne réclamez pas le root ici, ce dépôt n'en fait jamais.
- Pas d'écran de connexion automatisé : compte = saisie manuelle, et une adresse jetable convient
  très bien tant que vous en gardez le contrôle (conseil du guide).
- Les liens de manifestations d'add-ons sont ceux que leurs auteurs publient ; lorsqu'un projet
  déménage, `stremio.sh addons <url>` prend n'importe quelle URL complète.
