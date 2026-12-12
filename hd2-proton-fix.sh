#!/usr/bin/env bash
# Helldivers 2 Proton fix
#
# Installs Proton 11.0-2e as a custom compatibility tool, sets Helldivers 2 to
# use it, and restarts Steam. Safe to run more than once: it only does what is
# missing. Meant to be launched by double-clicking HD2-Proton-Fix.desktop.

set -uo pipefail

GITHUB_REPO="leehowley3/HDIIProtonPatch"
TOOL_NAME="Proton-11.0-2e"
TOOL_VERSION="1791559474 proton-11.0-2e-x86_64"   # contents of the tool's "version" file
TARBALL_URL="https://github.com/$GITHUB_REPO/releases/download/$TOOL_NAME/$TOOL_NAME.tar.xz"
TARBALL_SHA256="e10e14a3a79de18b74bd86f281ea49dd696900b397ac52f5a8372abc0d73cdb0"                        # filled in by make-tarball.sh
HD2_APPID="553850"
NEEDED_SPACE_MB=2500                              # download + unpacked tool, with headroom

TITLE="Helldivers 2 Proton Fix"
TMP_DIRS=()
cleanup() { for d in "${TMP_DIRS[@]}"; do rm -rf "$d"; done; }
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Pop-up helpers (zenity, then kdialog, then plain terminal)

if command -v zenity >/dev/null 2>&1; then UI=zenity
elif command -v kdialog >/dev/null 2>&1; then UI=kdialog
else UI=tty
fi

info() {
    case $UI in
        zenity)  zenity --info --no-markup --width=420 --title="$TITLE" --text="$1" 2>/dev/null ;;
        kdialog) kdialog --title "$TITLE" --msgbox "$1" 2>/dev/null ;;
        *)       printf '\n%s\n' "$1" ;;
    esac
}

fatal() {
    case $UI in
        zenity)  zenity --error --no-markup --width=420 --title="$TITLE" --text="$1" 2>/dev/null ;;
        kdialog) kdialog --title "$TITLE" --error "$1" 2>/dev/null ;;
        *)       printf '\nERROR: %s\n' "$1" >&2 ;;
    esac
    exit 1
}

ask() {  # ask "question" ["Yes label" "No label"]
    local yes=${2:-Yes} no=${3:-No}
    case $UI in
        zenity)  zenity --question --no-markup --width=420 --title="$TITLE" --text="$1" \
                     --ok-label="$yes" --cancel-label="$no" 2>/dev/null ;;
        kdialog) kdialog --title "$TITLE" --yesno "$1" --yes-label "$yes" --no-label "$no" 2>/dev/null ;;
        *)       local reply; printf '\n%s [y/N] ' "$1"; read -r reply </dev/tty; [[ $reply == [yY]* ]] ;;
    esac
}

# Run a command in the background while showing a "please wait" pop-up.
with_spinner() {  # with_spinner "message" command...
    local msg=$1; shift
    "$@" &
    local pid=$!
    if [ "$UI" = zenity ]; then
        ( while kill -0 "$pid" 2>/dev/null; do echo "# $msg"; sleep 1; done; echo 100 ) |
            zenity --progress --pulsate --auto-close --no-cancel --width=420 \
                --title="$TITLE" --text="$msg" 2>/dev/null
    elif [ "$UI" = tty ]; then
        echo "$msg"
    fi
    wait "$pid"
}

# Download with a percentage bar. Returns non-zero on failure or cancel.
download() {  # download url output_file
    local url=$1 out=$2 total pid
    total=$(curl -fsSLI "$url" | tr -d '\r' | awk 'tolower($1) == "content-length:" { n = $2 } END { print n + 0 }')
    curl -fsSL -o "$out" "$url" &
    pid=$!
    if [ "$UI" = zenity ]; then
        local pulsate=()
        [ "$total" -gt 0 ] || pulsate=(--pulsate)
        (
            while kill -0 "$pid" 2>/dev/null; do
                if [ "$total" -gt 0 ]; then
                    local cur pct
                    cur=$(stat -c %s "$out" 2>/dev/null || echo 0)
                    pct=$(( cur * 100 / total )); [ "$pct" -gt 99 ] && pct=99
                    echo "$pct"
                    echo "# Downloading $TOOL_NAME... $(( cur / 1048576 )) of $(( total / 1048576 )) MB"
                fi
                sleep 1
            done
            echo 100
        ) | zenity --progress "${pulsate[@]}" --auto-close --width=420 --title="$TITLE" \
                --text="Downloading $TOOL_NAME..." 2>/dev/null
        if [ "${PIPESTATUS[1]}" -ne 0 ]; then
            kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
            return 1
        fi
    else
        [ "$UI" = tty ] && echo "Downloading $TOOL_NAME, this can take a few minutes..."
    fi
    wait "$pid"
}

# ---------------------------------------------------------------------------
# Steam detection and control

find_steam_roots() {
    local d
    for d in "$HOME/.local/share/Steam" "$HOME/.steam/steam" "$HOME/.steam/root" \
             "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam" \
             "$HOME/.var/app/com.valvesoftware.Steam/data/Steam"; do
        [ -f "$d/config/config.vdf" ] && realpath "$d"
    done | sort -u
}

STEAM_FLATPAK=0
if command -v flatpak >/dev/null 2>&1 && flatpak info com.valvesoftware.Steam >/dev/null 2>&1; then
    if ! command -v steam >/dev/null 2>&1 ||
       flatpak ps --columns=application 2>/dev/null | grep -qx com.valvesoftware.Steam; then
        STEAM_FLATPAK=1
    fi
fi

steam_cmd() {
    if [ "$STEAM_FLATPAK" = 1 ]; then flatpak run com.valvesoftware.Steam "$@"
    else steam "$@"
    fi
}

steam_running() { pgrep -x steam >/dev/null 2>&1; }

wait_for_steam_exit() {
    local i
    for i in $(seq 60); do
        steam_running || return 0
        sleep 1
    done
    return 1
}

close_steam() {
    steam_running || return 0
    steam_cmd -shutdown >/dev/null 2>&1 &
    with_spinner "Closing Steam..." wait_for_steam_exit && return 0
    ask "Steam is taking a long time to close. Force it to close?" "Force close" "Cancel" || return 1
    pkill -x steam; sleep 3
    pkill -9 -x steam; sleep 1
    ! steam_running
}

start_steam() {
    if [ "$STEAM_FLATPAK" = 1 ]; then setsid -f flatpak run com.valvesoftware.Steam >/dev/null 2>&1
    else setsid -f steam >/dev/null 2>&1
    fi
}

# ---------------------------------------------------------------------------
# Edits CompatToolMapping in Steam's config.vdf.
# Usage: compat_mapping check|set <config.vdf>
# Exit: 0 = mapped / set OK, 1 = not mapped, 2 = could not read or write the file.

compat_mapping() {
    command -v python3 >/dev/null 2>&1 || return 2
    python3 - "$1" "$2" "$TOOL_NAME" "$HD2_APPID" <<'PY'
import os, re, shutil, sys, time

mode, path, tool, appid = sys.argv[1:5]
TOKEN = re.compile(r'\s+|//[^\n]*|"((?:[^"\\]|\\.)*)"|([{}])')

def parse(text):
    stack, key, pos = [[]], None, 0
    while pos < len(text):
        m = TOKEN.match(text, pos)
        if not m:
            raise ValueError("unexpected character at offset %d" % pos)
        pos = m.end()
        string, brace = m.group(1), m.group(2)
        if brace == "{":
            if key is None:
                raise ValueError("block without a key")
            node = []
            stack[-1].append([key, node])
            stack.append(node)
            key = None
        elif brace == "}":
            if key is not None or len(stack) == 1:
                raise ValueError("unbalanced braces")
            stack.pop()
        elif string is not None:
            if key is None:
                key = string
            else:
                stack[-1].append([key, string])
                key = None
    if key is not None or len(stack) != 1:
        raise ValueError("unexpected end of file")
    return stack[0]

def dump(node, depth=0):
    ind, out = "\t" * depth, []
    for k, v in node:
        if isinstance(v, list):
            out.append('%s"%s"\n%s{\n%s%s}\n' % (ind, k, ind, dump(v, depth + 1), ind))
        else:
            out.append('%s"%s"\t\t"%s"\n' % (ind, k, v))
    return "".join(out)

def child(node, name, create=False):
    for k, v in node:  # Steam treats keys case-insensitively
        if k.lower() == name.lower():
            if not isinstance(v, list):
                raise ValueError("%s is not a block" % name)
            return v
    if not create:
        return None
    new = []
    node.append([name, new])
    return new

try:
    with open(path, encoding="utf-8") as f:
        root = parse(f.read())
    node = root
    for name in ("InstallConfigStore", "Software", "Valve", "Steam"):
        node = child(node, name, create=(mode == "set"))
        if node is None:
            sys.exit(1)

    if mode == "check":
        entry = child(node, "CompatToolMapping") or []
        entry = child(entry, appid) or []
        sys.exit(0 if dict((k.lower(), v) for k, v in entry).get("name") == tool else 1)

    entry = child(child(node, "CompatToolMapping", create=True), appid, create=True)
    entry[:] = [["name", tool], ["config", ""], ["priority", "250"]]

    shutil.copy2(path, "%s.hd2fix-backup-%s" % (path, time.strftime("%Y%m%d-%H%M%S")))
    tmp = path + ".hd2fix-tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(dump(root))
    os.replace(tmp, path)
except SystemExit:
    raise
except Exception as e:
    print("config.vdf: %s" % e, file=sys.stderr)
    sys.exit(2)
PY
}

# ---------------------------------------------------------------------------
# Tool install

tool_installed() {  # tool_installed <steam_root>
    local dir="$1/compatibilitytools.d/$TOOL_NAME"
    [ -f "$dir/compatibilitytool.vdf" ] && [ "$(cat "$dir/version" 2>/dev/null)" = "$TOOL_VERSION" ]
}

write_tool_vdf() {  # write_tool_vdf <tool_dir>
    cat > "$1/compatibilitytool.vdf" <<EOF
"compatibilitytools"
{
  "compat_tools"
  {
    "$TOOL_NAME"
    {
      "install_path" "."
      "display_name" "$TOOL_NAME"
      "from_oslist"  "windows"
      "to_oslist"    "linux"
    }
  }
}
EOF
}

verify_tarball() { echo "$TARBALL_SHA256  $1" | sha256sum -c --status; }

# Runs in the background under with_spinner, so it cleans up after itself
# rather than relying on the EXIT trap.
install_tool() {  # install_tool <steam_root> <tarball>
    local tools="$1/compatibilitytools.d" stage status=0
    mkdir -p "$tools" || return 1
    stage=$(mktemp -d "$tools/.hd2fix.XXXXXX") || return 1
    tar -xJf "$2" -C "$stage" &&
        [ "$(cat "$stage/$TOOL_NAME/version" 2>/dev/null)" = "$TOOL_VERSION" ] &&
        write_tool_vdf "$stage/$TOOL_NAME" &&
        rm -rf "${tools:?}/$TOOL_NAME" &&
        mv "$stage/$TOOL_NAME" "$tools/$TOOL_NAME" || status=1
    rm -rf "$stage"
    return $status
}

# ---------------------------------------------------------------------------
# Main

mapfile -t ROOTS < <(find_steam_roots)
[ "${#ROOTS[@]}" -gt 0 ] || fatal "Couldn't find a Steam installation. Open Steam once, log in, then run this again."

NEED_INSTALL=()
NEED_MAPPING=()
for root in "${ROOTS[@]}"; do
    tool_installed "$root" || NEED_INSTALL+=("$root")
    compat_mapping check "$root/config/config.vdf" || NEED_MAPPING+=("$root")
done

if [ "${#NEED_INSTALL[@]}" -eq 0 ] && [ "${#NEED_MAPPING[@]}" -eq 0 ]; then
    info "You're already set up! $TOOL_NAME is installed and Helldivers 2 is set to use it."
    exit 0
fi

plan="This will:"
[ "${#NEED_INSTALL[@]}" -gt 0 ] && plan+=$'\n'"  - Download and install $TOOL_NAME (about 300 MB)"
[ "${#NEED_MAPPING[@]}" -gt 0 ] && plan+=$'\n'"  - Set Helldivers 2 to use $TOOL_NAME"
steam_running && plan+=$'\n'"  - Close Steam and open it again"
plan+=$'\n\n'"Continue?"
ask "$plan" "Continue" "Cancel" || exit 0

if [ "${#NEED_INSTALL[@]}" -gt 0 ]; then
    [ "$TARBALL_SHA256" != "CHANGE-ME" ] || fatal "This copy of the script isn't finished: the download checksum is missing."
    command -v curl >/dev/null 2>&1 || fatal "curl is missing, so the download can't start."

    dl_dir="${NEED_INSTALL[0]}/compatibilitytools.d"
    mkdir -p "$dl_dir" || fatal "Couldn't create $dl_dir."
    free_mb=$(df -Pm "$dl_dir" | awk 'NR == 2 { print $4 }')
    [ "${free_mb:-0}" -ge "$NEEDED_SPACE_MB" ] ||
        fatal "Not enough free space. You need about $NEEDED_SPACE_MB MB free but have ${free_mb} MB."

    work=$(mktemp -d "$dl_dir/.hd2fix-dl.XXXXXX") || fatal "Couldn't create a temporary folder."
    TMP_DIRS+=("$work")
    tarball="$work/$TOOL_NAME.tar.xz"

    download "$TARBALL_URL" "$tarball" ||
        fatal "The download failed or was cancelled. Check your internet connection and try again."
    with_spinner "Checking the download..." verify_tarball "$tarball" ||
        fatal "The download was corrupted. Please run this again."

    for root in "${NEED_INSTALL[@]}"; do
        with_spinner "Installing $TOOL_NAME..." install_tool "$root" "$tarball" ||
            fatal "Installing $TOOL_NAME into $root failed."
    done
    rm -rf "$work"
fi

close_steam || fatal "Steam is still running, so nothing else was changed. Close Steam and run this again."

mapping_failed=0
for root in "${NEED_MAPPING[@]}"; do
    compat_mapping set "$root/config/config.vdf" || mapping_failed=1
done

done_msg="Done! $TOOL_NAME is installed."
if [ "$mapping_failed" = 1 ]; then
    done_msg+=$'\n\n'"Helldivers 2 couldn't be switched over automatically. In Steam, open Helldivers 2's Properties, go to Compatibility, tick \"Force the use of a specific Steam Play compatibility tool\" and pick $TOOL_NAME."
else
    done_msg+=" Helldivers 2 is set to use it."
fi
done_msg+=$'\n\n'"The first launch may take a little longer while Steam sets things up."

if command -v steamos-session-select >/dev/null 2>&1; then
    if ask "$done_msg"$'\n\n'"Switch back to Gaming Mode now?" "Gaming Mode" "Stay on desktop"; then
        steamos-session-select gamescope
        exit 0
    fi
else
    info "$done_msg"
fi

start_steam
