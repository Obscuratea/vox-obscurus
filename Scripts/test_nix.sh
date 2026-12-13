#!/usr/bin/env bash
# Build Vox and Vox Pro with the flake (flake.nix) in a nixos/nix container and check each one runs: start
# PipeWire and WirePlumber from Nix, start the build without a screen, and look for Vox's devices in PipeWire.
# Needs podman. The Nix store is kept in the podman volume vox-nix-store, so later runs are quicker.
#   Scripts/test_nix.sh            both
#   Scripts/test_nix.sh vox-pro    just one (vox or vox-pro)
# Updates flake.lock when the flake's inputs change.
set -uo pipefail
cd "$(dirname "$0")/.."
PACKAGES=("$@")
[ ${#PACKAGES[@]} -gt 0 ] || PACKAGES=(vox vox-pro)

# A clean copy of the source (what git would see, without target/), as the flake reads it.
COPY=$(mktemp -d)
trap 'rm -rf "$COPY"' EXIT
git ls-files -co --exclude-standard -z | xargs -0 cp --parents -t "$COPY"

read -r -d '' INSIDE <<'EOF'
set -eo pipefail
export NIX_CONFIG="experimental-features = nix-command flakes
max-jobs = auto"
cd /src
pkg=$1
nix build "path:/src#$pkg" -o /tmp/result -L 2>&1 | tail -n 25
exe=$(ls /tmp/result/bin/)
grep -q wireplumber "/tmp/result/bin/$exe" || { echo "FAIL: wpctl is not on the wrapper's PATH"; exit 1; }
export XDG_RUNTIME_DIR=/tmp/runtime XDG_CONFIG_HOME=/tmp/config HOME=/tmp/home LANG=C.UTF-8 USER=test EXE=$exe
mkdir -p -m 700 $XDG_RUNTIME_DIR $XDG_CONFIG_HOME $HOME
DBUS_CONF=$(nix build --no-link --print-out-paths --inputs-from path:/src nixpkgs#dbus.out)/share/dbus-1/session.conf
nix shell --inputs-from path:/src nixpkgs#pipewire nixpkgs#wireplumber nixpkgs#dbus nixpkgs#gnugrep nixpkgs#coreutils --command dbus-run-session --config-file "$DBUS_CONF" -- bash -c '
    pipewire >/tmp/pipewire.log 2>&1 & sleep 1
    wireplumber >/tmp/wireplumber.log 2>&1 & sleep 2
    QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software /tmp/result/bin/$EXE >/tmp/vox.log 2>&1 & VOX=$!
    sleep 8
    if ! kill -0 $VOX 2>/dev/null; then echo "FAIL: Vox quit"; cat /tmp/vox.log; exit 1; fi
    NODES=$(pw-cli ls Node | grep -oE "node.description = \"Vox[^\"]*\"" | cut -d\" -f2 | sort | paste -sd, -)
    kill $VOX
    if [ -z "$NODES" ]; then echo "FAIL: no Vox devices in PipeWire"; cat /tmp/vox.log; exit 1; fi
    echo "Vox devices: $NODES"
'
EOF

pass=0; fail=0
for p in "${PACKAGES[@]}"; do
    echo "== $p"
    podman run --rm --network host -v vox-nix-store:/nix -v "$COPY:/src:Z" docker.io/nixos/nix bash -c "$INSIDE" _ "$p"
    if [ $? -eq 0 ]; then pass=$((pass + 1)); echo "   PASS"; else fail=$((fail + 1)); echo "   FAIL"; fi
done
# Keep the lock the build made or updated.
if [ -f "$COPY/flake.lock" ] && ! cmp -s "$COPY/flake.lock" flake.lock; then cp "$COPY/flake.lock" flake.lock; echo "flake.lock updated"; fi
echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
