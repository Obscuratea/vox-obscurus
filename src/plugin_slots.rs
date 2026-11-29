//! What a plugin chain looks like in the settings. Both editions read and keep it; only Vox Pro runs
//! plugins (plugins.rs), Vox uses plugins_off.rs in its place.

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// The most plugins one strip or output can carry.
pub const MAX_SLOTS: usize = 6;

/// One plugin in a chain, as it is saved.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Slot {
    pub uri: String,
    /// The plugin's name when it was added, shown even if the plugin is no longer installed.
    pub name: String,
    pub on: bool,
    /// Control values by port symbol. Ports not listed keep the plugin's defaults.
    pub params: BTreeMap<String, f32>,
}

pub fn sanitize(slots: &mut Vec<Slot>) {
    slots.retain(|s| !s.uri.is_empty());
    slots.truncate(MAX_SLOTS);
    for slot in slots.iter_mut() {
        slot.params.retain(|_, v| v.is_finite());
    }
}

/// Where a chain sits.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Target {
    Strip(usize),
    Bus(usize),
}
