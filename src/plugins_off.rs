//! Vox has no plugin host: this stands in for plugins.rs with the same names, doing nothing, so the engine
//! and the bridge are the same code in both editions. Saved plugin settings are kept (see plugin_slots.rs).

pub use crate::plugin_slots::{Slot, Target};

/// An empty plugin chain: it passes the sound through.
#[derive(Default)]
pub struct Chain;

impl Chain {
    pub fn matches(&self, slots: &[Slot]) -> bool {
        slots.is_empty()
    }

    pub fn apply(&mut self, _slots: &[Slot]) {}

    pub fn process(&mut self, _frames: &mut [[f32; 2]]) {}
}

pub struct Host;

pub fn host() -> &'static Host {
    &Host
}

impl Host {
    pub fn catalog(&self) -> String {
        "[]".into()
    }

    pub fn rescan(&self) {}

    pub fn info(&self, _uri: &str) -> String {
        String::new()
    }

    /// Never delivers: there is nothing to build.
    pub fn build(&self, _slots: Vec<Slot>, _deliver: Box<dyn FnOnce(Chain) + Send>) {}

    pub fn discard(&self, _chain: Chain) {}

    pub fn safe_mode(&self) -> bool {
        false
    }

    pub fn leave_safe_mode(&self) {}
}

pub fn install(_source: &std::path::Path) -> Result<(), String> {
    Err("Plugins need Vox Pro.".into())
}
