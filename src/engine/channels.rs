//! Our own side of PipeWire: a stream for every strip and bus (opened when its device exists, closed when it
//! goes), the virtual devices (Apps, Media, the B mics), the links from each B bus into its mic, and the list
//! of sound cards the user can pick.

use super::mixer::Mixer;
use super::{APP_ID, APP_NAME, Device, Devices, GROUP, OWN_PREFIX, QUANTUM, Shared, device_name, wanted_devices};
use crate::dsp::sample_rate;
use super::mixer::STRIDE;
use crate::settings::{MAX_BUSES, MAX_STRIPS, Settings, slug};
use pipewire as pw;
use pw::properties::properties;
use pw::spa;
use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;
use std::sync::atomic::Ordering;

#[derive(Clone, Copy)]
pub(super) enum Role {
    Strip(usize),
    Bus(usize),
}

struct Live {
    // Drop the listener before the stream it listens to.
    _listener: pw::stream::StreamListener<()>,
    _stream: pw::stream::StreamRc,
}

#[derive(Default)]
pub(super) struct Streams {
    strips: Vec<Option<Live>>,
    buses: Vec<Option<Live>>,
}

fn format_param() -> Vec<u8> {
    let mut info = spa::param::audio::AudioInfoRaw::new();
    info.set_format(spa::param::audio::AudioFormat::F32LE);
    info.set_rate(sample_rate() as u32);
    info.set_channels(2);
    let mut position = [0u32; spa::sys::SPA_AUDIO_MAX_CHANNELS as usize];
    position[0] = spa::sys::SPA_AUDIO_CHANNEL_FL;
    position[1] = spa::sys::SPA_AUDIO_CHANNEL_FR;
    info.set_position(position);
    let object = spa::pod::Object {
        type_: spa::utils::SpaTypes::ObjectParamFormat.as_raw(),
        id: spa::param::ParamType::EnumFormat.as_raw(),
        properties: info.into(),
    };
    spa::pod::serialize::PodSerializer::serialize(std::io::Cursor::new(Vec::new()), &spa::pod::Value::Object(object))
        .expect("audio format serializes")
        .0
        .into_inner()
}

/// Properties for each stream. Returns None when the stream shouldn't exist yet
/// (a hardware strip or bus with no device picked).
fn stream_props(role: Role, settings: &Settings) -> Option<pw::properties::PropertiesBox> {
    let mut props = properties! {
        "media.type" => "Audio",
        "node.group" => GROUP,
        "node.link-group" => GROUP,
        "audio.position" => "FL,FR",
        // Our streams are marked virtual: they carry sound that programs already play (and the call you are
        // in), so a screen share that takes "every program" must be able to leave them out. Vesktop does with
        // "Ignore Virtual"; without the mark, sharing a whole screen echoes the call back. Volume menus also
        // stop listing them as programs. The devices get the mark only if asked (see sync_devices).
        "node.virtual" => "true",
    };
    // Ask PipeWire for Vox's rate and buffer. It follows when nothing else needs another; it is never forced.
    let rate = sample_rate() as u32;
    props.insert("node.rate", format!("1/{rate}"));
    props.insert("node.latency", format!("{}/{rate}", QUANTUM.load(Ordering::Relaxed)));
    let target = match role {
        Role::Strip(i) => {
            let strip = &settings.strips[i];
            props.insert("media.category", "Capture");
            props.insert("node.name", format!("{OWN_PREFIX}_in{}", i + 1));
            props.insert("node.description", format!("{APP_NAME} Input {}", i + 1));
            if strip.virtual_input {
                // Record what programs play into the virtual device named after the strip.
                props.insert("stream.capture.sink", "true");
                device_name(&strip.label)
            } else {
                strip.source.clone()
            }
        }
        Role::Bus(i) => {
            let bus = &settings.buses[i];
            let label = slug(&bus.label);
            props.insert("media.category", "Playback");
            props.insert("node.name", format!("{OWN_PREFIX}_out_{label}"));
            props.insert("node.description", format!("{APP_NAME} {}", bus.label));
            if bus.virtual_output {
                // WirePlumber only links playback streams to sinks, so we link this one to
                // its virtual mic ourselves (see link_virtual_mics).
                return Some(props);
            }
            bus.device.clone()
        }
    };
    if target.is_empty() {
        return None;
    }
    props.insert("target.object", target);
    props.insert("node.dont-fallback", "true");
    props.insert("node.dont-reconnect", "true");
    Some(props)
}

fn open_stream(core: &pw::core::CoreRc, mixer: &Rc<RefCell<Mixer>>, role: Role) -> Option<Live> {
    let props = stream_props(role, &mixer.borrow().settings)?;
    let linked_by_us = matches!(role, Role::Bus(i) if mixer.borrow().settings.buses[i].virtual_output);
    let name = match role {
        Role::Strip(i) => format!("vox-strip-{i}"),
        Role::Bus(i) => format!("vox-bus-{i}"),
    };
    let result = (|| {
        let stream = pw::stream::StreamRc::new(core.clone(), &name, props)?;
        let mixer = mixer.clone();
        let listener = stream
            .add_local_listener_with_user_data(())
            .process(move |stream, _| {
                let Some(mut buffer) = stream.dequeue_buffer() else { return };
                let requested = buffer.requested() as usize;
                let datas = buffer.datas_mut();
                let Some(data) = datas.first_mut() else { return };
                match role {
                    Role::Strip(i) => {
                        let offset = data.chunk().offset() as usize;
                        let size = data.chunk().size() as usize;
                        if let Some(bytes) = data.data() {
                            let end = (offset + size).min(bytes.len());
                            mixer.borrow_mut().capture(i, &bytes[offset.min(end)..end]);
                        }
                    }
                    Role::Bus(i) => {
                        let mut frames = 0;
                        if let Some(bytes) = data.data() {
                            let max = bytes.len() / STRIDE;
                            frames = if requested == 0 { max } else { requested.min(max) };
                            mixer.borrow_mut().playback(i, &mut bytes[..frames * STRIDE]);
                        }
                        let chunk = data.chunk_mut();
                        *chunk.offset_mut() = 0;
                        *chunk.stride_mut() = STRIDE as _;
                        *chunk.size_mut() = (frames * STRIDE) as _;
                    }
                }
            })
            .register()?;
        let format = format_param();
        let mut params = [spa::pod::Pod::from_bytes(&format).expect("valid format pod")];
        let direction = match role {
            Role::Strip(_) => spa::utils::Direction::Input,
            Role::Bus(_) => spa::utils::Direction::Output,
        };
        let mut flags = pw::stream::StreamFlags::MAP_BUFFERS;
        if !linked_by_us {
            flags |= pw::stream::StreamFlags::AUTOCONNECT;
        }
        stream.connect(direction, None, flags, &mut params)?;
        Ok::<_, pw::Error>(Live { _listener: listener, _stream: stream })
    })();
    result.map_err(|e| eprintln!("{APP_ID}: could not open {name}: {e}")).ok()
}

/// Whether a slot should have a stream open right now.
enum Want {
    Never,
    Always,
    /// Only while this device (PipeWire node.name) exists.
    Device(String),
}

fn want(role: Role, settings: &Settings) -> Want {
    let named = |name: &str| if name.is_empty() { Want::Never } else { Want::Device(name.to_string()) };
    match role {
        Role::Strip(i) => {
            let strip = &settings.strips[i];
            if strip.virtual_input {
                Want::Device(device_name(&strip.label))
            } else {
                named(&strip.source)
            }
        }
        Role::Bus(i) => {
            let bus = &settings.buses[i];
            if bus.virtual_output { Want::Always } else { named(&bus.device) }
        }
    }
}

/// Bring one slot in line: reopen it if its device changed, open it once its device exists,
/// close it when its device is gone (so a replugged USB device comes back by itself).
fn sync_slot(
    core: &pw::core::CoreRc,
    mixer: &Rc<RefCell<Mixer>>,
    slot: &mut Option<Live>,
    role: Role,
    settings: &Settings,
    present: &dyn Fn(&str) -> bool,
    changed: bool,
) {
    let wanted = match want(role, settings) {
        Want::Never => false,
        Want::Always => true,
        Want::Device(name) => present(&name),
    };
    if changed {
        *slot = None;
    }
    match (slot.is_some(), wanted) {
        (false, true) => *slot = open_stream(core, mixer, role),
        (true, false) => *slot = None,
        _ => {}
    }
}

pub(super) fn reconcile(
    core: &pw::core::CoreRc,
    mixer: &Rc<RefCell<Mixer>>,
    streams: &mut Streams,
    present: &dyn Fn(&str) -> bool,
    changed: &dyn Fn(Role) -> bool,
) {
    let settings = mixer.borrow().settings.clone();
    // Channels that were removed take their streams with them; new ones get an empty slot.
    streams.strips.resize_with(settings.strips.len().min(MAX_STRIPS), || None);
    streams.buses.resize_with(settings.buses.len().min(MAX_BUSES), || None);
    for i in 0..streams.strips.len() {
        let role = Role::Strip(i);
        sync_slot(core, mixer, &mut streams.strips[i], role, &settings, present, changed(role));
    }
    for i in 0..streams.buses.len() {
        let role = Role::Bus(i);
        sync_slot(core, mixer, &mut streams.buses[i], role, &settings, present, changed(role));
    }
}

/// The virtual devices we made, by node.name. Dropping one takes the device away.
pub(super) type OwnDevices = RefCell<HashMap<String, pw::node::Node>>;

/// Make the devices the settings want and remove the ones they no longer do. They are made on the server (like
/// EasyEffects does) and go away when we disconnect. They get no link group, so WirePlumber is free to connect
/// our streams to them.
pub(super) fn sync_devices(core: &pw::core::CoreRc, devices: &OwnDevices, settings: &Settings) {
    let wanted = wanted_devices(settings);
    let mut devices = devices.borrow_mut();
    devices.retain(|name, _| wanted.iter().any(|(n, _, _)| n == name));
    let rate = (sample_rate() as u32).to_string();
    // A screen share's "every program" also takes devices that are not the system output (Media, the B mics)
    // unless they are marked virtual. The mark is a choice (Prefs::virtual_devices) because KDE's volume menu
    // hides virtual devices by default. A device keeps the mark it was made with, so it is read once.
    let is_virtual = if settings.prefs.virtual_devices { "true" } else { "false" };
    for (name, description, class) in wanted {
        if devices.contains_key(&name) {
            continue;
        }
        let node = core.create_object::<pw::node::Node>(
            "adapter",
            &properties! {
                "factory.name" => "support.null-audio-sink",
                "node.name" => name.as_str(),
                "node.description" => description.as_str(),
                "media.class" => class,
                "audio.position" => "FL,FR",
                "audio.rate" => rate.as_str(),
                "node.virtual" => is_virtual,
                // So the system volume (on the Apps device) also turns the Apps strip down.
                "monitor.channel-volumes" => "true",
            },
        );
        match node {
            Ok(node) => {
                devices.insert(name, node);
            }
            Err(e) => eprintln!("{APP_ID}: could not make {name}: {e}"),
        }
    }
}

/// Whether a slot now holds a different channel or device than in `old`, so its stream has to be reopened.
pub(super) fn role_changed(role: Role, old: &Settings, new: &Settings) -> bool {
    match role {
        Role::Strip(i) => {
            old.strips.get(i).map(|s| (s.virtual_input, &s.label, &s.source)) != new.strips.get(i).map(|s| (s.virtual_input, &s.label, &s.source))
        }
        Role::Bus(i) => old.buses.get(i).map(|b| (&b.label, &b.device)) != new.buses.get(i).map(|b| (&b.label, &b.device)),
    }
}

pub(super) struct NodeInfo {
    pub(super) class: String,
    pub(super) device: Device,
}

pub(super) struct PortInfo {
    pub(super) node: u32,
    pub(super) output: bool,
    pub(super) channel: String,
}

/// Connect each B bus stream to its virtual mic, channel by channel, once both sides' ports exist.
pub(super) fn link_virtual_mics(
    core: &pw::core::CoreRc,
    shared: &Shared,
    ports: &HashMap<u32, PortInfo>,
    links: &mut HashMap<(u32, u32), pw::link::Link>,
) {
    let own = shared.own_nodes.lock().unwrap();
    // A bus stream "out_b1" goes into the device "b1"; A buses have no device of ours, so they are skipped.
    let prefix = format!("{OWN_PREFIX}_out_");
    for (name, &from) in own.iter() {
        let Some(label) = name.strip_prefix(&prefix) else { continue };
        let Some(&to) = own.get(&format!("{OWN_PREFIX}_{label}")) else { continue };
        for (&out_port, out) in ports.iter().filter(|(_, p)| p.node == from && p.output) {
            let Some((&in_port, _)) = ports.iter().find(|(_, p)| p.node == to && !p.output && p.channel == out.channel)
            else {
                continue;
            };
            if links.contains_key(&(out_port, in_port)) {
                continue;
            }
            let link = core.create_object::<pw::link::Link>(
                "link-factory",
                &properties! {
                    "link.output.node" => from.to_string(),
                    "link.output.port" => out_port.to_string(),
                    "link.input.node" => to.to_string(),
                    "link.input.port" => in_port.to_string(),
                },
            );
            match link {
                Ok(link) => {
                    links.insert((out_port, in_port), link);
                }
                Err(e) => eprintln!("{APP_ID}: could not link {label}: {e}"),
            }
        }
    }
}

pub(super) fn publish_devices(nodes: &HashMap<u32, NodeInfo>, shared: &Shared) {
    let mut devices = Devices::default();
    for node in nodes.values() {
        match node.class.as_str() {
            "Audio/Sink" => devices.sinks.push(node.device.clone()),
            _ => devices.sources.push(node.device.clone()),
        }
    }
    devices.sources.sort_by(|a, b| a.description.cmp(&b.description));
    devices.sinks.sort_by(|a, b| a.description.cmp(&b.description));
    *shared.devices.lock().unwrap() = devices;
}
