//! The audio itself: every strip's voice tools and plugins, the ring buffers between strips and buses, and each
//! bus's mix, ducking, push to talk, EQ, limiter and recording. PipeWire's stream callbacks (channels.rs) call
//! `capture` and `playback`; nothing here talks to PipeWire.

use super::{Command, Shared, record_peak};
use crate::dsp::{CompParams, Voice, db_to_lin, sample_rate};
use crate::plugins::{self, Chain, Slot, Target};
use crate::recorder::{Format, Recorder};
use crate::settings::{MAX_BUSES, MAX_STRIPS, Settings};
use pipewire as pw;
use std::collections::HashMap;
use std::sync::Arc;
use std::sync::atomic::Ordering;

const RING: usize = 16_384;

pub(super) const STRIDE: usize = 2 * std::mem::size_of::<f32>();

/// How far Dim turns an output down.
pub const DIM_DB: f32 = -20.0;

/// Per-sample step toward a new gain, about 10 ms to settle, so faders and mutes don't click.
fn smoothing() -> f32 {
    1.0 - (-1.0 / (0.01 * sample_rate())).exp()
}

struct Ring {
    frames: Vec<[f32; 2]>,
    write: u64,
}

impl Ring {
    fn push(&mut self, frame: [f32; 2]) {
        self.frames[(self.write % RING as u64) as usize] = frame;
        self.write += 1;
    }

    fn get(&self, pos: u64) -> [f32; 2] {
        self.frames[(pos % RING as u64) as usize]
    }
}

/// How long the ducking stays down after the mic goes quiet.
const DUCK_HOLD_SECONDS: f32 = 0.8;

struct StripState {
    voice: Voice,
    /// Frames left before this mic strip stops ducking Apps and Media.
    duck_hold: u32,
    ring: Ring,
    /// The same audio before the pitch shifter, for A buses set to hear the natural voice.
    dry_ring: Ring,
    gain: f32,
    plugins: PluginSeat,
}

/// The plugin chain of one strip or output, and what has been asked of the plugin thread. In Vox the chain
/// is always empty (plugins_off.rs).
#[derive(Default)]
struct PluginSeat {
    chain: Chain,
    /// The plugins (by URI, in order) of the build that is under way, if any.
    pending: Option<Vec<String>>,
}

impl PluginSeat {
    /// Make the chain follow the settings: new control values at once, a new build if the plugins changed.
    fn follow(&mut self, target: Target, slots: &[Slot], sender: &pw::channel::Sender<Command>) {
        if self.chain.matches(slots) {
            self.chain.apply(slots);
            self.pending = None;
            return;
        }
        let wanted: Vec<String> = slots.iter().map(|s| s.uri.clone()).collect();
        if self.pending.as_ref() == Some(&wanted) || plugins::host().safe_mode() {
            return;
        }
        self.pending = Some(wanted);
        let sender = sender.clone();
        plugins::host().build(slots.to_vec(), Box::new(move |chain| {
            let _ = sender.send(Command::Chain(target, chain));
        }));
    }

    /// A finished build arrived. It is used if it is still what the settings ask for.
    fn install(&mut self, chain: Chain, slots: &[Slot]) {
        if chain.matches(slots) {
            let old = std::mem::replace(&mut self.chain, chain);
            self.chain.apply(slots);
            self.pending = None;
            plugins::host().discard(old);
        } else {
            plugins::host().discard(chain);
        }
    }
}

struct BusState {
    /// How far this bus has read into each strip's ring.
    cursors: [u64; MAX_STRIPS],
    /// Push-to-talk gate per strip (1 open, 0 shut), eased over each cycle so the key doesn't click.
    ptt_gate: [f32; MAX_STRIPS],
    /// Ducking gain per strip (1 = not ducked), eased per sample: down fast, back up slowly.
    duck_gain: [f32; MAX_STRIPS],
    /// The output's parametric EQ, after the mix and before the fader and limiter.
    eq: crate::peq::Peq,
    /// The limiter's current gain (1 = not limiting).
    limit: f32,
    gain: f32,
    plugins: PluginSeat,
}

impl StripState {
    fn fresh() -> Self {
        Self {
            voice: Voice::default(),
            duck_hold: 0,
            ring: Ring { frames: vec![[0.0; 2]; RING], write: 0 },
            dry_ring: Ring { frames: vec![[0.0; 2]; RING], write: 0 },
            gain: 0.0,
            plugins: PluginSeat::default(),
        }
    }
}

impl BusState {
    fn fresh() -> Self {
        Self {
            cursors: [0; MAX_STRIPS],
            ptt_gate: [1.0; MAX_STRIPS],
            duck_gain: [1.0; MAX_STRIPS],
            eq: Default::default(),
            limit: 1.0,
            gain: 0.0,
            plugins: PluginSeat::default(),
        }
    }

    /// A new strip took slot `i`: read it from its start.
    fn forget(&mut self, i: usize) {
        self.cursors[i] = 0;
        self.ptt_gate[i] = 1.0;
        self.duck_gain[i] = 1.0;
    }
}

pub(super) struct Mixer {
    pub(super) settings: Settings,
    strips: Vec<StripState>,
    buses: Vec<BusState>,
    scratch: Vec<[f32; 2]>,
    /// One cycle of a strip's audio while it goes through the voice processing.
    block: Vec<[f32; 2]>,
    /// The same cycle before pitch shifting.
    dry: Vec<[f32; 2]>,
    shared: Arc<Shared>,
    recorders: Vec<Option<Recorder>>,
}

impl Mixer {
    /// Start or stop writing one output to a file, and tell the UI where it went.
    pub(super) fn set_recording(&mut self, bus: usize, on: bool) {
        if bus >= self.buses.len() || bus >= self.settings.buses.len() {
            return;
        }
        let status = if on && self.recorders[bus].is_none() {
            match Recorder::start(&self.settings.prefs.record_dir, &self.settings.buses[bus].label, sample_rate() as u32, Format::parse(&self.settings.record_format)) {
                Ok(rec) => {
                    let path = rec.path.display().to_string();
                    self.recorders[bus] = Some(rec);
                    path
                }
                Err(e) => format!("!{e}"),
            }
        } else if !on {
            self.recorders[bus].take().map(|r| r.finish());
            String::new()
        } else {
            return;
        };
        self.shared.recording.lock().unwrap()[bus] = status;
    }

    pub(super) fn new(shared: Arc<Shared>) -> Self {
        let settings = Settings::default();
        Self {
            strips: settings.strips.iter().map(|_| StripState::fresh()).collect(),
            buses: settings.buses.iter().map(|_| BusState::fresh()).collect(),
            recorders: settings.buses.iter().map(|_| None).collect(),
            settings,
            scratch: Vec::new(),
            block: Vec::new(),
            dry: Vec::new(),
            shared,
        }
    }

    /// Size the per-channel state to new settings. A slot that now holds a different channel (one was added
    /// or removed before it) starts fresh, so no audio, ducking or plugins carry over from whoever was there.
    /// Recordings follow their output by label, wherever it now sits.
    fn fit(&mut self, new: &Settings) {
        let old = &self.settings;
        let strip_id = |s: &crate::settings::Strip| (s.virtual_input, s.label.clone());
        for i in 0..new.strips.len().min(self.strips.len()) {
            if old.strips.get(i).map(strip_id) != Some(strip_id(&new.strips[i])) {
                let gone = std::mem::replace(&mut self.strips[i], StripState::fresh());
                plugins::host().discard(gone.plugins.chain);
                for bus in self.buses.iter_mut() {
                    bus.forget(i);
                }
            }
        }
        for gone in self.strips.drain(new.strips.len().min(MAX_STRIPS).min(self.strips.len())..) {
            plugins::host().discard(gone.plugins.chain);
        }
        while self.strips.len() < new.strips.len().min(MAX_STRIPS) {
            let i = self.strips.len();
            self.strips.push(StripState::fresh());
            self.buses.iter_mut().for_each(|bus| bus.forget(i));
        }
        for i in 0..new.buses.len().min(self.buses.len()) {
            if old.buses.get(i).map(|b| &b.label) != Some(&new.buses[i].label) {
                let gone = std::mem::replace(&mut self.buses[i], BusState::fresh());
                plugins::host().discard(gone.plugins.chain);
            }
        }
        for gone in self.buses.drain(new.buses.len().min(MAX_BUSES).min(self.buses.len())..) {
            plugins::host().discard(gone.plugins.chain);
        }
        while self.buses.len() < new.buses.len().min(MAX_BUSES) {
            self.buses.push(BusState::fresh());
        }
        // Recordings move with their output; one whose output is gone is finished.
        let mut by_label: HashMap<String, (Recorder, String)> = HashMap::new();
        let status = std::mem::take(&mut *self.shared.recording.lock().unwrap());
        for (i, rec) in std::mem::take(&mut self.recorders).into_iter().enumerate() {
            if let (Some(rec), Some(bus)) = (rec, old.buses.get(i)) {
                by_label.insert(bus.label.clone(), (rec, status.get(i).cloned().unwrap_or_default()));
            }
        }
        let mut recorders = Vec::new();
        let mut shown = Vec::new();
        for bus in new.buses.iter().take(self.buses.len()) {
            match by_label.remove(&bus.label) {
                Some((rec, path)) => {
                    recorders.push(Some(rec));
                    shown.push(path);
                }
                None => {
                    recorders.push(None);
                    shown.push(String::new());
                }
            }
        }
        for (rec, _) in by_label.into_values() {
            rec.finish();
        }
        self.recorders = recorders;
        *self.shared.recording.lock().unwrap() = shown;
    }

    pub(super) fn capture(&mut self, index: usize, bytes: &[u8]) {
        if index >= self.strips.len() || index >= self.settings.strips.len() {
            return;
        }
        let strip = &self.settings.strips[index];
        let target = if strip.mute { 0.0 } else { db_to_lin(strip.gain_db) };
        let gate = strip.gate_on.then(|| db_to_lin(strip.gate_threshold_db));
        let state = &mut self.strips[index];
        let step = smoothing();
        let mut peak = [0f32; 2];
        self.block.clear();
        for frame in bytes.chunks_exact(STRIDE) {
            let input = [read_f32(&frame[0..4]), read_f32(&frame[4..8])];
            self.block.push(state.voice.process(input, gate));
        }
        if strip.fx_on {
            state.plugins.chain.process(&mut self.block);
        }
        self.dry.clear();
        self.dry.extend_from_slice(&self.block);
        // Nobody hears a muted strip or one routed nowhere, so don't run the pitch shifter for it.
        let heard = strip.routes.iter().any(|&r| r) && (!strip.mute || state.gain > 1e-3);
        if heard {
            state.voice.shift(&mut self.block);
        } else {
            state.voice.park();
        }
        for (voiced, natural) in self.block.iter().zip(&self.dry) {
            state.gain += (target - state.gain) * step;
            let out = [voiced[0] * state.gain, voiced[1] * state.gain];
            peak[0] = peak[0].max(out[0].abs());
            peak[1] = peak[1].max(out[1].abs());
            state.ring.push(out);
            state.dry_ring.push([natural[0] * state.gain, natural[1] * state.gain]);
        }
        for ch in 0..2 {
            record_peak(&self.shared.strip_peaks[index][ch], peak[ch]);
        }
        record_peak(&self.shared.strip_reduction[index], state.voice.comp_reduction_db().max(0.0));
        // Auto-duck trigger: a mic strip that is talking keeps Apps and Media ducked for a moment.
        let config = &self.settings.strips[index];
        if config.duck_on && !config.virtual_input {
            let talking = peak[0].max(peak[1]) > db_to_lin(config.duck_threshold_db);
            state.duck_hold = if talking {
                (DUCK_HOLD_SECONDS * sample_rate()) as u32
            } else {
                state.duck_hold.saturating_sub(self.block.len() as u32)
            };
        } else {
            state.duck_hold = 0;
        }
    }

    pub(super) fn playback(&mut self, index: usize, out: &mut [u8]) {
        let n = out.len() / STRIDE;
        if n > 0 {
            self.shared.cycle.store(n as u32, Ordering::Relaxed);
        }
        if index >= self.buses.len() || index >= self.settings.buses.len() {
            out.fill(0);
            return;
        }
        self.scratch.clear();
        self.scratch.resize(n, [0.0; 2]);
        // The A buses are what you listen on: a soloed strip silences the others there (not on the mics).
        let listening = !self.settings.buses[index].virtual_output;
        // Push to talk shuts the mic strips (not Apps or Media) out of the B mics until the key is held.
        let ptt_shut = !listening && self.settings.ptt_enabled && !self.shared.ptt_held.load(Ordering::Relaxed);
        let solo_active = listening && self.settings.strips.iter().any(|s| s.solo);
        // The deepest duck any talking mic asks for on this bus (1.0 = none).
        let duck_target = self
            .strips
            .iter()
            .zip(&self.settings.strips)
            .filter(|(state, c)| c.duck_on && !c.virtual_input && state.duck_hold > 0 && if listening { c.duck_a } else { c.duck_b })
            .map(|(_, c)| db_to_lin(c.duck_db))
            .fold(1.0f32, f32::min);
        let attack = 1.0 - (-1.0 / (0.02 * sample_rate())).exp();
        let recover = 1.0 - (-1.0 / (0.4 * sample_rate())).exp();
        for (s, strip) in self.strips.iter().enumerate() {
            let Some(config) = self.settings.strips.get(s) else { continue };
            if !config.routes.get(index).copied().unwrap_or(false) || (solo_active && !config.solo) {
                continue;
            }
            let ring = if listening && config.a_hears_dry { &strip.dry_ring } else { &strip.ring };
            let bus_state = &mut self.buses[index];
            let cursor = &mut bus_state.cursors[s];
            let write = strip.ring.write;
            // A strip that started over (it was just added) is behind where this bus last read.
            if *cursor > write {
                *cursor = write.saturating_sub(n as u64);
            }
            // Fallen too far behind (route just turned on, or clocks drifted): skip to near live.
            if write - *cursor > (3 * n).min(RING - n) as u64 {
                *cursor = write.saturating_sub(n as u64);
            }
            // Not enough new audio yet this cycle: leave this strip out rather than repeat old audio.
            if write - *cursor < n as u64 {
                continue;
            }
            let from = bus_state.ptt_gate[s];
            let to = if ptt_shut && !config.virtual_input { 0.0 } else { 1.0 };
            bus_state.ptt_gate[s] = to;
            let duck_to = if config.virtual_input { duck_target } else { 1.0 };
            let mut duck = bus_state.duck_gain[s];
            for (k, mixed) in self.scratch.iter_mut().enumerate() {
                let frame = ring.get(*cursor + k as u64);
                let ptt = if from == to { to } else { from + (to - from) * (k + 1) as f32 / n as f32 };
                duck += (duck_to - duck) * if duck_to < duck { attack } else { recover };
                let gate = ptt * duck;
                mixed[0] += frame[0] * gate;
                mixed[1] += frame[1] * gate;
            }
            bus_state.duck_gain[s] = duck;
            *cursor += n as u64;
        }

        let bus = &self.settings.buses[index];
        let target = if bus.mute { 0.0 } else { db_to_lin(bus.gain_db + if bus.dim { DIM_DB } else { 0.0 }) };
        let mono = bus.mono;
        let state = &mut self.buses[index];
        let step = smoothing();
        let mut peak = [0f32; 2];
        let ceiling = bus.limiter_on.then(|| db_to_lin(bus.limiter_db));
        let release = 1.0 - (-1.0 / (0.15 * sample_rate())).exp();
        if ceiling.is_none() {
            state.limit = 1.0;
        }
        let mut deepest = 1.0f32;
        if bus.fx_on {
            state.plugins.chain.process(&mut self.scratch);
        }
        if state.eq.is_on() {
            for frame in self.scratch.iter_mut() {
                *frame = state.eq.process(*frame);
            }
        }
        for (frame, bytes) in self.scratch.iter().zip(out.chunks_exact_mut(STRIDE)) {
            state.gain += (target - state.gain) * step;
            let (fl, fr) = if mono { let m = (frame[0] + frame[1]) * 0.5; (m, m) } else { (frame[0], frame[1]) };
            let mut l = fl * state.gain;
            let mut r = fr * state.gain;
            if let Some(ceiling) = ceiling {
                // Brickwall: turn down at once for a peak above the ceiling, ease back up afterwards.
                let needed = (ceiling / l.abs().max(r.abs()).max(1e-9)).min(1.0);
                state.limit = needed.min(state.limit + (1.0 - state.limit) * release);
                l *= state.limit;
                r *= state.limit;
                deepest = deepest.min(state.limit);
            }
            peak[0] = peak[0].max(l.abs());
            peak[1] = peak[1].max(r.abs());
            bytes[0..4].copy_from_slice(&l.to_le_bytes());
            bytes[4..8].copy_from_slice(&r.to_le_bytes());
        }
        if let Some(Some(rec)) = self.recorders.get(index) {
            self.scratch.clear();
            self.scratch.extend(out.chunks_exact(STRIDE).map(|b| [read_f32(&b[0..4]), read_f32(&b[4..8])]));
            rec.push(&self.scratch);
        }
        for ch in 0..2 {
            record_peak(&self.shared.bus_peaks[index][ch], peak[ch]);
        }
        record_peak(&self.shared.bus_reduction[index], -20.0 * deepest.log10());
    }
}

fn read_f32(bytes: &[u8]) -> f32 {
    f32::from_le_bytes([bytes[0], bytes[1], bytes[2], bytes[3]])
}

impl Mixer {
    /// Take new settings: size the channel state to them, configure every strip's voice tools and every
    /// output's EQ, and have the plugin chains follow. Returns the settings that were in use before.
    pub(super) fn take(&mut self, new: Settings, sender: &pw::channel::Sender<Command>) -> Settings {
        self.fit(&new);
        for (i, (state, strip)) in self.strips.iter_mut().zip(&new.strips).enumerate() {
            state.plugins.follow(Target::Strip(i), &strip.plugins, sender);
        }
        for (i, (state, bus)) in self.buses.iter_mut().zip(&new.buses).enumerate() {
            state.plugins.follow(Target::Bus(i), &bus.plugins, sender);
        }
        for (state, strip) in self.strips.iter_mut().zip(&new.strips) {
            state.voice.configure(strip.bass_db, strip.brightness_db, strip.pitch_semitones);
            state.voice.set_eq(strip.eq_on, &strip.eq, strip.eq_gain_db);
            state.voice.set_comp(strip.comp_on.then(|| CompParams {
                threshold_db: strip.comp_threshold_db,
                ratio: strip.comp_ratio,
                attack_ms: strip.comp_attack_ms,
                release_ms: strip.comp_release_ms,
                makeup_db: strip.comp_makeup_db,
            }));
        }
        for (state, bus) in self.buses.iter_mut().zip(&new.buses) {
            state.eq.set(bus.eq_on, &bus.eq, bus.eq_gain_db);
        }
        std::mem::replace(&mut self.settings, new)
    }

    /// A plugin chain the plugin thread finished. One built for a channel that has since been removed is thrown away.
    pub(super) fn install_chain(&mut self, target: Target, chain: Chain) {
        let seat = match target {
            Target::Strip(i) => self.strips.get_mut(i).zip(self.settings.strips.get(i)).map(|(st, c)| (&mut st.plugins, &c.plugins)),
            Target::Bus(i) => self.buses.get_mut(i).zip(self.settings.buses.get(i)).map(|(st, c)| (&mut st.plugins, &c.plugins)),
        };
        match seat {
            Some((seat, slots)) => seat.install(chain, slots),
            None => plugins::host().discard(chain),
        }
    }

    /// Plugins were switched back on after a crash: load what the settings ask for.
    pub(super) fn reload_plugins(&mut self, sender: &pw::channel::Sender<Command>) {
        for (i, (state, strip)) in self.strips.iter_mut().zip(&self.settings.strips).enumerate() {
            state.plugins.follow(Target::Strip(i), &strip.plugins, sender);
        }
        for (i, (state, bus)) in self.buses.iter_mut().zip(&self.settings.buses).enumerate() {
            state.plugins.follow(Target::Bus(i), &bus.plugins, sender);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Feed a steady tone through strip 0 the way PipeWire does (256-frame cycles) with pitch on:
    /// every cycle must add exactly one cycle of audio to the strip's ring (so the buses never
    /// starve), and after the shifter's start-up delay the strip must be playing the tone.
    #[test]
    fn strip_with_pitch_keeps_a_steady_supply_of_sound() {
        let mut mixer = Mixer::new(Arc::new(Shared::new()));
        mixer.settings = Settings::default();
        mixer.strips[0].voice.configure(0.0, 0.0, 3.5);
        let mut loud_cycles = 0;
        for cycle in 0..400 {
            let mut bytes = Vec::new();
            for n in 0..256 {
                let t = (cycle * 256 + n) as f32 / sample_rate();
                let x = 0.4 * (2.0 * std::f32::consts::PI * 180.0 * t).sin();
                bytes.extend_from_slice(&x.to_le_bytes());
                bytes.extend_from_slice(&x.to_le_bytes());
            }
            let before = mixer.strips[0].ring.write;
            mixer.capture(0, &bytes);
            assert_eq!(mixer.strips[0].ring.write - before, 256, "cycle {cycle} didn't supply a full cycle of audio");
            let ring = &mixer.strips[0].ring;
            let last: f32 = (0..256).map(|k| ring.get(ring.write - 256 + k)[0].abs()).fold(0.0, f32::max);
            if cycle > 100 && last > 0.05 {
                loud_cycles += 1;
            }
        }
        assert_eq!(loud_cycles, 299, "the shifted tone dropped out in {} cycles", 299 - loud_cycles);
    }

    fn tone_cycle(cycle: usize) -> Vec<u8> {
        let mut bytes = Vec::new();
        for n in 0..256 {
            let t = (cycle * 256 + n) as f32 / sample_rate();
            let x = 0.4 * (2.0 * std::f32::consts::PI * 180.0 * t).sin();
            bytes.extend_from_slice(&x.to_le_bytes());
            bytes.extend_from_slice(&x.to_le_bytes());
        }
        bytes
    }

    fn loudest(out: &[u8]) -> f32 {
        out.chunks_exact(4).map(|b| read_f32(b).abs()).fold(0.0, f32::max)
    }

    // Vox and Vox Pro start with different layouts (edition.rs), so the tests find channels by label.
    fn strip_at(s: &Settings, label: &str) -> usize {
        s.strips.iter().position(|x| x.label == label).expect(label)
    }

    fn bus_at(s: &Settings, label: &str) -> usize {
        s.buses.iter().position(|x| x.label == label).expect(label)
    }

    /// Routes to these outputs only.
    fn to(s: &Settings, labels: &[&str]) -> Vec<bool> {
        s.buses.iter().map(|b| labels.contains(&b.label.as_str())).collect()
    }

    /// With "A hears dry" on, the A bus plays the voice at once while the B mic still waits for the pitched one.
    #[test]
    fn a_bus_can_hear_the_voice_without_the_pitch_delay() {
        let mut mixer = Mixer::new(Arc::new(Shared::new()));
        mixer.settings = Settings::default();
        let b1 = bus_at(&mixer.settings, "B1");
        mixer.settings.strips[0].routes = to(&mixer.settings, &["A1", "B1"]);
        mixer.settings.strips[0].a_hears_dry = true;
        mixer.strips[0].voice.configure(0.0, 0.0, 3.5);
        let (mut a_first, mut b_first) = (0.0f32, 0.0f32);
        for cycle in 0..4 {
            mixer.capture(0, &tone_cycle(cycle));
            let (mut a, mut b) = (vec![0u8; 256 * STRIDE], vec![0u8; 256 * STRIDE]);
            mixer.playback(0, &mut a);
            mixer.playback(b1, &mut b);
            if cycle == 3 {
                (a_first, b_first) = (loudest(&a), loudest(&b));
            }
        }
        assert!(a_first > 0.1, "A should hear the natural voice straight away, got {a_first}");
        assert!(b_first < 1e-4, "B should still be waiting for the pitched voice, got {b_first}");
    }

    /// Solo silences the other strips on the A buses only.
    #[test]
    fn solo_only_changes_what_the_a_buses_play() {
        let mut mixer = Mixer::new(Arc::new(Shared::new()));
        mixer.settings = Settings::default();
        let b1 = bus_at(&mixer.settings, "B1");
        for s in 0..2 {
            mixer.settings.strips[s].routes = to(&mixer.settings, &["A1", "B1"]);
        }
        mixer.settings.strips[1].solo = true;
        for cycle in 0..3 {
            mixer.capture(0, &tone_cycle(cycle)); // strip 0 plays, strip 1 stays silent
            let (mut a, mut b) = (vec![0u8; 256 * STRIDE], vec![0u8; 256 * STRIDE]);
            mixer.playback(0, &mut a);
            mixer.playback(b1, &mut b);
            if cycle == 2 {
                assert!(loudest(&a) < 1e-4, "A should only play the soloed (silent) strip");
                assert!(loudest(&b) > 0.1, "B should be unaffected by the solo");
            }
        }
    }

    /// Push to talk shuts the mic strips out of the B mics until the key is held; Apps and the A buses are untouched.
    #[test]
    fn push_to_talk_gates_only_the_mic_strips_on_the_b_mics() {
        let shared = Arc::new(Shared::new());
        let mut mixer = Mixer::new(shared.clone());
        mixer.settings = Settings::default();
        let b1 = bus_at(&mixer.settings, "B1");
        mixer.settings.ptt_enabled = true;
        mixer.settings.strips[0].routes = to(&mixer.settings, &["A1", "B1"]);
        let play = |mixer: &mut Mixer, cycle: usize| {
            mixer.capture(0, &tone_cycle(cycle));
            let (mut a, mut b) = (vec![0u8; 256 * STRIDE], vec![0u8; 256 * STRIDE]);
            mixer.playback(0, &mut a);
            mixer.playback(b1, &mut b);
            (loudest(&a), loudest(&b))
        };
        play(&mut mixer, 0); // the first cycles ease the gains in
        play(&mut mixer, 1);
        let (a, b) = play(&mut mixer, 2);
        assert!(a > 0.1 && b < 1e-4, "key up: you hear yourself on A (got {a}), the mic is shut (got {b})");
        shared.ptt_held.store(true, Ordering::Relaxed);
        let (_, b) = (play(&mut mixer, 3), play(&mut mixer, 4)).1;
        assert!(b > 0.1, "key down: the mic opens, got {b}");
        shared.ptt_held.store(false, Ordering::Relaxed);
        let (_, b) = (play(&mut mixer, 5), play(&mut mixer, 6)).1;
        assert!(b < 1e-4, "key up again: the mic shuts, got {b}");
    }

    /// Talking into a ducking mic pulls Apps down on the B mics (not the A buses unless asked), holds it a
    /// moment after you stop, then lets it come back.
    #[test]
    fn talking_ducks_apps_then_it_recovers() {
        let mut mixer = Mixer::new(Arc::new(Shared::new()));
        mixer.settings = Settings::default();
        let b1 = bus_at(&mixer.settings, "B1");
        mixer.settings.strips[0].duck_on = true; // -10 dB when louder than -40 dB
        let apps = strip_at(&mixer.settings, "Apps");
        mixer.settings.strips[0].routes = to(&mixer.settings, &[]); // the mic only triggers, so the levels below are Apps alone
        mixer.settings.strips[apps].routes = to(&mixer.settings, &["A1", "B1"]);
        let silence = vec![0u8; 256 * STRIDE];
        let run = |mixer: &mut Mixer, cycle: usize, talking: bool| {
            mixer.capture(0, &if talking { tone_cycle(cycle) } else { silence.clone() });
            mixer.capture(apps, &tone_cycle(cycle));
            let (mut a, mut b) = (vec![0u8; 256 * STRIDE], vec![0u8; 256 * STRIDE]);
            mixer.playback(0, &mut a);
            mixer.playback(b1, &mut b);
            (loudest(&a), loudest(&b))
        };
        let mut cycle = 0;
        let mut last = (0.0, 0.0);
        for _ in 0..40 {
            last = run(&mut mixer, cycle, false);
            cycle += 1;
        }
        let (a_open, b_open) = last;
        assert!(a_open > 0.3 && b_open > 0.3, "Apps should be at full level before anyone talks");
        for _ in 0..40 {
            last = run(&mut mixer, cycle, true);
            cycle += 1;
        }
        let ratio = last.1 / b_open;
        assert!((0.25..0.4).contains(&ratio), "B should be about 10 dB down (x0.316) while talking, got x{ratio}");
        assert!(last.0 / a_open > 0.95, "A is not ducked unless asked");
        for _ in 0..20 {
            last = run(&mut mixer, cycle, false); // 0.1 s after the last word: still held down
            cycle += 1;
        }
        assert!(last.1 / b_open < 0.45, "the duck holds for a moment after you stop");
        for _ in 0..500 {
            last = run(&mut mixer, cycle, false);
            cycle += 1;
        }
        assert!(last.1 / b_open > 0.95, "Apps comes back after the hold, got x{}", last.1 / b_open);
    }

    /// Mono gives both ears (L + R) / 2; Dim turns the output down by DIM_DB without touching the fader.
    #[test]
    fn mono_and_dim_on_an_output() {
        let mut mixer = Mixer::new(Arc::new(Shared::new()));
        mixer.settings = Settings::default();
        let apps = mixer.settings.strips.iter().position(|s| s.virtual_input).unwrap();
        let mut routes = vec![false; mixer.settings.buses.len()];
        routes[0] = true;
        mixer.settings.strips[apps].routes = routes;
        let left_only = |cycle: usize| -> Vec<u8> {
            let mut bytes = tone_cycle(cycle);
            for frame in bytes.chunks_exact_mut(STRIDE) {
                frame[4..8].copy_from_slice(&0f32.to_le_bytes());
            }
            bytes
        };
        let side = |out: &[u8], ch: usize| out.chunks_exact(STRIDE).map(|f| read_f32(&f[ch * 4..ch * 4 + 4]).abs()).fold(0.0, f32::max);
        let mut a = vec![0u8; 256 * STRIDE];
        for cycle in 0..20 {
            mixer.capture(apps, &left_only(cycle));
            mixer.playback(0, &mut a);
        }
        let (l, r) = (side(&a, 0), side(&a, 1));
        assert!(l > 0.3 && r < 1e-4, "stereo keeps the sides apart, got {l} / {r}");
        mixer.settings.buses[0].mono = true;
        for cycle in 20..40 {
            mixer.capture(apps, &left_only(cycle));
            mixer.playback(0, &mut a);
        }
        let (ml, mr) = (side(&a, 0), side(&a, 1));
        assert!((ml - mr).abs() < 1e-5 && (ml - l / 2.0).abs() < 0.02, "mono: both sides half of left, got {ml} / {mr}");
        mixer.settings.buses[0].dim = true;
        for cycle in 40..200 {
            mixer.capture(apps, &left_only(cycle));
            mixer.playback(0, &mut a);
        }
        let dimmed = side(&a, 0);
        assert!((dimmed / ml - db_to_lin(DIM_DB)).abs() < 0.01, "dim: x{} expected x{}", dimmed / ml, db_to_lin(DIM_DB));
    }

    /// The limiter keeps an output under its ceiling no matter how hot the strips are.
    #[test]
    fn the_limiter_holds_a_bus_under_its_ceiling() {
        let mut mixer = Mixer::new(Arc::new(Shared::new()));
        mixer.settings = Settings::default();
        mixer.settings.strips[0].routes = to(&mixer.settings, &["A1"]);
        mixer.settings.strips[0].gain_db = 12.0;
        let mut last = 0.0;
        for cycle in 0..6 {
            mixer.capture(0, &tone_cycle(cycle));
            let mut a = vec![0u8; 256 * STRIDE];
            mixer.playback(0, &mut a);
            last = loudest(&a);
            if cycle == 1 {
                assert!(last > 0.5, "without a limiter the hot strip is loud, got {last}");
                mixer.settings.buses[0].limiter_on = true;
                mixer.settings.buses[0].limiter_db = -12.0;
            }
        }
        assert!(last <= db_to_lin(-12.0) + 1e-4, "limited peak should stay under -12 dB, got {last}");
    }


    #[test]
    fn removing_a_channel_in_the_middle_keeps_the_others_playing() {
        let mut mixer = Mixer::new(Arc::new(Shared::new()));
        let media = strip_at(&mixer.settings, "Media");
        let (strips, buses) = (mixer.settings.strips.len(), mixer.settings.buses.len());
        mixer.settings.strips[media].routes = to(&mixer.settings, &["A1"]);
        let mut a = vec![0u8; 256 * STRIDE];
        for cycle in 0..20 {
            mixer.capture(media, &tone_cycle(cycle));
            mixer.playback(0, &mut a);
        }
        assert!(loudest(&a) > 0.1);
        // Input 2 goes, so Media moves up one slot; A2 goes too, so every output after it moves up.
        let mut next = mixer.settings.clone();
        next.strips.remove(1);
        next.buses.remove(1);
        next.strips.iter_mut().for_each(|s| { s.routes.remove(1); });
        mixer.fit(&next);
        mixer.settings = next;
        assert_eq!((mixer.strips.len(), mixer.buses.len(), mixer.recorders.len()), (strips - 1, buses - 1, buses - 1));
        mixer.playback(buses - 1, &mut a); // that output slot is gone, and nothing may panic
        for cycle in 20..40 {
            mixer.capture(media - 1, &tone_cycle(cycle));
            mixer.playback(0, &mut a);
        }
        assert!(loudest(&a) > 0.1, "Media still reaches A1 from its new slot");
        mixer.capture(strips + 5, &tone_cycle(0)); // a strip slot that doesn't exist: ignored
        let mut gone = vec![1u8; 256 * STRIDE];
        mixer.playback(MAX_BUSES + 1, &mut gone);
        assert!(gone.iter().all(|&b| b == 0));
    }

}
