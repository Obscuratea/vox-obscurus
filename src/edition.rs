//! Which app this build is. The same code makes Vox and, with `--features pro`, Vox Pro: everything that
//! differs by name or size is here, and QML reads it through `Mixer.edition()`.

#[cfg(not(feature = "pro"))]
mod values {
    pub const PRO: bool = false;
    pub const APP_NAME: &str = "Vox";
    /// The program, its config folder, its icon and its PipeWire group.
    pub const APP_ID: &str = "vox-obscurus";
    /// Start of the node.name of every device this app makes ("vox_obscurus_apps").
    pub const NODE_PREFIX: &str = "vox_obscurus";
    /// The GitHub repository releases and updates come from. Both editions are in the same releases.
    pub const REPO: &str = "Obscuratea/vox-obscurus";
    pub const DEFAULT_THEME: &str = "night";
    pub const WINDOW_SIZE: (u32, u32) = (1400, 780);

    pub const MAX_HW: usize = 5;
    pub const MAX_VIRT: usize = 6;
    pub const MAX_A: usize = 5;
    pub const MAX_B: usize = 3;
    pub const HW_LABELS: [&str; MAX_HW] = ["Mic", "Input 2", "Input 3", "Input 4", "Input 5"];
    pub const VIRT_LABELS: [&str; MAX_VIRT] = ["Apps", "Media", "Game", "Chat", "Browser", "Aux"];

    /// A new setup: these inputs and outputs, and where each input goes (by output label).
    pub const START_STRIPS: &[(&str, bool, &[&str])] =
        &[("Mic", false, &["B1"]), ("Input 2", false, &[]), ("Apps", true, &["A1"]), ("Media", true, &["A1"])];
    pub const START_BUSES: &[(&str, bool)] = &[("A1", false), ("A2", false), ("A3", false), ("B1", true), ("B2", true)];
}

#[cfg(feature = "pro")]
mod values {
    pub const PRO: bool = true;
    pub const APP_NAME: &str = "Vox Pro";
    pub const APP_ID: &str = "vox-pro";
    pub const NODE_PREFIX: &str = "vox_pro";
    pub const REPO: &str = "Obscuratea/vox-obscurus";
    pub const DEFAULT_THEME: &str = "gold";
    pub const WINDOW_SIZE: (u32, u32) = (1600, 900);

    pub const MAX_HW: usize = 6;
    pub const MAX_VIRT: usize = 8;
    pub const MAX_A: usize = 6;
    pub const MAX_B: usize = 4;
    pub const HW_LABELS: [&str; MAX_HW] = ["Mic", "Input 2", "Input 3", "Input 4", "Input 5", "Input 6"];
    pub const VIRT_LABELS: [&str; MAX_VIRT] = ["Apps", "Media", "Game", "Chat", "Browser", "Music", "Stream", "Aux"];

    pub const START_STRIPS: &[(&str, bool, &[&str])] = &[
        ("Mic", false, &["B1"]),
        ("Input 2", false, &[]),
        ("Input 3", false, &[]),
        ("Apps", true, &["A1"]),
        ("Media", true, &["A1"]),
        ("Game", true, &["A1"]),
        ("Chat", true, &["A1"]),
        ("Browser", true, &["A1"]),
    ];
    pub const START_BUSES: &[(&str, bool)] =
        &[("A1", false), ("A2", false), ("A3", false), ("A4", false), ("A5", false), ("B1", true), ("B2", true), ("B3", true)];
}

pub use values::*;

/// What QML needs to know about this build, as JSON (see Main.qml).
pub fn json() -> String {
    serde_json::json!({
        "pro": PRO,
        "appName": APP_NAME,
        "appId": APP_ID,
        "nodePrefix": format!("{NODE_PREFIX}_"),
        "repo": REPO,
        "defaultTheme": DEFAULT_THEME,
        "width": WINDOW_SIZE.0,
        "height": WINDOW_SIZE.1,
        "limits": { "hw": MAX_HW, "virt": MAX_VIRT, "a": MAX_A, "b": MAX_B },
        "hwLabels": HW_LABELS,
        "virtLabels": VIRT_LABELS,
    })
    .to_string()
}
