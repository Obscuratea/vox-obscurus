use cxx_qt_build::{CxxQtBuilder, QmlModule};

fn main() {
    // A QML file missing from the list below only fails at run time ("X is not a type"), so catch it here.
    let listed = include_str!("build.rs");
    for entry in std::fs::read_dir("qml").unwrap().flatten() {
        let name = entry.file_name().to_string_lossy().to_string();
        if name.ends_with(".qml") && !listed.contains(&format!("\"qml/{name}\"")) {
            panic!("qml/{name} is not in build.rs's qml_files list");
        }
    }

    CxxQtBuilder::new_qml_module(QmlModule::new("org.obscura.vox").qml_files([
        "qml/Main.qml",
        "qml/ChannelStrip.qml",
        "qml/ChannelRow.qml",
        "qml/MixerView.qml",
        "qml/OrbitView.qml",
        "qml/OrbitNode.qml",
        "qml/OrbitCard.qml",
        "qml/Lens.qml",
        "qml/RoutingView.qml",
        "qml/EqView.qml",
        "qml/Inspector.qml",
        "qml/Card.qml",
        "qml/Icon.qml",
        "qml/IconButton.qml",
        "qml/Toggle.qml",
        "qml/Tag.qml",
        "qml/Fader.qml",
        "qml/LevelMeter.qml",
        "qml/Chip.qml",
        "qml/Pill.qml",
        "qml/Knob.qml",
        "qml/Raised.qml",
        "qml/PeqCurve.qml",
        "qml/PeqEditor.qml",
        "qml/PluginRack.qml",
        "qml/PluginControl.qml",
        "qml/StreamList.qml",
        "qml/DevicePicker.qml",
        "qml/TextButton.qml",
        "qml/ToneSlider.qml",
        "qml/CutFrame.qml",
        "qml/Themes.qml",
        "qml/Glass.qml",
        "qml/SettingsPanel.qml",
        "qml/KeyCapture.qml",
        "qml/SceneCompare.qml",
    ]))
    .file("src/bridge.rs")
    .build();

    // SoundTouch (the pitch engine EasyEffects uses) is C++, so it gets a small C shim.
    cc::Build::new().cpp(true).file("src/soundtouch_shim.cpp").compile("soundtouch_shim");
    println!("cargo:rerun-if-changed=src/soundtouch_shim.cpp");
    println!("cargo:rustc-link-lib=SoundTouch");

    // The QApplication (see qt_shim.cpp): the tray icon needs Qt Widgets.
    let mut qt = cc::Build::new();
    qt.cpp(true).file("src/qt_shim.cpp").flag_if_supported("-fPIC");
    println!("cargo:rustc-link-lib=Qt6Widgets");
    // VOX_NIX=1 is set by flake.nix: the Nix build's updater, autostart and plugin folders (see those files).
    println!("cargo:rustc-check-cfg=cfg(vox_nix)");
    println!("cargo:rerun-if-env-changed=VOX_NIX");
    if std::env::var_os("VOX_NIX").is_some() {
        println!("cargo:rustc-cfg=vox_nix");
    }
    // VOX_NO_KWINDOWSYSTEM=1 builds without KWindowSystem (no KWin blur), for the AppImage.
    println!("cargo:rerun-if-env-changed=VOX_NO_KWINDOWSYSTEM");
    let kwindowsystem = std::env::var_os("VOX_NO_KWINDOWSYSTEM").is_none();
    if kwindowsystem {
        println!("cargo:rustc-link-lib=KF6WindowSystem");
    } else {
        qt.define("VOX_NO_KWINDOWSYSTEM", None);
    }
    if let Ok(out) = std::process::Command::new("pkg-config").args(["--cflags", "Qt6Widgets", "Qt6Quick"]).output() {
        for flag in String::from_utf8_lossy(&out.stdout).split_whitespace() {
            qt.flag(flag);
        }
    }
    if kwindowsystem {
        qt.flag("-I/usr/include/KF6/KWindowSystem");
    }
    qt.compile("qt_shim");
    println!("cargo:rerun-if-changed=src/qt_shim.cpp");
}
