//! The PipeWire side. Every input strip and output bus is a PipeWire stream:
//! - hardware strips capture from a source; the Apps and Media strips record the
//!   "Vox Apps" / "Vox Media" devices that programs play into ("Vox Pro Apps" in Vox Pro, see edition.rs)
//! - A buses play to a hardware sink; B buses play into the "Vox B1/B2" virtual mics
//!
//! All streams share one node group, so PipeWire schedules them on one clock, and one link
//! group, so WirePlumber never wires them into each other (no feedback loops through us).
//! Processing runs on this thread's main loop, so the stream callbacks and the command
//! handler share the mixer without locks. Strips write processed audio into ring buffers
//! and each bus reads from them, which costs at most one graph cycle of delay.
//!
//! The code is split by what it deals with:
//! - mixer.rs: the audio itself (voice tools, plugins, mixing, ducking, limiter, recording)
//! - channels.rs: our own streams and virtual devices, and the sound cards the user can pick
//! - apps.rs: other programs' streams (listing, muting, moving them onto a strip)
//! - this file: what the UI thread sees (`Shared`, `Command`, `start`) and the main loop tying it together

mod apps;
mod channels;
mod mixer;

use crate::plugins::{Chain, Target};
use crate::settings::{MAX_BUSES, MAX_STRIPS, Settings, slug};
use crate::{APP_ID, APP_NAME};
use apps::Apps;
use channels::{NodeInfo, OwnDevices, PortInfo, Streams};
use mixer::Mixer;
use pipewire as pw;
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{Arc, Mutex};

const GROUP: &str = APP_ID;
const OWN_PREFIX: &str = crate::edition::NODE_PREFIX;

/// The node.name of the device a virtual strip records or a B bus plays into: "vox_obscurus_apps", "vox_obscurus_b1".
pub fn device_name(label: &str) -> String {
    format!("{OWN_PREFIX}_{}", slug(label))
}

/// The devices other programs see, one per virtual strip (a sink to play into) and one per B bus (a
/// microphone): node.name -> (description, media.class).
fn wanted_devices(settings: &Settings) -> Vec<(String, String, &'static str)> {
    let sinks = settings
        .strips
        .iter()
        .filter(|s| s.virtual_input)
        .map(|s| (device_name(&s.label), format!("{APP_NAME} {}", s.label), "Audio/Sink"));
    let mics = settings
        .buses
        .iter()
        .filter(|b| b.virtual_output)
        .map(|b| (device_name(&b.label), format!("{APP_NAME} {} (Mic)", b.label), "Audio/Source/Virtual"));
    sinks.chain(mics).collect()
}

/// Whether one of our own node names is a device (Apps, B1...) rather than one of our streams (in1, out_a1).
fn is_device(own_name: &str) -> bool {
    let Some(rest) = own_name.strip_prefix(OWN_PREFIX).and_then(|r| r.strip_prefix('_')) else { return false };
    let stream = rest.starts_with("out_") || rest.strip_prefix("in").is_some_and(|n| !n.is_empty() && n.bytes().all(|c| c.is_ascii_digit()));
    !stream
}

#[derive(Clone, Debug, serde::Serialize)]
pub struct Device {
    pub name: String,
    pub description: String,
}

#[derive(Default, serde::Serialize)]
pub struct Devices {
    pub sources: Vec<Device>,
    pub sinks: Vec<Device>,
}

/// State the UI thread reads.
pub struct Shared {
    /// Deepest compressor / limiter gain reduction (dB, positive) since the UI last asked.
    pub strip_reduction: [AtomicU32; MAX_STRIPS],
    pub bus_reduction: [AtomicU32; MAX_BUSES],
    pub strip_peaks: [[AtomicU32; 2]; MAX_STRIPS],
    pub bus_peaks: [[AtomicU32; 2]; MAX_BUSES],
    pub devices: Mutex<Devices>,
    /// node.name -> global id of the nodes we created, so they can be made system defaults.
    pub own_nodes: Mutex<HashMap<String, u32>>,
    /// Programs currently playing into Apps/Media or recording from B1/B2, as JSON.
    pub streams: Mutex<String>,
    /// Set when the PipeWire connection can't be made or is lost; the UI shows it. Empty when all is well.
    pub status: Mutex<String>,
    /// "missing" when PipeWire can't be reached, "old <version>" when it is older than MIN_PIPEWIRE, else empty.
    /// The UI then covers the mixer with an explanation.
    pub pipewire: Mutex<String>,
    /// True while the push-to-talk key is held (set by the shortcut listener).
    pub ptt_held: AtomicBool,
    /// Things the desktop asked for that the UI has to carry out (e.g. "mute-mics"), oldest first.
    pub events: Mutex<Vec<String>>,
    /// Frames in the last cycle an output was asked for (PipeWire's quantum), for the latency in the status bar.
    pub cycle: AtomicU32,
    /// Per output: the file being recorded to, "!reason" if it couldn't start, "" when not recording.
    pub recording: Mutex<Vec<String>>,
}

impl Shared {
    pub(crate) fn new() -> Self {
        Self {
            strip_reduction: std::array::from_fn(|_| AtomicU32::new(0)),
            bus_reduction: std::array::from_fn(|_| AtomicU32::new(0)),
            strip_peaks: std::array::from_fn(|_| std::array::from_fn(|_| AtomicU32::new(0))),
            bus_peaks: std::array::from_fn(|_| std::array::from_fn(|_| AtomicU32::new(0))),
            devices: Mutex::default(),
            own_nodes: Mutex::default(),
            streams: Mutex::new("[]".into()),
            status: Mutex::default(),
            pipewire: Mutex::default(),
            ptt_held: AtomicBool::new(false),
            events: Mutex::default(),
            cycle: AtomicU32::new(0),
            recording: Mutex::new(vec![String::new(); Settings::default().buses.len()]),
        }
    }
}

// Non-negative floats order the same as their bit patterns, so fetch_max works on the bits.
pub(super) fn record_peak(cell: &AtomicU32, value: f32) {
    cell.fetch_max(value.to_bits(), Ordering::Relaxed);
}

/// The loudest sample since the last call.
pub fn take_peak(cell: &AtomicU32) -> f32 {
    f32::from_bits(cell.swap(0, Ordering::Relaxed))
}

pub enum Command {
    Apply(Settings),
    /// Mute or unmute one program's stream (by PipeWire node id).
    MuteStream(u32, bool),
    /// Send one program's playback to a virtual strip, by PipeWire node id and the strip's slug ("apps", "game").
    MoveStream(u32, String),
    /// Undo a move: forget our pin and the stream's target, so it plays where it would by itself.
    SendBack(u32),
    /// Start or stop recording one output (by bus index) to a file.
    Record(usize, bool),
    /// A plugin chain the plugin thread finished building, for this strip or output (Vox Pro).
    Chain(Target, Chain),
    /// Plugins were switched back on after a crash: load what the settings ask for.
    ReloadPlugins,
}

pub struct Handle {
    pub shared: Arc<Shared>,
    pub sender: Mutex<pw::channel::Sender<Command>>,
}

/// Frames per cycle Vox asks PipeWire for (the Latency setting), fixed at start like the rate.
static QUANTUM: AtomicU32 = AtomicU32::new(256);

/// The oldest PipeWire Vox works with: it calls functions added in 0.3.77.
pub const MIN_PIPEWIRE: (u32, u32, u32) = (0, 3, 77);

/// The version of the libpipewire this process loaded, e.g. "1.6.11".
fn pipewire_library_version() -> String {
    // SAFETY: pw_get_library_version returns a static, NUL-terminated string; it has existed since PipeWire 0.2.
    unsafe { std::ffi::CStr::from_ptr(pw::sys::pw_get_library_version()) }.to_string_lossy().into_owned()
}

/// True if a version such as "1.0.5" or "0.3.65-1" is at least `min`.
pub fn version_at_least(version: &str, min: (u32, u32, u32)) -> bool {
    let mut parts = version.split(|c: char| !c.is_ascii_digit()).filter(|s| !s.is_empty()).map(|s| s.parse::<u32>().unwrap_or(0));
    (parts.next().unwrap_or(0), parts.next().unwrap_or(0), parts.next().unwrap_or(0)) >= min
}

pub fn start(settings: Settings) -> Handle {
    // The rate and buffer are only read here: the streams and every filter are built for them.
    crate::dsp::set_sample_rate(settings.prefs.sample_rate);
    QUANTUM.store(settings.prefs.quantum(), Ordering::Relaxed);
    let shared = Arc::new(Shared::new());
    let (sender, receiver) = pw::channel::channel();
    // Too old a libpipewire lacks functions Vox calls, so the engine would crash: say so and don't start it.
    let library = pipewire_library_version();
    if !version_at_least(&library, MIN_PIPEWIRE) {
        eprintln!("vox: PipeWire {library} is older than {}.{}.{}", MIN_PIPEWIRE.0, MIN_PIPEWIRE.1, MIN_PIPEWIRE.2);
        *shared.pipewire.lock().unwrap() = format!("old {library}");
        *shared.status.lock().unwrap() = format!("PipeWire {library} is too old");
        return Handle { shared, sender: Mutex::new(sender) };
    }
    let thread_shared = shared.clone();
    let thread_sender = sender.clone();
    std::thread::Builder::new()
        .name("vox-pipewire".into())
        .spawn(move || {
            if let Err(e) = run(settings, thread_shared.clone(), receiver, thread_sender) {
                eprintln!("{APP_ID}: PipeWire engine stopped: {e}");
                *thread_shared.status.lock().unwrap() =
                    format!("Can't reach PipeWire. Is it running? Restart {APP_NAME} once it is.");
                *thread_shared.pipewire.lock().unwrap() = "missing".into();
            }
        })
        .expect("failed to start the audio thread");
    Handle { shared, sender: Mutex::new(sender) }
}

/// Everything the PipeWire thread keeps. The main loop's callbacks share it, one at a time, so no locks.
struct Engine {
    core: pw::core::CoreRc,
    registry: pw::registry::RegistryRc,
    shared: Arc<Shared>,
    /// For work that finishes later and reports back as a command (plugin chains).
    sender: pw::channel::Sender<Command>,
    mixer: Rc<RefCell<Mixer>>,
    streams: RefCell<Streams>,
    /// The virtual devices we made.
    devices: OwnDevices,
    /// Sound cards and other devices the user can pick, by node id.
    nodes: RefCell<HashMap<u32, NodeInfo>>,
    /// Ports, for linking each B bus stream into its mic, and the links we made.
    ports: RefCell<HashMap<u32, PortInfo>>,
    links: RefCell<HashMap<(u32, u32), pw::link::Link>>,
    apps: Apps,
    /// Streams are only opened once the registry has listed what exists, and after that whenever a device a
    /// slot wants appears or goes away. Until then the newest settings wait in `first`.
    ready: Cell<bool>,
    first: RefCell<Option<Settings>>,
}

impl Engine {
    /// Whether a device (by node.name) exists right now: one of the user's, or one we made.
    fn present(&self, name: &str) -> bool {
        self.nodes.borrow().values().any(|n| n.device.name == name) || self.shared.own_nodes.lock().unwrap().contains_key(name)
    }

    /// A device came or went: open or close the streams that depend on it.
    fn refresh(&self) {
        if !self.ready.get() {
            return;
        }
        if let Ok(mut streams) = self.streams.try_borrow_mut() {
            channels::reconcile(&self.core, &self.mixer, &mut streams, &|name| self.present(name), &|_| false);
        }
    }

    /// Take new settings; reopen only the streams whose device changed or whose slot now holds another channel.
    fn apply(&self, new: Settings, first: bool) {
        channels::sync_devices(&self.core, &self.devices, &new);
        let old = self.mixer.borrow_mut().take(new.clone(), &self.sender);
        let changed = |role| first || channels::role_changed(role, &old, &new);
        channels::reconcile(&self.core, &self.mixer, &mut self.streams.borrow_mut(), &|name| self.present(name), &changed);
    }

    /// Something appeared in the PipeWire graph.
    fn on_global(self: &Rc<Self>, global: &pw::registry::GlobalObject<&pw::spa::utils::dict::DictRef>) {
        let Some(props) = global.props else { return };
        use pw::types::ObjectType;
        match global.type_ {
            ObjectType::Metadata => {
                if props.get("metadata.name") == Some("default") {
                    if let Ok(bound) = self.registry.bind::<pw::metadata::Metadata, _>(global) {
                        self.apps.set_metadata(bound);
                    }
                }
            }
            ObjectType::Link => {
                let end = |key| props.get(key).and_then(|id| id.parse::<u32>().ok());
                if let (Some(output), Some(input)) = (end("link.output.node"), end("link.input.node")) {
                    self.apps.add_link(global.id, output, input, &self.shared);
                }
            }
            ObjectType::Port => {
                let node = props.get("node.id").and_then(|id| id.parse().ok());
                let (Some(node), Some(direction), Some(channel)) = (node, props.get("port.direction"), props.get("audio.channel"))
                else {
                    return;
                };
                self.ports.borrow_mut().insert(global.id, PortInfo { node, output: direction == "out", channel: channel.to_string() });
                // Only our own B streams and mics need linking; skip every other port.
                if self.shared.own_nodes.lock().unwrap().values().any(|&id| id == node) {
                    channels::link_virtual_mics(&self.core, &self.shared, &self.ports.borrow(), &mut self.links.borrow_mut());
                }
            }
            ObjectType::Node => self.on_node(global, props),
            _ => {}
        }
    }

    fn on_node(self: &Rc<Self>, global: &pw::registry::GlobalObject<&pw::spa::utils::dict::DictRef>, props: &pw::spa::utils::dict::DictRef) {
        let name = props.get("node.name").unwrap_or_default();
        if name.starts_with(OWN_PREFIX) {
            self.shared.own_nodes.lock().unwrap().insert(name.to_string(), global.id);
            self.refresh();
            return;
        }
        let class = props.get("media.class").unwrap_or_default();
        if matches!(class, "Stream/Output/Audio" | "Stream/Input/Audio") {
            self.apps.add_stream(Rc::downgrade(self), global, name, class == "Stream/Input/Audio");
            return;
        }
        if !matches!(class, "Audio/Source" | "Audio/Source/Virtual" | "Audio/Sink") {
            return;
        }
        let description = props.get("node.description").or_else(|| props.get("node.nick")).unwrap_or(name);
        let device = Device { name: name.to_string(), description: description.to_string() };
        self.nodes.borrow_mut().insert(global.id, NodeInfo { class: class.to_string(), device });
        channels::publish_devices(&self.nodes.borrow(), &self.shared);
        self.refresh();
    }

    /// Something left the PipeWire graph.
    fn on_global_remove(&self, id: u32) {
        self.apps.remove(id, &self.shared);
        let gone_device = self.nodes.borrow_mut().remove(&id).is_some();
        if gone_device {
            channels::publish_devices(&self.nodes.borrow(), &self.shared);
        }
        let gone_own = {
            let mut own = self.shared.own_nodes.lock().unwrap();
            let before = own.len();
            own.retain(|_, node| *node != id);
            own.len() != before
        };
        if gone_device || gone_own {
            self.refresh();
        }
        if self.ports.borrow_mut().remove(&id).is_some() {
            self.links.borrow_mut().retain(|&(out, input), _| out != id && input != id);
        }
    }

    /// The registry's first listing is done: open everything with the newest settings.
    fn on_first_listing(&self) {
        if self.ready.replace(true) {
            return;
        }
        if let Some(settings) = self.first.borrow_mut().take() {
            self.apply(settings, true);
        }
    }

    /// A command from the UI thread (or the plugin thread).
    fn on_command(&self, command: Command) {
        match command {
            Command::Apply(settings) => {
                if self.ready.get() {
                    self.apply(settings, false);
                } else {
                    // Still waiting for the first listing: the newest settings are the ones to start with.
                    *self.first.borrow_mut() = Some(settings);
                }
            }
            Command::MuteStream(id, muted) => self.apps.mute(id, muted),
            Command::Record(bus, on) => self.mixer.borrow_mut().set_recording(bus, on),
            Command::Chain(target, chain) => self.mixer.borrow_mut().install_chain(target, chain),
            Command::ReloadPlugins => self.mixer.borrow_mut().reload_plugins(&self.sender),
            Command::SendBack(id) => self.apps.send_back(id),
            Command::MoveStream(id, target) => {
                let device = format!("{OWN_PREFIX}_{target}");
                if is_device(&device) && self.devices.borrow().contains_key(&device) {
                    self.apps.move_to(id, device);
                }
            }
        }
    }
}

fn run(
    settings: Settings,
    shared: Arc<Shared>,
    receiver: pw::channel::Receiver<Command>,
    sender: pw::channel::Sender<Command>,
) -> Result<(), pw::Error> {
    pw::init();
    let mainloop = pw::main_loop::MainLoopRc::new(None)?;
    let context = pw::context::ContextRc::new(&mainloop, None)?;
    let core = context.connect_rc(None)?;
    let registry = core.get_registry_rc()?;
    let engine = Rc::new(Engine {
        core: core.clone(),
        registry: registry.clone(),
        mixer: Rc::new(RefCell::new(Mixer::new(shared.clone()))),
        shared: shared.clone(),
        sender,
        streams: RefCell::default(),
        devices: OwnDevices::default(),
        nodes: RefCell::default(),
        ports: RefCell::default(),
        links: RefCell::default(),
        apps: Apps::with_routes_file(crate::settings::routes_path()),
        ready: Cell::new(false),
        first: RefCell::new(None),
    });

    let _registry_listener = registry
        .add_listener_local()
        .global({
            let engine = engine.clone();
            move |global| engine.on_global(global)
        })
        .global_remove({
            let engine = engine.clone();
            move |id| engine.on_global_remove(id)
        })
        .register();

    // The devices exist before the first listing, so the streams that record them can open straight away.
    channels::sync_devices(&core, &engine.devices, &settings);

    // Wait for the registry's first listing (and our own devices) before opening any stream, so a
    // stream is only made for a device that exists. Then open everything with the saved settings.
    *engine.first.borrow_mut() = Some(settings);
    let barrier = core.sync(0)?;
    let _core_listener = core
        .add_listener_local()
        .info({
            let shared = shared.clone();
            move |info| {
                let server = info.version();
                if !version_at_least(server, MIN_PIPEWIRE) {
                    eprintln!("{APP_ID}: the PipeWire server is {server}, older than {}.{}.{}", MIN_PIPEWIRE.0, MIN_PIPEWIRE.1, MIN_PIPEWIRE.2);
                    *shared.pipewire.lock().unwrap() = format!("old {server}");
                }
            }
        })
        .done({
            let engine = engine.clone();
            move |id, seq| {
                if id == 0 && seq == barrier {
                    engine.on_first_listing();
                }
            }
        })
        .error({
            let mainloop = mainloop.clone();
            move |id, _seq, res, message| {
                eprintln!("{APP_ID}: PipeWire error on {id}: {res} {message}");
                if id == 0 {
                    // The connection itself failed (the server went away); nothing here can recover.
                    *shared.status.lock().unwrap() = format!("Lost the connection to PipeWire. Restart {APP_NAME}.");
                    mainloop.quit();
                }
            }
        })
        .register();

    let _commands = receiver.attach(mainloop.loop_(), {
        let engine = engine.clone();
        move |command| engine.on_command(command)
    });

    mainloop.run();
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pipewire_versions_compare_by_number() {
        assert!(version_at_least("0.3.77", MIN_PIPEWIRE));
        assert!(version_at_least("1.0.5", MIN_PIPEWIRE));
        assert!(version_at_least("1.6.11", MIN_PIPEWIRE));
        assert!(version_at_least("0.3.100", MIN_PIPEWIRE), "by number, not as text");
        assert!(!version_at_least("0.3.65", MIN_PIPEWIRE), "Debian 12");
        assert!(!version_at_least("0.3.48-1ubuntu3", MIN_PIPEWIRE), "Ubuntu 22.04");
        assert!(!version_at_least("", MIN_PIPEWIRE));
    }

    #[test]
    fn devices_are_told_apart_from_our_streams() {
        let own = |rest: &str| format!("{OWN_PREFIX}_{rest}");
        assert!(is_device(&own("apps")) && is_device(&own("b2")) && is_device(&own("input_2")));
        assert!(!is_device(&own("in3")) && !is_device(&own("out_b1")) && !is_device("other_apps"));
        assert_eq!(device_name("Browser"), own("browser"));
    }

    /// Against a scratch PipeWire (PIPEWIRE_RUNTIME_DIR set to its folder): adding a virtual input makes its
    /// device, removing a B bus takes its mic away. `cargo test --release -- --ignored devices_follow`
    #[test]
    #[ignore]
    fn devices_follow_the_settings_live() {
        let handle = start(Settings::default());
        let own = |name: &str| handle.shared.own_nodes.lock().unwrap().contains_key(name);
        let wait = |what: &dyn Fn() -> bool| (0..50).any(|_| { std::thread::sleep(std::time::Duration::from_millis(100)); what() });
        let mut next = Settings::default();
        let last_b = next.buses.last().unwrap().label.clone();
        assert!(wait(&|| own(&device_name("Apps")) && own(&device_name(&last_b))), "the default devices appear");
        // A virtual input the starting layout doesn't have, and the last B mic taken away.
        let new = *crate::settings::VIRT_LABELS.iter().find(|l| !next.strips.iter().any(|s| s.label == **l)).unwrap();
        next.strips.push(crate::settings::Strip { label: new.into(), virtual_input: true, routes: vec![false; next.buses.len()], ..Default::default() });
        next.buses.pop();
        let next = Settings::from_json(&next.to_json()).unwrap();
        handle.sender.lock().unwrap().send(Command::Apply(next)).ok().unwrap();
        assert!(wait(&|| own(&device_name(new)) && !own(&device_name(&last_b))), "{new} appears and {last_b} goes");
        assert!(own(&device_name("B1")) && own(&device_name("Media")), "the others stay");
    }
}
