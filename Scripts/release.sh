#!/usr/bin/env bash
# Build the packages for a release, Vox and Vox Pro, with their checksums, into release/. It does NOT publish
# anything: at the end it prints the gh command to run when you are ready. One release carries both editions.
# Usage: Scripts/release.sh   (after bumping version in Cargo.toml and pkgver in both PKGBUILDs)
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p release && rm -rf release/*
for PRO in 0 1; do
    (
        . Scripts/edition.sh
        PKGVER=$(grep -m1 '^pkgver=' "$PKGDIR/PKGBUILD" | cut -d= -f2)
        [ "$VER" = "$PKGVER" ] || { echo "Cargo.toml says $VER but $PKGDIR/PKGBUILD says $PKGVER"; exit 1; }
        echo "=== $NAME $VER"
        python3 Scripts/gen_third_party.py . "$NAME" $( [ "$PRO" = 1 ] && echo --pro )
        Scripts/test.sh $( [ "$PRO" = 1 ] && echo --pro )
        (cd "$PKGDIR" && makepkg -f --noconfirm)
        PKG=$(ls -t "$PKGDIR"/*.pkg.tar.zst | head -1)
        cp "$PKG" release/
        (cd release && sha256sum "$(basename "$PKG")" > "$(basename "$PKG").sha256")
    )
done
PRO=0 . Scripts/edition.sh
echo
echo "Ready in release/. When you want to publish (this posts to GitHub; the AppImage workflow then adds both AppImages):"
echo "  gh release create v$VER release/* --repo $REPO --title \"Vox $VER\" --notes-file NOTES.md"
echo "Then move the stable branch the Nix flake follows (README, NixOS) to this release:"
echo "  git push origin v$VER^{commit}:refs/heads/stable"
