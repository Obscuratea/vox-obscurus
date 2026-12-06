//! Other programs' audio: which programs play into our devices or record our virtual mics, muting them, and
//! moving a program's playback onto one of our strips (and back).

use super::{Engine, OWN_PREFIX, Shared, is_device};
use pipewire as pw;
use pw::spa;
use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Weak;

/// A program's playback or recording stream, so the UI can list who is using Apps, Media, B1 and B2.
struct AppStream {
    name: String,
    /// file:// URL of the program's icon in the user's icon theme; empty when none was found.
    icon: String,
    /// True for a recording stream (reads a B mic), false for a playback stream.
    capture: bool,
    /// Part of a device rather than a program: a sound card's channel outputs, a loopback. PipeWire builds these
    /// as streams too; they carry node.link-group (a program's stream never does).
    device: bool,
    muted: bool,
    node: pw::node::Node,
    _listener: pw::node::NodeListener,
}

/// What we know about other programs' streams.
#[derive(Default)]
pub(super) struct Apps {
    streams: RefCell<HashMap<u32, AppStream>>,
    /// Every link in the graph: link id -> (output node, input node). Tells which device a stream plays to.
    routes: RefCell<HashMap<u32, (u32, u32)>>,
    /// PipeWire's "default" metadata, where a stream's `target.object` says which device it should play to.
    metadata: RefCell<Option<pw::metadata::Metadata>>,
    /// Programs the user dragged onto a strip, by name -> device. A program opens a new stream for every song or
    /// video, so the move has to be re-applied to each new stream or it falls back to the default output
    /// (WirePlumber doesn't remember it for new streams). Kept in `routes_file`, so the moves are still made
    /// after Vox restarts, including for streams that started while it was closed.
    pins: RefCell<HashMap<String, String>>,
    routes_file: Option<std::path::PathBuf>,
}

const PROP_MUTE: u32 = 0x10004;

impl Apps {
    /// Start with the moves saved in `file` (none if it's missing or unreadable).
    pub(super) fn with_routes_file(file: Option<std::path::PathBuf>) -> Self {
        let pins = file
            .as_ref()
            .and_then(|f| std::fs::read_to_string(f).ok())
            .and_then(|json| serde_json::from_str(&json).ok())
            .unwrap_or_default();
        Apps { pins: RefCell::new(pins), routes_file: file, ..Default::default() }
    }

    /// The device a program was moved to, if it was.
    pub(super) fn pinned(&self, name: &str) -> Option<String> {
        self.pins.borrow().get(name).cloned()
    }

    fn remember(&self, name: String, device: String) {
        self.pins.borrow_mut().insert(name, device);
        self.save_routes();
    }

    fn forget(&self, name: &str) {
        if self.pins.borrow_mut().remove(name).is_some() {
            self.save_routes();
        }
    }

    /// Write the moves next to settings.json (through a temporary file, like the settings).
    fn save_routes(&self) {
        let Some(file) = &self.routes_file else { return };
        let Ok(json) = serde_json::to_string_pretty(&*self.pins.borrow()) else { return };
        if let Some(dir) = file.parent() {
            let _ = std::fs::create_dir_all(dir);
        }
        let tmp = file.with_extension("json.tmp");
        if std::fs::write(&tmp, json).is_ok() {
            let _ = std::fs::rename(&tmp, file);
        }
    }
}

fn read_mute(pod: &spa::pod::Pod) -> Option<bool> {
    let (_, value) = spa::pod::deserialize::PodDeserializer::deserialize_any_from(pod.as_bytes()).ok()?;
    let spa::pod::Value::Object(object) = value else { return None };
    object.properties.iter().find(|p| p.key == PROP_MUTE).and_then(|p| match p.value {
        spa::pod::Value::Bool(muted) => Some(muted),
        _ => None,
    })
}

fn set_mute(stream: &AppStream, muted: bool) {
    let object = spa::pod::Object {
        type_: spa::utils::SpaTypes::ObjectParamProps.as_raw(),
        id: spa::param::ParamType::Props.as_raw(),
        properties: vec![spa::pod::Property::new(PROP_MUTE, spa::pod::Value::Bool(muted))],
    };
    let Ok((cursor, _)) = spa::pod::serialize::PodSerializer::serialize(
        std::io::Cursor::new(Vec::new()),
        &spa::pod::Value::Object(object),
    ) else {
        return;
    };
    if let Some(pod) = spa::pod::Pod::from_bytes(cursor.get_ref()) {
        stream.node.set_param(spa::param::ParamType::Props, 0, pod);
    }
}

impl Apps {
    /// Keep the "default" metadata, which moving a stream writes to.
    pub(super) fn set_metadata(&self, metadata: pw::metadata::Metadata) {
        *self.metadata.borrow_mut() = Some(metadata);
        // Streams listed before the metadata turned up couldn't be moved yet (at startup the order isn't fixed).
        let waiting: Vec<(u32, String)> = self
            .streams
            .borrow()
            .iter()
            .filter(|(_, s)| !s.capture)
            .filter_map(|(id, s)| self.pinned(&s.name).map(|device| (*id, device)))
            .collect();
        for (id, device) in waiting {
            self.set_target(id, Some(&device));
        }
    }

    /// A link appeared: it may connect a program to one of our devices.
    pub(super) fn add_link(&self, id: u32, output: u32, input: u32, shared: &Shared) {
        self.routes.borrow_mut().insert(id, (output, input));
        self.publish(shared);
    }

    /// A program's stream appeared: watch its icon and mute switch, and send it where the user pinned it.
    pub(super) fn add_stream(&self, engine: Weak<Engine>, global: &pw::registry::GlobalObject<&spa::utils::dict::DictRef>, name: &str, capture: bool) {
        let Some(props) = global.props else { return };
        let label = props.get("application.name").or_else(|| props.get("node.description")).unwrap_or(name);
        let Some(e) = engine.upgrade() else { return };
        let Ok(node) = e.registry.bind::<pw::node::Node, _>(global) else { return };
        let id = global.id;
        let listener = node
            .add_listener_local()
            // The registry's copy of the properties lacks the icon, so read it from the node itself.
            .info({
                let engine = engine.clone();
                move |info| {
                    let (Some(e), Some(props)) = (engine.upgrade(), info.props()) else { return };
                    let icon_name = props
                        .get("application.icon-name")
                        .or_else(|| props.get("application.icon_name"))
                        .or_else(|| props.get("application.process.binary"))
                        .unwrap_or_default()
                        .to_lowercase();
                    // Later updates can come without these properties; keep what we found.
                    if !icon_name.is_empty() {
                        e.apps.set_icon(id, crate::icons::lookup(&icon_name), &e.shared);
                    }
                }
            })
            .param(move |_, _, _, _, pod| {
                let (Some(e), Some(muted)) = (engine.upgrade(), pod.and_then(read_mute)) else { return };
                if let Some(stream) = e.apps.streams.borrow_mut().get_mut(&id) {
                    stream.muted = muted;
                }
                e.apps.publish(&e.shared);
            })
            .register();
        node.subscribe_params(&[spa::param::ParamType::Props]);
        let stream = AppStream {
            name: label.to_string(),
            icon: String::new(),
            capture,
            device: props.get("node.link-group").is_some(),
            muted: false,
            node,
            _listener: listener,
        };
        if !stream.capture
            && let Some(device) = self.pinned(&stream.name)
        {
            self.set_target(id, Some(&device));
        }
        self.streams.borrow_mut().insert(id, stream);
        self.publish(&e.shared);
    }

    fn set_icon(&self, id: u32, icon: String, shared: &Shared) {
        let changed = self.streams.borrow_mut().get_mut(&id).is_some_and(|stream| {
            let changed = stream.icon != icon;
            stream.icon = icon;
            changed
        });
        if changed {
            self.publish(shared);
        }
    }

    /// Something went away; if it was a stream or a link, the list changes.
    pub(super) fn remove(&self, id: u32, shared: &Shared) {
        let gone_stream = self.streams.borrow_mut().remove(&id).is_some();
        let gone_link = self.routes.borrow_mut().remove(&id).is_some();
        if gone_stream || gone_link {
            self.publish(shared);
        }
    }

    pub(super) fn mute(&self, id: u32, muted: bool) {
        if let Some(stream) = self.streams.borrow().get(&id) {
            set_mute(stream, muted);
        }
    }

    /// Send a program's playback to one of our devices (its node.name), and keep sending its new streams there.
    pub(super) fn move_to(&self, id: u32, device: String) {
        // WirePlumber moves the stream when its target.object changes (what Plasma's volume menu does too).
        let Some(name) = self.streams.borrow().get(&id).map(|s| s.name.clone()) else { return };
        self.set_target(id, Some(&device));
        self.remember(name, device);
    }

    /// Undo a move: forget our pin and the stream's target, so it plays where it would by itself.
    pub(super) fn send_back(&self, id: u32) {
        let Some(name) = self.streams.borrow().get(&id).map(|s| s.name.clone()) else { return };
        self.forget(&name);
        // Deleting target.object (rather than setting another) also makes WirePlumber forget any target
        // it saved for the stream; it then links the stream to its own target or the default device.
        self.set_target(id, None);
    }

    fn set_target(&self, id: u32, device: Option<&str>) {
        if let Some(metadata) = self.metadata.borrow().as_ref() {
            match device {
                Some(device) => metadata.set_property(id, "target.object", Some("Spa:String"), Some(device)),
                None => metadata.set_property(id, "target.object", None, None),
            }
        }
    }

    /// Work out which of our devices each program is wired to, and hand the list to the UI.
    fn publish(&self, shared: &Shared) {
        let own = shared.own_nodes.lock().unwrap().clone();
        // Our devices by the slug the UI knows them by ("apps", "b1").
        let targets: Vec<(&str, Option<u32>)> = own
            .iter()
            .filter(|(name, _)| is_device(name))
            .map(|(name, &id)| (&name[OWN_PREFIX.len() + 1..], Some(id)))
            .collect();
        let routes = self.routes.borrow();
        let mut list = Vec::new();
        for (&id, stream) in self.streams.borrow().iter() {
            let mut elsewhere = false;
            let mut placed = false;
            for &(output, input) in routes.values() {
                let (mine, other) = if stream.capture { (input, output) } else { (output, input) };
                if mine != id {
                    continue;
                }
                if let Some((label, _)) = targets.iter().find(|(_, node)| *node == Some(other)) {
                    list.push(serde_json::json!({ "id": id, "name": stream.name, "icon": stream.icon, "target": label, "muted": stream.muted, "device": stream.device }));
                    placed = true;
                    break;
                }
                // Playing somewhere that isn't one of ours (a program sent straight to hardware).
                if !stream.capture && !own.values().any(|&node| node == other) {
                    elsewhere = true;
                }
            }
            if elsewhere && !placed {
                list.push(serde_json::json!({ "id": id, "name": stream.name, "icon": stream.icon, "target": "other", "muted": stream.muted, "device": stream.device }));
            }
        }
        list.sort_by_key(|item| (item["name"].as_str().unwrap_or_default().to_lowercase(), item["id"].as_u64()));
        *shared.streams.lock().unwrap() = serde_json::Value::Array(list).to_string();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn temp_file(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("vox-routes-{}-{name}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        dir.join("app-routes.json")
    }

    #[test]
    fn program_moves_are_remembered_across_restarts() {
        let file = temp_file("remember");
        let apps = Apps::with_routes_file(Some(file.clone()));
        apps.remember("Firefox".into(), "vox_obscurus_media".into());
        apps.remember("Discord".into(), "vox_obscurus_chat".into());
        apps.forget("Discord");
        // A new Vox reading the same file: Firefox still goes to Media, Discord was sent back.
        let again = Apps::with_routes_file(Some(file));
        assert_eq!(again.pinned("Firefox").as_deref(), Some("vox_obscurus_media"));
        assert_eq!(again.pinned("Discord"), None);
    }

    #[test]
    fn a_missing_or_broken_routes_file_means_no_moves() {
        let file = temp_file("broken");
        assert_eq!(Apps::with_routes_file(Some(file.clone())).pinned("Firefox"), None);
        std::fs::create_dir_all(file.parent().unwrap()).unwrap();
        std::fs::write(&file, "{not json").unwrap();
        assert_eq!(Apps::with_routes_file(Some(file)).pinned("Firefox"), None);
    }
}
