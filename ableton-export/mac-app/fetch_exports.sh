#!/bin/bash
# Copies new or changed Ableton exports from the Maschine+ to the Mac: from its SD card when that is in the Mac
# (any volume with "Ableton Exports" next to "Native Instruments"), else over Wi-Fi (SSH).
# Output for the app, one line each:  FETCHED<TAB><project><TAB><.als path> | REPLACED<TAB><project><TAB><.als path><TAB>
#   <backup folder of the Live version> | SKIPPED<TAB><project> | ERROR<TAB><text>
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
HERE="$(cd "$(dirname "$0")" && pwd)"
HOSTS="${MASCHINE_HOST:-maschine-plus.local}"
SD=/run/media/mmcblk0p1
DEST="${MASCHINE_DEST:-$HOME/Music/Ableton/User Library/Live Sets/Maschine Exports}"
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=6 -o ServerAliveInterval=10)

# on_maschine <command>: runs a shell command where the exports are (the Maschine over SSH, or the card here)
CARD="${MASCHINE_CARD:-}"
[ -n "$CARD" ] || for V in /Volumes/*; do
    [ -d "$V/Ableton Exports" ] && [ -d "$V/Native Instruments" ] && { CARD="$V"; break; }
done
if [ -n "$CARD" ]; then
    SD="$CARD"; MTIME='stat -f %m'; TAR="COPYFILE_DISABLE=1 tar --exclude '._*'"
    on_maschine() { sh -c "$1"; }
else
    HOST=""
    for H in $HOSTS; do
        if ssh "${SSH_OPTS[@]}" "root@$H" true 2>/dev/null; then HOST=$H; break; fi
    done
    if [ -z "$HOST" ]; then
        printf 'ERROR\tThe Maschine+ is not reachable. Is it switched on, in the same Wi-Fi, and is SSH enabled (Settings > System)? Or put its SD card in this Mac.\n'
        exit 1
    fi
    MTIME='stat -c %Y'; TAR=tar
    on_maschine() { ssh "${SSH_OPTS[@]}" "root@$HOST" "$1" < /dev/null; }
fi
REMOTE="$SD/Ableton Exports"

# "<mtime> <project folder>" for every exported set on the Maschine
LIST=$(on_maschine "cd \"$REMOTE\" 2>/dev/null || exit 0; for D in *\\ Project; do [ -d \"\$D\" ] || continue; for A in \"\$D\"/*.als; do [ -f \"\$A\" ] && echo \"\$($MTIME \"\$A\") \$D\"; done; done")
if [ -z "$LIST" ]; then
    printf 'ERROR\tNo exports found on the Maschine yet. Export with File > EXPORT > ABLETON first.\n'
    exit 1
fi

# projects saved on the Maschine after their last export: their newest changes aren't in any export yet
PROJ="$SD/Native Instruments/Maschine 3/Projects"
on_maschine "cd \"$REMOTE\" 2>/dev/null || exit 0; for D in *\\ Project; do N=\"\${D% Project}\"; for A in \"\$D\"/*.als; do P=\"$PROJ/\$N.mxprj\"; [ -f \"\$A\" ] && [ -f \"\$P\" ] && [ \$($MTIME \"\$P\") -gt \$(( \$($MTIME \"\$A\") + 60 )) ] && echo \"\$N\"; done; done" |
while read -r N; do [ -n "$N" ] && printf 'STALE\t%s\n' "$N"; done

mkdir -p "$DEST"
while read -r STAMP DIR; do
    [ -n "$DIR" ] || continue
    LOCAL="$DEST/$DIR"
    if [ -f "$LOCAL/.maschine-export" ] && [ "$(cat "$LOCAL/.maschine-export")" = "$STAMP" ]; then
        printf 'SKIPPED\t%s\n' "$DIR"
        continue
    fi
    TMP="$DEST/.incoming-$$"
    rm -rf "$TMP"; mkdir -p "$TMP"
    if ! on_maschine "cd \"$REMOTE\" && $TAR -cf - \"$DIR\"" | tar -xf - -C "$TMP" 2> "$TMP.err" || [ ! -d "$TMP/$DIR" ]; then
        if grep -q "No space left" "$TMP.err"; then
            printf 'ERROR\tCopying "%s" failed: your Mac'"'"'s disk is full. Free some space and try again; nothing was changed.\n' "$DIR"
        else
            printf 'ERROR\tCopying "%s" failed (Wi-Fi dropped?). Nothing was changed; try again.\n' "$DIR"
        fi
        rm -rf "$TMP" "$TMP.err"
        continue
    fi
    rm -f "$TMP.err"
    # groups named A<n>: MiniFreak V tracks get the name of hardware preset n from the newest MiniFreak backup
    # (groups whose sound was taken with ARTURIA on the Maschine already hold it). Before the stamp below: a set
    # newer than its stamp counts as edited in Live.
    /usr/bin/python3 "$HERE/name_minifreak_presets.py" "$TMP/$DIR"/*.als 2>/dev/null | grep "^NOTE"
    echo "$STAMP" > "$TMP/$DIR/.maschine-export"
    if [ -d "$LOCAL" ]; then
        EDITED=""
        for A in "$LOCAL"/*.als; do [ "$A" -nt "$LOCAL/.maschine-export" ] && EDITED=1; done
        [ -f "$LOCAL/.edited-in-live" ] && EDITED=1   # merged before: stays the set you work on
        if [ -n "$EDITED" ]; then
            # saved in Live since the last fetch: the new Maschine export is the up-to-date version (sets go Live ->
            # Maschine -> Live as one copy), so it replaces the set; the Live version goes to "Live Backups", whole
            # (samples recorded in Live included), so nothing is lost
            BACKUP="$DEST/Live Backups/$DIR $(date +%Y-%m-%d\ %H%M%S)"
            mkdir -p "$DEST/Live Backups"
            if mv "$LOCAL" "$BACKUP" 2>/dev/null; then
                rm -f "$BACKUP/.edited-in-live"
                mv "$TMP/$DIR" "$LOCAL"
                rm -rf "$TMP"
                ALS=$(ls "$LOCAL"/*.als 2>/dev/null | head -n 1)
                printf 'REPLACED\t%s\t%s\t%s\n' "$DIR" "$ALS" "$BACKUP"
                continue
            fi
        else                        # untouched copy: to the Trash (or "Older"), so nothing is lost
            OLD="$DIR $(date +%Y-%m-%d\ %H%M%S)"
            mv "$LOCAL" "$HOME/.Trash/$OLD" 2>/dev/null || { mkdir -p "$DEST/Older"; mv "$LOCAL" "$DEST/Older/$OLD"; }
        fi
    fi
    if [ -e "$LOCAL" ]; then
        rm -rf "$TMP"
        printf 'ERROR\tThe old copy of "%s" could not be moved away; close it in Live and try again.\n' "$DIR"
        continue
    fi
    mv "$TMP/$DIR" "$LOCAL"
    rm -rf "$TMP"
    ALS=$(ls "$LOCAL"/*.als 2>/dev/null | head -n 1)
    printf 'FETCHED\t%s\t%s\n' "$DIR" "$ALS"
done <<< "$(sort -rn <<< "$LIST")"   # newest first: the app opens the first one
exit 0
