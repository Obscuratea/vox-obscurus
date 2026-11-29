# Which app a script builds: Vox, or Vox Pro when the script was given --pro (or PRO=1 is set).
# Source it from a script's folder parent; it sets:
#   APP       the app id: program, package, icon and .desktop name (vox-obscurus / vox-pro)
#   NAME      the display name (Vox / Vox Pro)
#   REPO      the GitHub repository releases go to (the same for both: one release carries both editions)
#   FEATURES  the cargo flags for this edition
#   PKGDIR    where its PKGBUILD lives
#   TARGET    cargo's target folder: Vox Pro builds in target/pro so switching doesn't rebuild everything
#   BIN       the program cargo builds (the crate is always vox-obscurus; packaging renames it to $APP)
# The names must match src/edition.rs.
for arg in "$@"; do [ "$arg" = "--pro" ] && PRO=1; done
VER=$(grep -m1 '^version' Cargo.toml | cut -d'"' -f2)
BIN=vox-obscurus
if [ "${PRO:-0}" = 1 ]; then
    APP=vox-pro NAME="Vox Pro" REPO=Obscuratea/vox-obscurus FEATURES="--features pro" PKGDIR=pro/packaging
    TARGET=${CARGO_TARGET_DIR:-target/pro}
else
    APP=vox-obscurus NAME=Vox REPO=Obscuratea/vox-obscurus FEATURES="" PKGDIR=packaging
    TARGET=${CARGO_TARGET_DIR:-target}
fi
export CARGO_TARGET_DIR=$TARGET
