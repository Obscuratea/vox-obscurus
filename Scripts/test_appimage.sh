#!/usr/bin/env bash
# Try the AppImage on other distributions: each runs in a fresh container with that distribution's own
# PipeWire and WirePlumber (separate from this computer's sound), starts the AppImage without a screen and
# checks that Vox's devices appear in PipeWire. Needs podman.
#
#   Scripts/test_appimage.sh                    every distribution below
#   Scripts/test_appimage.sh fedora:43          just one
#   Scripts/test_appimage.sh --pro [...]        the Vox Pro AppImage
#   Scripts/test_appimage.sh no-pipewire        just the check below
#
# no-pipewire: Ubuntu 22.04 without PipeWire at all, like the AppImage catalog's test machine. Vox must still
# start (on the spare libpipewire in the AppImage) and say it can't reach PipeWire, instead of failing to load.
set -uo pipefail
cd "$(dirname "$0")/.."
. Scripts/edition.sh
IMAGE=$PWD/release/$APP-$VER-x86_64.AppImage
[ -f "$IMAGE" ] || { echo "No $IMAGE: run Scripts/appimage.sh --container $( [ "$APP" = vox-pro ] && echo --pro ) first"; exit 1; }

DISTROS=()
for arg in "$@"; do [ "$arg" = "--pro" ] || DISTROS+=("$arg"); done
[ ${#DISTROS[@]} -gt 0 ] || DISTROS=(ubuntu:24.04 ubuntu:25.10 debian:13 fedora:42 fedora:43 archlinux:latest opensuse/tumbleweed:latest no-pipewire)

# What a desktop system has anyway: PipeWire, WirePlumber, D-Bus, OpenGL and fonts. The rest is in the AppImage.
read -r -d '' INSIDE <<'EOF'
set -e
if command -v apt-get >/dev/null; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq && apt-get install -y -qq pipewire pipewire-bin wireplumber dbus libgl1 libegl1 libfontconfig1 >/dev/null
elif command -v dnf >/dev/null; then
    dnf install -y -q pipewire pipewire-utils wireplumber dbus-daemon mesa-libGL mesa-libEGL fontconfig >/dev/null
elif command -v pacman >/dev/null; then
    pacman -Sy --noconfirm --needed pipewire wireplumber dbus libglvnd mesa fontconfig >/dev/null
elif command -v zypper >/dev/null; then
    zypper -q -n install pipewire pipewire-tools wireplumber dbus-1 dbus-1-daemon Mesa-libGL1 Mesa-libEGL1 fontconfig >/dev/null
fi
. /etc/os-release
echo "system: $PRETTY_NAME, glibc $(ldd --version | head -1 | grep -oE '[0-9]+\.[0-9]+$'), PipeWire $(pipewire --version | grep -oE 'libpipewire [0-9.]+' | cut -d' ' -f2)"
export XDG_RUNTIME_DIR=/tmp/runtime XDG_CONFIG_HOME=/tmp/config HOME=/tmp/home LANG=C.UTF-8
mkdir -p -m 700 $XDG_RUNTIME_DIR $XDG_CONFIG_HOME $HOME
dbus-run-session -- bash -c '
    pipewire >/tmp/pipewire.log 2>&1 & sleep 1
    wireplumber >/tmp/wireplumber.log 2>&1 & sleep 2
    QT_QPA_PLATFORM=offscreen APPIMAGE_EXTRACT_AND_RUN=1 /test/Vox.AppImage >/tmp/vox.log 2>&1 & VOX=$!
    sleep 8
    if ! kill -0 $VOX 2>/dev/null; then echo "FAIL: Vox quit"; cat /tmp/vox.log; exit 1; fi
    NODES=$(pw-cli ls Node | grep -oE "node.description = \"Vox[^\"]*\"" | cut -d\" -f2 | sort | paste -sd, -)
    kill $VOX
    if [ -z "$NODES" ]; then echo "FAIL: no Vox devices in PipeWire"; cat /tmp/vox.log; exit 1; fi
    echo "Vox devices: $NODES"
    grep -iE "error|cannot|fail" /tmp/vox.log | grep -v "^$" | head -5 | sed "s/^/  log: /" || true
'
EOF

read -r -d '' NO_PIPEWIRE <<'EOF'
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq && apt-get install -y -qq dbus libgl1 libegl1 libfontconfig1 >/dev/null
! ls /usr/lib/x86_64-linux-gnu/libpipewire-0.3.so* >/dev/null 2>&1 || { echo "FAIL: this system has libpipewire"; exit 1; }
export XDG_RUNTIME_DIR=/tmp/runtime XDG_CONFIG_HOME=/tmp/config HOME=/tmp/home LANG=C.UTF-8
mkdir -p -m 700 $XDG_RUNTIME_DIR $XDG_CONFIG_HOME $HOME
dbus-run-session -- bash -c '
    QT_QPA_PLATFORM=offscreen APPIMAGE_EXTRACT_AND_RUN=1 /test/Vox.AppImage >/tmp/vox.log 2>&1 & VOX=$!
    sleep 8
    if ! kill -0 $VOX 2>/dev/null; then echo "FAIL: Vox quit"; cat /tmp/vox.log; exit 1; fi
    kill $VOX
    grep -q "PipeWire engine stopped" /tmp/vox.log || { echo "FAIL: no word about PipeWire"; cat /tmp/vox.log; exit 1; }
    echo "Vox started without PipeWire and says so"
'
EOF

pass=0; fail=0
for d in "${DISTROS[@]}"; do
    echo "== $d"
    if [ "$d" = no-pipewire ]; then
        podman run --rm --network host -v "$IMAGE:/test/Vox.AppImage:ro,Z" docker.io/library/ubuntu:22.04 bash -c "$NO_PIPEWIRE" 2>&1 \
            | grep -vE '^(debconf|WARNING: apt)'
        if [ "${PIPESTATUS[0]}" -eq 0 ]; then pass=$((pass + 1)); echo "   PASS"; else fail=$((fail + 1)); echo "   FAIL"; fi
        continue
    fi
    case $d in */*) ref=docker.io/$d ;; *) ref=docker.io/library/$d ;; esac
    podman run --rm --network host -v "$IMAGE:/test/Vox.AppImage:ro,Z" "$ref" bash -c "$INSIDE" 2>&1 \
        | grep -vE '^(debconf|WARNING: apt)'
    if [ "${PIPESTATUS[0]}" -eq 0 ]; then pass=$((pass + 1)); echo "   PASS"; else fail=$((fail + 1)); echo "   FAIL"; fi
done
echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
