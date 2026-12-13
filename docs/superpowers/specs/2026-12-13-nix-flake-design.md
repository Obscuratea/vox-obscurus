# Nix flake for Vox and Vox Pro

For issue #3 (leafayon): let NixOS users install Vox and Vox Pro, built from the official source.

## Goals
- `flake.nix` in the repo with two packages, `vox` and `vox-pro` (default `vox`), usable with
  `nix run github:Obscuratea/vox-obscurus#vox-pro` or added to a NixOS / home-manager config.
- On Nix, Vox works the way it does on Arch: tray, notifications, autostart, plugins (Pro).
- Next to no upkeep: the flake reads `Cargo.lock` and the version from `Cargo.toml`, so releases need no flake edits.

## Non-goals
- No NixOS module, no nixpkgs submission, no binary cache.
- No separate "Vox Flake" edition: it is the same Vox, built another way.

## Anti-goals
- No change at all to the Arch package or the AppImage builds (the user asked for no bloat in them).

## Approaches
- Wrap the AppImage with `appimageTools`: quick, but leans on the AppImage's bundled Qt and the system libpipewire; hacky on NixOS.
- **Build from source in the flake (picked):** Nix's own Rust, Qt 6, PipeWire, SoundTouch, lilv, KWindowSystem. Proper NixOS package.
- A separate Nix edition like Pro: rejected by the user once it was clear it is only a few lines.

## Design
- Build switch `VOX_NIX=1` (like `VOX_NO_KWINDOWSYSTEM`), set only by the flake. Only that build gets the Nix behaviour below; other builds compile none of it.
- Updater: in a Nix build, "Check for updates" still says when a new version is out, but instead of an Update button it says it was installed with Nix and to update through Nix (`nix flake update`, then rebuild).
- Autostart: in a Nix build the autostart entry runs the program by name (found on PATH), not by its /nix/store path, which changes with every update.
- Plugins (Pro): in a Nix build, also look in NixOS's profile folders for LV2, CLAP and VST3
  (`~/.nix-profile/lib/...`, `/etc/profiles/per-user/$USER/lib/...`, `/run/current-system/sw/lib/...`).
- Runtime tools Vox calls (wpctl, notify-send, curl, pkexec) are put on Vox's PATH by the package wrapper where Nix has them.
- GitHub Actions: a job that builds both flake packages, so a broken flake shows up in CI.
- Ships in 0.6.2.

## Testing
- The user has no NixOS. Build both packages in a `nixos/nix` container; check the Nix-only behaviour with unit tests run under `VOX_NIX=1`.
- Start the built Vox in a container with PipeWire and check its devices appear, as `Scripts/test_appimage.sh` does.

## Left to the builder
- Exact nixpkgs attribute names, wrapper details, flake input pin (nixos-unstable vs a release).
