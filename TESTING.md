# How Vox is tested

Vox is made by Obscuratea, who designs it, tests every release and publishes it. The code is written with
Claude Code.

## Automatic

`Scripts/test.sh` runs on every push ([results](https://github.com/Obscuratea/vox-obscurus/actions/workflows/tests.yml)).
A release can't be built unless it passes. Vox Pro is the same code: `Scripts/test.sh --pro` tests it, and CI runs both.

| Area | Checked |
| --- | --- |
| Engine | PipeWire version check, Mono, Dim, solo, push to talk, auto-duck, limiter, removing channels |
| Effects | Compressor, pitch shift, strip EQ |
| Parametric EQ | Every filter type, output gain, old saves |
| Settings | Old settings files still load, channel limits, unique labels |
| Recording | WAV, FLAC (checked with `flac`), Opus (checked with `ffmpeg`) |
| Updater | Versions, checksums, only a real AppImage replaces the AppImage, Nix only needs the version |
| Autostart | The entry runs this program (on Nix: by name, as its path changes with each update) |
| Interface | Program lists: badges, send-back, dragging (`tests/qml`) |
| CPU | No AVX-512 instructions, so it runs on older CPUs |

## By hand

`cargo test --release -- --ignored` (needs a desktop):

- devices follow settings live
- global shortcuts (KDE Plasma)
- the update path up to the password prompt

Before each release Obscuratea also:

- installs it and uses it on a real desktop
- watches CPU and memory with `Scripts/watch_usage.sh` (leaks show as memory growth per hour)
- reads through the code

Last CPU and memory check: Vox 0.3.2, CachyOS (niri), 32 minutes. CPU 2.7% of one core, memory flat at
241 MB.

## Other distributions

`Scripts/test_appimage.sh` runs the AppImage in a container of each distribution, with its own PipeWire,
and checks that all of Vox's devices appear.

| Distribution | PipeWire | Result |
| --- | --- | --- |
| Ubuntu 24.04 (also Mint 22) | 1.0.5 | works |
| Ubuntu 25.10 | 1.4.7 | works |
| Debian 13 | 1.4.2 | works |
| Fedora 42 | 1.4.11 | works |
| Fedora 43 (also Bazzite) | 1.4.11 | works |
| Arch Linux | 1.6.12 | works |
| openSUSE Tumbleweed | 1.6.11 | works |
| Debian 12 | 0.3.65 | too old |

Last run 2026-11-27.

## NixOS

`Scripts/test_nix.sh` builds Vox and Vox Pro with the flake in a `nixos/nix` container, starts each with
PipeWire from Nix, and checks that all of their devices appear. The Nix build is also built on every push
([results](https://github.com/Obscuratea/vox-obscurus/actions/workflows/nix.yml)). The Nix-only code is tested
with `VOX_NIX=1 cargo test` (add `--features pro` for the plugin folders).

## Not tested yet

- Desktops other than KDE Plasma and niri; other distributions on real hardware
- Audio flowing through PipeWire in the automatic tests
- Most of the interface (strips, EQ dragging, Settings, tray)

## Fixed bugs with tests

- 0.3.1, dragged program pills got stuck: `tests/qml/tst_streamlist.qml`
- 0.3.1, crash on CPUs without AVX-512: `Scripts/test.sh`
- 0.3.2, sending a program back: `tests/qml/tst_streamlist.qml`
- After 0.6.3, the AppImage didn't start with the computer: `src/desktop.rs`
- After 0.6.3, a saved scene didn't show as active after a restart: `tests/qml/tst_scenecompare.qml`

## Reporting a bug

Open an issue with your distribution, desktop, Vox version and what happened.
