#!/bin/bash
# Installs Maschine+ mods into the Custom Resources folder of a Maschine+ (Maschine 3.7.3).
#
#   ./install.sh export            Ableton export + MiniFreak capture (ARTURIA button)
#   ./install.sh panels            instrument panels (needs the CreativeCave PANEL page installed first)
#   ./install.sh export panels     both
#
# Where to install (default: --ssh):
#   --ssh [root@host]   over Wi-Fi; enable SSH on the Maschine+ (Settings > System). Default host: maschine-plus.local
#   --card [/Volumes/X] the Maschine+ SD card in this Mac (found automatically when left out)
# Other options:
#   --dry-run           check and prepare everything, change nothing on the Maschine
#
# Files of Maschine itself are never shipped here: the installer reads your own copy (Settings > System > Advanced >
# Custom Resources > EXPORT writes it to Maschine Resources/Built-in/3.7.3) and applies small patches to it. When a
# file was already changed by another mod, the patch goes on top of that version.
set -euo pipefail

VERSION=3.7.3
HERE="$(cd "$(dirname "$0")" && pwd)"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/mpm.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

MODE=ssh; HOST=root@maschine-plus.local; CARD=""; DRY=0; WANT_EXPORT=0; WANT_PANELS=0
while [ $# -gt 0 ]; do
  case "$1" in
    export) WANT_EXPORT=1 ;;
    panels) WANT_PANELS=1 ;;
    --ssh) MODE=ssh; if [ $# -gt 1 ] && [ "${2#-}" = "$2" ] && [ "$2" != export ] && [ "$2" != panels ]; then HOST="$2"; shift; fi ;;
    --card) MODE=card; if [ $# -gt 1 ] && [ "${2#-}" = "$2" ] && [ "$2" != export ] && [ "$2" != panels ]; then CARD="$2"; shift; fi ;;
    --dry-run) DRY=1 ;;
    -h|--help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown argument: $1 (see ./install.sh --help)"; exit 1 ;;
  esac
  shift
done
if [ $WANT_EXPORT = 0 ] && [ $WANT_PANELS = 0 ]; then
  echo "Say what to install: ./install.sh export | panels | export panels   (--help for more)"; exit 1
fi

say()  { printf '%s\n' "$*"; }
fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# --- access to the card: R <shell command> runs on the Maschine (busybox sh) or locally for a card in the Mac ---
if [ $MODE = ssh ]; then
  SD=/run/media/mmcblk0p1
  R() { ssh -o BatchMode=yes -o ConnectTimeout=8 "$HOST" "$1"; }
  R true 2>/dev/null || fail "can't reach $HOST over SSH. Enable SSH on the Maschine+ (Settings > System), put your key on it
       (ssh-copy-id $HOST), and check it is in the same network."
  MD5='md5sum'
else
  if [ -z "$CARD" ]; then
    for V in /Volumes/*; do [ -d "$V/Native Instruments/Maschine Resources" ] && { CARD="$V"; break; }; done
  fi
  [ -n "$CARD" ] && [ -d "$CARD/Native Instruments/Maschine Resources" ] || fail "no Maschine+ SD card found under /Volumes (pass --card /Volumes/NAME)"
  SD="$CARD"
  R() { sh -c "$1"; }
  MD5='md5 -r'
fi
RES="$SD/Native Instruments/Maschine Resources"
CUSTOM="$RES/Custom/$VERSION"
BUILTIN="$RES/Built-in/$VERSION"
q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }   # quote for the remote shell
exists() { R "test -f $(q "$1")"; }
fetch()  { R "cat $(q "$1")" > "$2"; }
say "Maschine Resources: $([ $MODE = ssh ] && echo "$HOST:")$RES"
R "test -d $(q "$RES")" || fail "no 'Native Instruments/Maschine Resources' folder on the card"

# put <local stage dir> -> files below Custom/3.7.3 (tar keeps the folders); then compares checksums
put_tree() {
  local SRC="$1" LIST
  LIST=$(cd "$SRC" && find . -type f ! -name '.*' | sed 's|^\./||' | sort)
  if [ $DRY = 1 ]; then say "  (dry run) would copy $(echo "$LIST" | wc -l | tr -d ' ') files"; return; fi
  R "mkdir -p $(q "$CUSTOM")"
  if [ $MODE = ssh ]; then
    ( cd "$SRC" && COPYFILE_DISABLE=1 tar --exclude '._*' --exclude '.DS_Store' -cf - $(ls) ) | R "tar -C $(q "$CUSTOM") -xf - && sync"
  else
    ( cd "$SRC" && COPYFILE_DISABLE=1 tar --exclude '._*' --exclude '.DS_Store' -cf - $(ls) ) | ( cd "$CUSTOM" && tar -xf - )
  fi
  local L RM
  L=$(cd "$SRC" && echo "$LIST" | while IFS= read -r f; do md5 -q "$f"; done)
  RM=$(echo "$LIST" | while IFS= read -r f; do printf '%s\n' "$(q "$CUSTOM/$f")"; done | tr '\n' ' ')
  RM=$(R "for f in $RM; do $MD5 \"\$f\" | cut -c1-32; done")
  [ "$L" = "$RM" ] || fail "files differ after copying; run the installer again"
  say "  ok: $(echo "$LIST" | wc -l | tr -d ' ') files"
}

# patch one Maschine file: $1 = path below Custom/3.7.3, $2 = text that marks our version, $3 = stage dir
patch_file() {
  local F="$1" MARK="$2" OUT="$3/$1" BASE="$STAGE/base" FROM PATCHES="$HERE/ableton-export/patches"
  mkdir -p "$(dirname "$OUT")"
  if exists "$CUSTOM/$F" && ! R "grep -q $(q "$MARK") $(q "$CUSTOM/$F")"; then
    fetch "$CUSTOM/$F" "$BASE"; FROM="the custom version already on the card (another mod)"
  elif exists "$CUSTOM/$F" && fetch "$CUSTOM/$F" "$STAGE/ours" &&
       patch -R -f -s -o "$BASE" "$STAGE/ours" < "$PATCHES/$F.patch" > "$STAGE/patch.log" 2>&1; then
    # already installed: take our patch back out, so changes of other mods in the same file stay
    rm -f "$STAGE/ours" "$BASE.orig" "$BASE.rej"; FROM="the version on the card, updated"
  elif exists "$BUILTIN/$F"; then
    fetch "$BUILTIN/$F" "$BASE"; FROM="your Maschine's own file"
  else
    fail "Maschine's own $F is missing. On the Maschine+: Settings > System > Advanced > Custom Resources > EXPORT,
       then run the installer again."
  fi
  patch -s -o "$OUT" "$BASE" < "$PATCHES/$F.patch" > "$STAGE/patch.log" 2>&1 || {
    cat "$STAGE/patch.log" >&2
    fail "$F: the patch doesn't fit $FROM (another Maschine version, or a mod that changed the same lines)"
  }
  rm -f "$OUT.orig" "$BASE"
  say "  patched $F ($FROM)"
}

# ------------------------------------------------------------------------------------------------- export
if [ $WANT_EXPORT = 1 ]; then
  say "Ableton export + MiniFreak capture:"
  S="$STAGE/export"; mkdir -p "$S/Scripts/Shared"
  patch_file Scripts/Maschine/MaschineMK3/Pages/FilePageMK3.lua exportAbleton "$S"
  patch_file Scripts/Shared/Pages/Dialogs/TextInputPage.lua ArturiaCapture "$S"
  rsync -a --exclude '__pycache__' --exclude '.*' "$HERE/ableton-export/device/Scripts/Shared/AbletonExport" "$S/Scripts/Shared/"
  [ $DRY = 1 ] || R "rm -rf $(q "$CUSTOM/Scripts/Shared/AbletonExport")"
  put_tree "$S"
  # the ARTURIA button needs Maschine (user ni-maschine) to be allowed to open the MiniFreak over USB
  RULE=/etc/udev/rules.d/50-arturia-minifreak.rules
  if [ $MODE = ssh ] && ! R "test -f $RULE"; then
    say "  The ARTURIA button needs a USB permission rule for the MiniFreak on the Maschine's system disk."
    if [ $DRY = 0 ] && [ -t 0 ]; then
      printf '  Install it now? (briefly makes the system disk writable) [y/N] '; read -r A
      if [ "$A" = y ] || [ "$A" = Y ]; then
        R "mount -o remount,rw / && cat > $RULE && mount -o remount,ro / && udevadm control --reload && udevadm trigger" \
          < "$HERE/ableton-export/system/50-arturia-minifreak.rules"
        say "  ok: MiniFreak USB rule installed (a firmware update removes it; run the installer again then)"
      fi
    fi
  elif [ $MODE = card ]; then
    say "  Note: the MiniFreak USB rule can only be installed over SSH (./install.sh export --ssh)."
  fi
fi

# ------------------------------------------------------------------------------------------------- panels
if [ $WANT_PANELS = 1 ]; then
  say "Instrument panels:"
  PAGE=Scripts/Maschine/MaschineMH1071/Pages/PanelPage.lua
  exists "$CUSTOM/$PAGE" && R "test -d $(q "$CUSTOM/pictures/Maschine/HW/MH1071/Panel")" || fail "the CreativeCave PANEL page
       isn't installed. Install it first (https://github.com/photogeen/creativecave-plugins), then run this again."
  R "grep -q -i nodalred2x $(q "$CUSTOM/$PAGE")" || fail "the CreativeCave PANEL page on the card is older than 0.1.5;
       update it first (these panels are made for its 0.1.5 version)."
  if [ $DRY = 0 ]; then
    B="$RES/Backups/panels $(date +%Y-%m-%d\ %H%M%S)"
    R "mkdir -p $(q "$B") && cp $(q "$CUSTOM/$PAGE") $(q "$CUSTOM/stylesheets/Maschine/HW/MaschineMH1071/PanelPage.txt") $(q "$B")/"
    say "  previous PanelPage.lua/.txt saved in Maschine Resources/Backups"
  fi
  put_tree "$HERE/panels/Custom/$VERSION"
fi

[ $MODE = card ] && [ $DRY = 0 ] && ( cd "$RES" && dot_clean -m Custom 2>/dev/null || true )
say ""
say "Done. On the Maschine+: Settings > System > Advanced > Custom Resources on, then RELOAD."
[ $WANT_EXPORT = 1 ] && say "Mac app for the export: ableton-export/mac-app/build.sh (builds 'Maschine to Ableton.app' into /Applications)."
exit 0
