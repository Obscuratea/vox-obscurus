import QtQuick
import QtTest
import "../../qml"

Item {
    id: win; width: 1300; height: 900
    Item { id: blur; anchors.fill: parent }
    QtObject {
        id: fakeApp
        property var cfg: fresh()
        function fresh() {
            const eq = [0, 1, 2, 3, 4, 5].map(i => ({ kind: "peak", hz: 100 * (i + 1), db: 0, q: 1, on: true }));
            return { strips: [
                { label: "Mic", gain_db: -1.5, gate_on: true, routes: [false, true], eq: eq },
                { label: "Apps", virtual_input: true, gain_db: 0, routes: [true, false], eq: eq }
            ], buses: [{ label: "A1", gain_db: -14, eq: eq }, { label: "B1", virtual_output: true, gain_db: 0, eq: eq }] };
        }
        property var defaultEq: fresh().strips[0].eq
        function peqCurve(cells, points, selected) { const z = new Array(points).fill(0); return { total: z, selected: z }; }
        property var sel: ({ kind: "strip", index: 0 })
        property var meters: ({ strips: [[0.5, 0.5], [0, 0]], buses: [[0, 0], [0, 0]], comp: [3, 0], limit: [0, 0] })
        property var hwIdx: [0]
        property var virtIdx: [1]
        property var aIdx: [0]
        property var bIdx: [1]
        property var streams: [{ name: "Firefox", target: "apps", muted: false }]
        property var blank: ({ label: "", routes: [], gain_db: 0 })
        property var recordingSince: ({})
        property real clock: 0
        property bool pro: false
        property bool lens: true
        property string lensStage: "eq"
        property color panel: "#1a1a22"
        property var rack: null
        property Item blurSource: blur
        property bool anim: false; property bool dark: true; property bool soft: true; property bool diamond: false
        property bool outlined: false; property bool glassy: false; property bool bgOn: false
        property real cut: 3; property real rChip: 12; property real rBox: 14; property real rCard: 20
        property color accent: "#e040a0"; property color accentEnd: "#a040e0"; property color accentInk: "white"; property color ember: "#feb963"
        property color danger: "red"; property color warning: "orange"; property color dim: "#888"; property color faint: "#666"; property color ink: "white"
        property color line: "#444"; property color line2: "#666"; property color hover: "#2a2a3a"; property color bg: "#111"; property color well: "#222"
        property color card: "#222"; property color card2: "#333"; property color tonal: "#303040"; property color controlEdge: "#444"; property color onFill: "white"
        property color select: "#404"; property color frameDim: "#333"; property color edge: "#444"; property color panelFill: "#1a1a22"
        property string mono: "monospace"; property string display: "sans-serif"
        function change(f) { const c = JSON.parse(JSON.stringify(cfg)); f(c); cfg = c; }
        function groupOf(kind, i) { return kind === "bus" ? (cfg.buses[i].virtual_output ? "b" : "a") : cfg.strips[i].virtual_input ? "virt" : "hw"; }
        function tagOf(kind, i) { return kind === "bus" ? cfg.buses[i].label : cfg.strips[i].virtual_input ? "V1" : "IN1"; }
        function nameOf(kind, i) { return kind === "bus" ? (cfg.buses[i].virtual_output ? "Virtual mic" : "Headphones") : cfg.strips[i].label; }
        function subOf(kind, i) { return "Device"; }
        function slug(l) { return l.toLowerCase(); }
        function isRecording(i) { return false; }
        function recordBus(i, on) {}
        function elapsed(ms) { return "00:00"; }
        function openRack(kind, i) { rack = kind + ":" + i; }
        function semitones(v) { return v.toFixed(1) + " st"; }
        function db(v) { return v.toFixed(1) + " dB"; }
        function t(s) { return s; }
    }
    Lens { id: lens; anchors.fill: parent; app: fakeApp }

    TestCase {
        name: "Lens"; when: windowShown
        function init() { fakeApp.cfg = fakeApp.fresh(); fakeApp.sel = { kind: "strip", index: 0 }; fakeApp.pro = false; fakeApp.lens = true; fakeApp.lensStage = "eq"; wait(30); }
        function all(item, pred, out) {
            out = out || [];
            if (pred(item)) out.push(item);
            for (let k = 0; k < item.children.length; k++) all(item.children[k], pred, out);
            return out;
        }
        function tiles() { return all(lens, c => c.hasOwnProperty("current") && typeof c.modelData === "string" && c.visible).map(t => t.modelData); }
        function tile(id) { return all(lens, c => c.hasOwnProperty("current") && c.modelData === id && c.visible)[0]; }
        function dial() { return all(lens, c => c.hasOwnProperty("fraction") && c.visible)[0]; }
        function stageSwitch() { return all(lens, c => c.hasOwnProperty("checked") && c.hasOwnProperty("toggled") && c.visible)[0]; }

        function test_tiles_follow_the_signal_order() {
            compare(tiles(), ["gate", "bass", "bright", "eq", "comp", "pitch", "duck"]);
            fakeApp.pro = true; wait(30);
            compare(tiles(), ["gate", "bass", "bright", "eq", "comp", "plugins", "pitch", "duck"]);
            fakeApp.sel = { kind: "strip", index: 1 }; wait(30);
            compare(tiles(), ["eq", "comp", "plugins"]);
            fakeApp.sel = { kind: "bus", index: 0 }; wait(30);
            compare(tiles(), ["eq", "plugins", "limiter", "mono", "dim"]);
            fakeApp.sel = { kind: "bus", index: 1 }; wait(30);
            compare(tiles(), ["eq", "plugins", "limiter"]);
        }
        function test_a_tile_opens_its_controls_and_their_switch_turns_it_on_and_off() {
            verify(tile("eq").current, "the EQ shows first");
            verify(tile("gate").on);
            mouseClick(tile("gate"));
            compare(fakeApp.lensStage, "gate");
            verify(tile("gate").current && !tile("eq").current);
            mouseClick(stageSwitch());
            verify(!fakeApp.cfg.strips[0].gate_on);
            verify(!tile("gate").on);
            mouseClick(tile("comp"));
            mouseClick(stageSwitch());
            verify(fakeApp.cfg.strips[0].comp_on);
            mouseClick(tile("bass"));
            verify(!stageSwitch(), "Bass has no switch, only its slider");
            fakeApp.sel = { kind: "strip", index: 1 }; wait(30);
            verify(tile("eq").current, "a stage the channel lacks falls back to the EQ");
        }
        function test_the_dial_sets_the_level() {
            const d = dial();
            mouseWheel(d, d.width / 2, d.height / 2, 0, 120);
            compare(fakeApp.cfg.strips[0].gain_db, -0.5);
            mousePress(d, 130, 200);
            for (let i = 1; i <= 10; i++) { mouseMove(d, 130, 200 - i * 4); wait(5); }
            mouseRelease(d, 130, 160);
            compare(fakeApp.cfg.strips[0].gain_db, 9.5, "up 40 px is +10 dB");
            mouseDoubleClickSequence(d, 130, 130);
            compare(fakeApp.cfg.strips[0].gain_db, 0);
            mouseClick(d, 130, 130, Qt.RightButton);
            verify(fakeApp.cfg.strips[0].mute);
        }
        function test_sends_back_and_plugins() {
            const sends = all(lens, c => c.hasOwnProperty("hue") && c.visible);
            compare(sends.map(t => t.on), [false, true], "A1 off, B1 on");
            mouseClick(sends[0]);
            compare(fakeApp.cfg.strips[0].routes, [true, true]);
            const back = all(lens, c => c.hasOwnProperty("icon") && c.icon === "back")[0];
            mouseClick(back);
            verify(!fakeApp.lens);
            fakeApp.pro = true; fakeApp.lens = true; wait(30);
            mouseClick(tile("plugins"));
            const add = all(lens, c => c.hasOwnProperty("clicked") && c.text === "Add plugins" && c.visible)[0];
            mouseClick(add);
            compare(fakeApp.rack, "strip:0");
            verify(!fakeApp.lens, "the rack takes over from Lens");
        }
        function test_programs_playing_into_a_virtual_input() {
            fakeApp.sel = { kind: "strip", index: 1 }; wait(30);
            verify(all(lens, c => c.text === "Firefox" && c.visible).length === 1);
        }
    }
}
