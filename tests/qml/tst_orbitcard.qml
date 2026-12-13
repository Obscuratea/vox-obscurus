import QtQuick
import QtTest
import "../../qml"

Item {
    id: win; width: 360; height: 560
    QtObject {
        id: fakeApp
        property var cfg: fresh()
        function fresh() {
            return { strips: [
                { label: "Mic", gain_db: -1.5, gate_on: true, routes: [false, true] },
                { label: "Apps", virtual_input: true, gain_db: 0, routes: [true, false], plugins: [{ name: "x" }] }
            ], buses: [{ label: "A1", gain_db: -14, mono: false }, { label: "B1", virtual_output: true, gain_db: 0 }] };
        }
        property var sel: ({ kind: "strip", index: 0 })
        property var meters: ({ strips: [[0.5, 0.5], [0, 0]], buses: [[0, 0], [0, 0]] })
        property var hwIdx: [0]
        property var virtIdx: [1]
        property var aIdx: [0]
        property var bIdx: [1]
        property var streams: [{ name: "Firefox", target: "apps", muted: false }]
        property var blank: ({ label: "", routes: [], gain_db: 0 })
        property var recordingSince: ({})
        property real clock: 0
        property bool pro: false
        property bool cardFull: false
        property bool lens: false
        property string lensStage: "eq"
        property color panel: "#1a1a22"
        property bool closed: false
        property var eqAt: null
        property var recorded: null
        property bool anim: false; property bool dark: true; property bool soft: true; property bool diamond: false
        property bool outlined: false; property bool glassy: false; property bool bgOn: false
        property real cut: 3; property real rChip: 12
        property color accent: "#e040a0"; property color accentEnd: "#a040e0"; property color accentInk: "white"; property color ember: "#feb963"
        property color danger: "red"; property color warning: "orange"; property color dim: "#888"; property color faint: "#666"; property color ink: "white"
        property color line: "#444"; property color line2: "#666"; property color hover: "#2a2a3a"; property color bg: "#111"; property color well: "#222"
        property color card2: "#333"; property color tonal: "#303040"; property color controlEdge: "#444"; property color onFill: "white"
        property color select: "#404"; property color frameDim: "#333"
        property string mono: "monospace"; property string display: "sans-serif"
        function change(f) { const c = JSON.parse(JSON.stringify(cfg)); f(c); cfg = c; }
        function groupOf(kind, i) { return kind === "bus" ? (cfg.buses[i].virtual_output ? "b" : "a") : cfg.strips[i].virtual_input ? "virt" : "hw"; }
        function tagOf(kind, i) { return kind === "bus" ? cfg.buses[i].label : cfg.strips[i].virtual_input ? "V1" : "IN1"; }
        function nameOf(kind, i) { return kind === "bus" ? (cfg.buses[i].virtual_output ? "Virtual mic" : "Headphones") : cfg.strips[i].label; }
        function subOf(kind, i) { return "Device"; }
        function slug(l) { return l.toLowerCase(); }
        function isRecording(i) { return false; }
        function recordBus(i, on) { recorded = [i, on]; }
        function elapsed(ms) { return "00:00"; }
        function closeInspector() { closed = true; }
        function openEq(kind, i) { eqAt = kind + ":" + i; }
        function openRack(kind, i) {}
        function t(s) { return s; }
    }
    OrbitCard { id: card; anchors.fill: parent; app: fakeApp }

    TestCase {
        name: "OrbitCard"; when: windowShown
        function init() { fakeApp.cfg = fakeApp.fresh(); fakeApp.sel = { kind: "strip", index: 0 }; fakeApp.cardFull = false; fakeApp.pro = false; fakeApp.lens = false; fakeApp.lensStage = "eq"; wait(20); }
        function find(item, pred) {
            if (pred(item)) return item;
            for (let k = 0; k < item.children.length; k++) { const r = find(item.children[k], pred); if (r) return r; }
            return null;
        }
        function all(item, pred, out) {
            out = out || [];
            if (pred(item)) out.push(item);
            for (let k = 0; k < item.children.length; k++) all(item.children[k], pred, out);
            return out;
        }
        // Scroll the card so the item is in view, then click it: on a small screen (CI) the lower rows are off it.
        function click(item) {
            const f = find(card, c => c.hasOwnProperty("contentY") && c.hasOwnProperty("contentHeight"));
            const y = item.mapToItem(f.contentItem, 0, 0).y;
            f.contentY = Math.max(0, Math.min(y - 60, f.contentHeight - f.height));
            wait(20);
            mouseClick(item);
        }
        function button(text) { return find(card, c => c.text === text && c.hasOwnProperty("clicked") && c.visible); }
        function toggles() { return all(card, c => c.hasOwnProperty("checked") && c.hasOwnProperty("toggled") && c.visible); }

        function test_effects_follow_the_kind_of_channel() {
            verify(button("Gate") && button("Bass") && button("Bright") && button("EQ") && button("Comp") && button("Pitch") && button("Duck"));
            verify(button("Gate").on);
            verify(!button("Bass").on, "Bass at 0 dB is off");
            fakeApp.sel = { kind: "strip", index: 1 };
            wait(20);
            verify(!button("Gate"), "a virtual input has no gate");
            verify(!button("Plugins"), "no plugins chip outside Vox Pro");
            fakeApp.pro = true;
            wait(20);
            verify(button("Plugins"));
            fakeApp.sel = { kind: "bus", index: 0 };
            wait(20);
            verify(button("Limiter") && button("Mono") && button("Dim"));
            verify(button("Record").visible && !button("Solo"));
        }
        function test_chips_mute_and_solo_change_the_channel() {
            click(button("Gate"));
            verify(!fakeApp.cfg.strips[0].gate_on);
            click(button("Comp"));
            verify(fakeApp.cfg.strips[0].comp_on);
            click(button("Mute"));
            verify(fakeApp.cfg.strips[0].mute);
            click(button("+"));
            compare(fakeApp.cfg.strips[0].gain_db, -1, "+ goes up to the next whole dB");
            click(button("−"));
            click(button("−"));
            compare(fakeApp.cfg.strips[0].gain_db, -3);
            click(button("Solo"));
            verify(fakeApp.cfg.strips[0].solo);
        }
        function test_sends_and_sources_are_the_same_routes() {
            let sw = toggles();
            compare(sw.map(t => t.checked), [false, true], "Mic: A1 off, B1 on");
            click(sw[0]);
            compare(fakeApp.cfg.strips[0].routes, [true, true]);
            fakeApp.sel = { kind: "bus", index: 1 };
            wait(20);
            sw = toggles();
            compare(sw.map(t => t.checked), [true, false], "B1: Mic on, Apps off");
            click(sw[1]);
            compare(fakeApp.cfg.strips[1].routes, [true, true]);
        }
        function test_buttons_open_the_rest() {
            click(button("All settings"));
            verify(fakeApp.cardFull);
            click(button("Open lens"));
            verify(fakeApp.lens);
            compare(fakeApp.lensStage, "eq");
            fakeApp.lens = false;
            click(button("Bass"));
            verify(fakeApp.lens, "Bass has no switch, so its chip opens Lens on it");
            compare(fakeApp.lensStage, "bass");
            fakeApp.sel = { kind: "bus", index: 0 };
            wait(20);
            click(button("Record"));
            compare(fakeApp.recorded, [0, true]);
        }
    }
}
