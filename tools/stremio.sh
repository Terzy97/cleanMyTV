#!/usr/bin/env bash
# Install, launch and configure Stremio on the TV, and pin it to the launcher's dock - all over ADB,
# with no root and nothing uninstalled. Adds the steps the stock flow leaves out: the right APK for
# the TV's ABI, the pm install that does not hang where `adb install` waits on a confirmation that
# never comes, and a pushed theme that puts Stremio on the dock without a rebuild.
#
# Usage: TV_HOST=192.168.1.50 tools/stremio.sh <command> [argument]
#
# Commands:
#   status                  is Stremio installed, and at which version
#   install                 download the Android TV APK for the TV's ABI and install it
#   launch                  open Stremio on the TV
#   addons --list           the known add-on install links this script can open on the TV
#   addons <name or url>    open one add-on install link on the TV (names: torrentio, cinemeta,
#                           opensubtitles, trakt, watchhub); a full https:// manifest URL also works
#   dock                    pin Stremio to the launcher's dock (no rebuild; undo with tools/theme.sh --reset)
#   dock <pkg[,pkg...]>     pin Stremio plus other packages to the dock, in this order
#
# What this does not do: add-ons configured elsewhere and kept in a Stremio account arrive on the TV
# by themselves the moment you sign in - that remains the most reliable way to configure the app, and
# `addons` is the fallback for a TV nobody signed in on. The community setup this encodes is
# docs/STREMIO.md.
set -euo pipefail
# The name checks below use ASCII ranges such as [A-Za-z]. In a Turkish locale GNU grep and sed leave
# i and I out of those ranges (dotted and dotless i), the same reason disable.sh pins the locale (#3286).
# Match bytes, not the user's alphabet.
export LC_ALL=C
PKG=com.stremio.one
DOWNLOADS_PAGE=https://www.stremio.com/downloads
TMPDIR_CREATED=
cleanup() {
  [ -n "$TMPDIR_CREATED" ] && { rm -rf "$TMPDIR_CREATED"; TMPDIR_CREATED=; }
  return 0
}
trap cleanup EXIT

cd "$(dirname "$0")/.." || exit 2

usage() {
  sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'
}

CMD="${1:-}"
[ -n "$CMD" ] || { usage; exit 2; }
case "$CMD" in
  -h | --help) usage; exit 0 ;;
  status | install | launch | addons | dock) ;;
  *)
    echo "Commande inconnue: $CMD" >&2
    usage >&2
    exit 2
    ;;
esac
[ "$#" -le 2 ] || { echo "stremio.sh takes one command and one argument. Nothing was sent to the TV." >&2; usage >&2; exit 2; }

# Judged before the venv: a run whose command line is fine but whose environment is not says which
# environment variable it needs, not which interpreter it misses (theme.sh does the same).
if [ -z "${TV_HOST:-}" ]; then
  echo "Set TV_HOST to the TV's address (or its IP:port): TV_HOST=192.168.1.50 tools/stremio.sh $CMD" >&2
  exit 2
fi

PY=tools/venv/bin/python
[ -x "$PY" ] || PY=tools/venv/Scripts/python.exe
export MSYS_NO_PATHCONV=1
[ -x "$PY" ] || { echo "run: python3 -m venv tools/venv && tools/venv/bin/pip install -r tools/requirements.txt" >&2; exit 1; }

tv() {
  "$PY" -I tools/tv.py "$@"
}

pkg_version() {
  # The version line dumpsys prints for one package, or the empty string when it is not installed.
  "$PY" -I tools/tv.py "dumpsys package $PKG | grep versionName" 2>/dev/null | tr -d '\r' | grep -o '[0-9][0-9a-zA-Z.+-]*' | head -1 || true
}

installed() {
  "$PY" -I tools/tv.py "pm path $PKG" >/dev/null 2>&1
}

cdn() {
  curl -fL --retry 2 --max-time 30 -o "$1" "$2"
}

fetch_page() {
  curl -fsSL --retry 2 --max-time 30 "$DOWNLOADS_PAGE" 2>/dev/null || true
}

pick_apk_url() {
  # $1: the ABI suffix the page's file names end in, e.g. arm64-v8a. The page lists stable and RC
  # builds; stable wins. When the scrape reads nothing useful the function prints nothing, and the
  # caller refuses with the manual step named rather than guess a wrong APK.
  local suffix="$1" page list u
  page="$(fetch_page)"
  [ -n "$page" ] || return 0
  list="$(printf '%s\n' "$page" | grep -o "https://dl.strem.io/android/[^\"']*[.-]${suffix}.apk" | sort -u || true)"
  [ -n "$list" ] || return 0
  for u in $list; do
    case "$u" in *-rc.*) continue ;; esac
    printf '%s\n' "$u"
    return 0
  done
  printf '%s\n' "$list" | head -1
}

apk_suffix_for_abi() {
  case "$1" in
    arm64-v8a) echo "arm64-v8a" ;;
    armeabi-v7a | armeabi) echo "armeabi-v7a" ;;
    x86_64) echo "x86_64" ;;
    x86) echo "x86" ;;
    *) echo ""
  esac
}

abi_of_tv() {
  tv 'getprop ro.product.cpu.abi' | tr -d '\r' | grep -o '[a-z0-9-]*' | head -1
}

known_addon_url() {
  case "$1" in
    torrentio) echo "https://torrentio.strem.fun/manifest.json" ;;
    cinemeta) echo "https://v3-cinemeta.strem.fun/manifest.json" ;;
    opensubtitles) echo "https://opensubtitles-v3.strem.fun/manifest.json" ;;
    trakt) echo "https://trakt.strem.fun/manifest.json" ;;
    watchhub) echo "https://watchhub.strem.fun/manifest.json" ;;
    *) echo ""
  esac
}

valid_pkg() {
  printf '%s' "$1" | grep -Eq '^[A-Za-z0-9._]+$'
}

cmd_status() {
  if installed; then
    v="$(pkg_version)"
    if [ -n "$v" ]; then
      echo "Stremio ($PKG) est installe, version $v."
    else
      echo "Stremio ($PKG) est installe (version inconnue)."
    fi
  else
    echo "Stremio ($PKG) n'est pas installee sur la TV. installe-la avec:"
    echo "  TV_HOST=\$TV_HOST tools/stremio.sh install"
    exit 1
  fi
}

cmd_install() {
  echo "Architecture de la TV..." >&2
  ABI="$(abi_of_tv)"
  [ -n "$ABI" ] || { echo "Impossible de lire ro.product.cpu.abi. La TV repond-elle encore ? Essayez: TV_HOST=\$TV_HOST $PY -I tools/tv.py --probe" >&2; exit 1; }
  echo "  ABI: $ABI" >&2
  SUFFIX="$(apk_suffix_for_abi "$ABI")"
  if [ -z "$SUFFIX" ]; then
    echo "ABI '$ABI' inattendue; le package com.stremio.one couvre arm64-v8a, armeabi-v7a, x86_64 et x86." >&2
    exit 1
  fi
  echo "Cherche la derniere version Android TV ($SUFFIX) sur la page de telechargements..." >&2
  URL="$(pick_apk_url "$SUFFIX")"
  if [ -z "$URL" ]; then
    echo "Telechargements introuvables sur $DOWNLOADS_PAGE (offline, ou la page a change)." >&2
    echo "Telecharge a la main la variante $SUFFIX depuis $DOWNLOADS_PAGE puis:" >&2
    echo "  TV_HOST=\$TV_HOST $PY -I tools/b64push.py stremio.apk /data/local/tmp/stremio.apk" >&2
    echo "  TV_HOST=\$TV_HOST $PY -I tools/tv.py 'pm install -r /data/local/tmp/stremio.apk'" >&2
    exit 1
  fi
  echo "  APK: $URL" >&2
  TMPDIR_CREATED="$(mktemp -d "${TMPDIR:-/tmp}/stremio.XXXXXX")"
  LOCAL="$TMPDIR_CREATED/stremio.apk"
  echo "Telecharge l'APK..." >&2
  if ! cdn "$LOCAL" "$URL"; then
    echo "Le telechargement a echoue. Reessayez, ou prenez a la main le fichier $SUFFIX ici:" >&2
    echo "  $DOWNLOADS_PAGE" >&2
    exit 1
  fi
  if command -v sha256sum >/dev/null 2>&1; then
    echo "  sha256: $(sha256sum "$LOCAL" | awk '{print $1}')" >&2
  fi
  echo "Envoie l'APK sur la TV (les gros fichiers passent par b64push, comptez une minute)..." >&2
  "$PY" -I tools/b64push.py "$LOCAL" /data/local/tmp/stremio.apk
  echo "Installe..." >&2
  # pm install from the shell does not raise the on-screen confirmation some Android 14 builds show
  # `adb install`; it never finishes and the answer below is the workaround the flow documents.
  OUT="$("$PY" -I tools/tv.py 'pm install -r /data/local/tmp/stremio.apk')"
  echo "$OUT" | tr -d '\r'
  "$PY" -I tools/tv.py 'rm -f /data/local/tmp/stremio.apk' >/dev/null
  if installed && [ -n "$(pkg_version)" ]; then
    echo "Stremio est installee. Suivant:" >&2
    echo "  TV_HOST=\$TV_HOST tools/stremio.sh addons --list   # les add-ons du guide (docs/STREMIO.md)" >&2
    echo "  TV_HOST=\$TV_HOST tools/stremio.sh dock            # epingle-la sur le dock" >&2
  else
    echo "L'installation n'a pas pris. Si la TV affiche un mot de passe ou une confirmation, faites-la," >&2
    echo "puis relancez: TV_HOST=\$TV_HOST tools/stremio.sh status" >&2
    exit 1
  fi
}

cmd_launch() {
  if ! installed; then
    echo "Stremio n'est pas installee. Lancez d'abord: TV_HOST=\$TV_HOST tools/stremio.sh install" >&2
    exit 1
  fi
  COMP="$("$PY" -I tools/tv.py "cmd package resolve-activity --brief -c android.intent.category.LEANBACK_LAUNCHER $PKG" | tr -d '\r' | grep -E '^[A-Za-z0-9._]+/[A-Za-z0-9.$_]+' | tail -1)"
  if [ -n "$COMP" ]; then
    tv "am start -n $COMP" >/dev/null
  else
    tv "monkey -p $PKG -c android.intent.category.LEANBACK_LAUNCHER 1" >/dev/null
  fi
  echo "Stremio s'ouvre sur la TV."
}

cmd_addons() {
  ARG="${1:-}"
  if [ -z "$ARG" ] || [ "$ARG" = "--list" ]; then
    echo "Add-ons connus (ouvrez-les sur la TV avec: tools/stremio.sh addons <nom>):"
    for n in torrentio cinemeta opensubtitles trakt watchhub; do
      printf '  %-14s %s\n' "$n" "$(known_addon_url "$n")"
    done
    [ -z "$ARG" ] && { echo "(un chemin complet vers un manifest.json passe aussi)" >&2; exit 2; }
    return 0
  fi
  if ! installed; then
    echo "Stremio n'est pas installee sur la TV. Installez-la d'abord (tools/stremio.sh install):" >&2
    echo "le lien ci-dessous ouvrira sinon un navigateur au lieu de Stremio." >&2
    exit 1
  fi
  case "$ARG" in
    https://* | http://*) URL="$ARG" ;;
    *)
      URL="$(known_addon_url "$ARG")"
      [ -n "$URL" ] || { echo "Nom d'add-on inconnu: $ARG. Les noms connus: tools/stremio.sh addons --list" >&2; exit 2; }
      ;;
  esac
  # The app registers the stremio:// scheme; the https form answers too but can land in a browser.
  DEEP="$(printf '%s' "$URL" | sed 's|^https\{0,1\}://|stremio://|')"
  if tv "am start -a android.intent.action.VIEW -d \"$DEEP\"" >/dev/null 2>&1; then
    echo "Ouverture de l'installation de l'add-on sur la TV: $DEEP" >&2
    echo "Validez sur l'ecran de la TV (Ajouter). Configure Torrentio + Real-Debrid / AllDebrid avant," >&2
    echo "construisez le lien sur torrentio.strem.fun depuis un ordinateur et passez ce lien ici -" >&2
    echo "docs/STREMIO.md raconte le pourquoi." >&2
  else
    echo "La TV n'a pas ouvert le lien ($DEEP). Tour le plus fiable: creez un compte Stremio," >&2
    echo "ajoutez l'add-on depuis un navigateur (stremio.com/), lancez Stremio sur la TV et connectez-vous:" >&2
    echo "les add-ons arrivent seuls. Ouvre l'appli avec: tools/stremio.sh launch" >&2
    exit 1
  fi
}

cmd_dock() {
  # Stremio leads, always: an argument is packages to pin after it, not instead of it, and naming
  # com.stremio.one again does not pin it twice.
  GIVEN="${1:-}"
  if [ -n "$GIVEN" ]; then
    LIST="$PKG,$GIVEN"
  else
    LIST="$PKG"
  fi
  # The overlay theme carries only the dock keys: the launcher merges config.json over its
  # built-in config.xml, so the grid, the buttons and everything else stay stock (themes/README.md).
  RAW=""     # the packages as pinned, for the summary line
  ITEMS=""   # the same packages, quoted, comma-separated, for the JSON
  first=1
  while [ -n "$LIST" ]; do
    P="${LIST%%,*}"
    case "$LIST" in
      *,*) LIST="${LIST#*,}" ;;
      *) LIST="" ;;
    esac
    valid_pkg "$P" || { echo "Nom de package invalide: '$P'. Un seul par valeur: a-z, chiffres, tiret bas et point. Rien envoye a la TV." >&2; exit 2; }
    case "|$RAW|" in
      *"|$P|"*) continue ;;   # deja epingle, toute repetition choisie par l'appelant tombe
    esac
    if [ "$first" -eq 1 ]; then
      RAW="$P"; ITEMS="\"$P\""; first=0
    else
      RAW="$RAW|$P"
      ITEMS="$ITEMS,
    \"$P\""
    fi
  done
  [ -n "$ITEMS" ] || { echo "Aucun package a epingler. Rien envoye a la TV." >&2; exit 2; }
  # The summary line kept the pipes apart while de-duplicating; a comma list reads better.
  RAW="$(printf '%s' "$RAW" | sed 's/|/, /g')"
  DIR="$(mktemp -d "${TMPDIR:-/tmp}/stremio-dock.XXXXXX")"
  TMPDIR_CREATED="$DIR"
  cat > "$DIR/config.json" <<JSON
{
  "dock_apps": [
    $ITEMS
  ],
  "fill_dock": true
}
JSON
  # theme.sh judges a folder by its config.json before sending anything: let it speak.
  ./tools/theme.sh "$DIR"
  echo
  echo "Dock de l'ecran d'accueil: $RAW"
  echo "Retour au dock precedent (une ligne):"
  echo "  TV_HOST=\$TV_HOST tools/theme.sh --reset"
}

case "$CMD" in
  status) cmd_status ;;
  install) cmd_install ;;
  launch) cmd_launch ;;
  addons) cmd_addons "${2:-}" ;;
  dock) cmd_dock "${2:-}" ;;
  *)
    echo "Commande inconnue: $CMD" >&2
    usage >&2
    exit 2
    ;;
esac
