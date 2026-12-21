# Vox and Vox Pro

Audio mixer and router for Linux: Rust, Qt Quick and PipeWire. Both apps are built from this code; Pro is the `pro` cargo feature.

## Commands

```
cargo run --release                   # Vox (add --features pro for Vox Pro)
Scripts/test.sh                       # every automated test; add --pro for Vox Pro
Scripts/watch_usage.sh                # CPU and memory over time
```

## Where things are

- `src/engine/`: the PipeWire side (`mixer.rs`, `channels.rs`, `apps.rs`). `src/dsp.rs`, `src/peq.rs`: effects and EQ.
- `src/bridge.rs`: what the screens can call. `src/settings.rs`: saved settings.
- `src/plugins.rs`, `src/plug_*.rs`: Pro's plugins. `src/edition.rs`: names of the two apps, must match `Scripts/edition.sh`.
- `qml/`: the screens. `tests/qml/`: their tests.

## Rules

- A change to shared code has to pass `Scripts/test.sh` and `Scripts/test.sh --pro`.
- Old settings files must keep loading. Add a test when the format changes.
- The app must run on CPUs without AVX-512; the test script checks it.
- A fixed bug gets a test, listed at the end of `TESTING.md`.
- Sound itself isn't tested automatically. Say what needs a listen on a real desktop.

## Release

1. Same version in `Cargo.toml`, `Cargo.lock`, `packaging/PKGBUILD` and `pro/packaging/PKGBUILD`. Fixes and small changes are a patch (0.6.x).
2. Write `NOTES.md`.
3. `Scripts/release.sh` builds and tests both, then prints the publish commands. It publishes nothing itself.

## Working with Obscuratea

- Keep replies short, use plain words, put the main point first, and say where things were left off.
- Put work on a branch. Never publish a release or push to `main` unless asked.
