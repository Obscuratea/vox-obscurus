import QtQuick
import QtTest
import "../../qml"

Item {
    id: win; width: 1100; height: 700
    QtObject {
        id: fakeApp
        // Mic and Input 2 (hardware), Apps and Media (virtual); A1, A2 and B1.
        property var cfg: fresh()
        function fresh() {
            return { strips: [
                { label: "Mic", gain_db: -1.5, routes: [false, false, true] },
                { label: "Input 2", gain_db: 0, routes: [false, false, false] },
                { label: "Apps", virtual_input: true, gain_db: 0, routes: [true, false, false] },
                { label: "Media", virtual_input: true, gain_db: 0, routes: [true, false, true] }
            ], buses: [{ label: "A1", gain_db: 0 }, { label: "A2", gain_db: 0 }, { label: "B1", virtual_output: true, gain_db: 0 }] };
        }
        property var ui: ({ folded: [] })
        property var meters: ({ strips: [[0.5, 0.5], [0, 0], [0.1, 0.1], [0, 0]], buses: [[0.2, 0.2], [0, 0], [0, 0]] })
        property var hwIdx: [0, 1]
        property var virtIdx: [2, 3]
        property var aIdx: [0, 1]
        property var bIdx: [2]
        property bool showInputs: true
        property bool showVirtual: true
        property bool showOutputs: true
        property var limits: ({ hw: 5, virt: 6, a: 5, b: 3 })
        property var sel: ({ kind: "strip", index: 0 })
        property var streams: [{ name: "Firefox", target: "apps" }]
        property var blank: ({ label: "", routes: [], gain_db: 0 })
        property var picked: null
        property var added: null
        property bool inspShown: true
        function closeInspector() { inspShown = false; }
        property bool anim: true; property bool awake: true; property bool dark: true; property bool soft: true
        property color accent: "#e040a0"; property color accentEnd: "#a040e0"; property color ember: "#feb963"
        property color danger: "red"; property color dim: "#888"; property color faint: "#666"; property color ink: "white"
        property color line: "#444"; property color hover: "#2a2a3a"; property color bg: "#111"
        property string mono: "monospace"; property string display: "sans-serif"
        function change(f) { const c = JSON.parse(JSON.stringify(cfg)); f(c); cfg = c; }
        function setUi(f) { const u = JSON.parse(JSON.stringify(ui)); f(u); ui = u; }
        function pickChannel(kind, index) { picked = kind + ":" + index; sel = { kind: kind, index: index }; }
        function addChannel(group) { added = group; }
        function slug(l) { return l.toLowerCase(); }
        function tagOf(kind, i) { return kind === "bus" ? cfg.buses[i].label : cfg.strips[i].virtual_input ? "V" + (virtIdx.indexOf(i) + 1) : "IN" + (hwIdx.indexOf(i) + 1); }
        function nameOf(kind, i) { return kind === "bus" ? (cfg.buses[i].virtual_output ? "Virtual mic" : "No device") : cfg.strips[i].label; }
        function subOf(kind, i) { return kind === "bus" ? (cfg.buses[i].virtual_output ? "Vox B1 (Mic)" : "No device") : "Vox " + cfg.strips[i].label; }
    }
    OrbitView { id: view; anchors.fill: parent; app: fakeApp }

    TestCase {
        name: "Orbit"; when: windowShown
        function init() {
            fakeApp.cfg = fakeApp.fresh();
            fakeApp.ui = { folded: [] };
            fakeApp.sel = { kind: "strip", index: 0 };
            fakeApp.picked = null; fakeApp.added = null; fakeApp.inspShown = true;
            view.lit = true;
            fakeApp.showVirtual = true;
            wait(20);
        }
        function nodes(item, out) {
            out = out || [];
            if (item.hasOwnProperty("canPatch") && item.hasOwnProperty("count")) out.push(item);
            for (let k = 0; k < item.children.length; k++) nodes(item.children[k], out);
            return out;
        }
        function node(tag) { return nodes(view).find(n => n.tag === tag && n.visible); }
        function center(n) { return n.mapToItem(win, n.width / 2, n.height / 2); }

        function test_every_channel_is_a_node_and_every_route_a_beam() {
            compare(view.inCol.nodes.length, 4);
            compare(view.outCol.nodes.length, 3);
            compare(view.beams.length, 4);   // Mic>B1, Apps>A1, Media>A1, Media>B1
            compare(view.beams.filter(b => b.mine).length, 1, "only Mic's beam is lit");
            compare(node("IN1").gain, -1.5);
            compare(node("V1").sub, "Firefox", "a virtual input lists what plays into it");
            compare(node("B1").sub, "gets Mic");
            compare(node("A1").sub, "", "the device isn't repeated under a name that already is the device");
        }
        function test_drag_from_a_source_to_an_output_patches_and_unpatches() {
            const from = center(node("IN1")), to = center(node("A2"));
            for (const expect of [true, false]) {
                mousePress(win, from.x, from.y);
                for (let i = 1; i <= 20; i++) { mouseMove(win, from.x + (to.x - from.x) * i / 20, from.y + (to.y - from.y) * i / 20); wait(5); }
                mouseRelease(win, to.x, to.y);
                wait(30);
                compare(fakeApp.cfg.strips[0].routes[1], expect);
            }
            compare(fakeApp.picked, null, "a drag doesn't count as a click");
        }
        function test_a_drag_dropped_on_nothing_changes_nothing() {
            const from = center(node("IN1"));
            mousePress(win, from.x, from.y);
            for (let i = 1; i <= 10; i++) { mouseMove(win, from.x + i * 20, from.y + 40); wait(5); }
            mouseRelease(win, from.x + 200, from.y + 40);
            compare(JSON.stringify(fakeApp.cfg), JSON.stringify(fakeApp.fresh()));
        }
        function test_ring_drag_wheel_double_click_and_right_click() {
            const n = node("V2"), c = center(n);
            // On the ring (not the middle): a drag sets the level and patches nothing.
            mousePress(win, c.x + n.width * 0.42, c.y);
            for (let i = 1; i <= 10; i++) { mouseMove(win, c.x + n.width * 0.42, c.y - i * 4); wait(5); }
            mouseRelease(win, c.x + n.width * 0.42, c.y - 40);
            compare(fakeApp.cfg.strips[3].gain_db, 10, "up 40 px is +10 dB");
            compare(fakeApp.cfg.strips[3].routes, [true, false, true]);
            mouseWheel(n, n.width / 2, n.height / 2, 0, -120);
            compare(fakeApp.cfg.strips[3].gain_db, 9);
            mouseDoubleClickSequence(n, n.width / 2, n.height / 2);
            compare(fakeApp.cfg.strips[3].gain_db, 0);
            mouseClick(n, n.width / 2, n.height / 2, Qt.RightButton);
            verify(fakeApp.cfg.strips[3].mute);
            mouseWheel(n, n.width / 2, n.height / 2, 0, 120 * 30);
            compare(fakeApp.cfg.strips[3].gain_db, 1, "one step per wheel event");
        }
        function test_click_picks_sources_and_outputs() {
            mouseClick(node("V1"));
            compare(fakeApp.picked, "strip:2");
            mouseClick(node("B1"));
            compare(fakeApp.picked, "bus:2");
            compare(view.beams.filter(b => b.mine).map(b => b.from.index), [0, 3], "an output picked: the beams reaching it (Mic, Media) are lit");
        }
        function test_folding_a_group_makes_one_node_and_merges_its_beams() {
            view.fold("virt");
            wait(20);
            compare(fakeApp.ui.folded, ["virt"]);
            compare(view.inCol.nodes.length, 3);
            const bundle = view.inCol.nodes[2];
            compare(bundle.members, [2, 3]);
            const toA1 = view.beams.find(b => b.from === bundle && b.to.index === 0);
            compare(toA1.count, 2, "Apps and Media both reach A1");
            const folded = nodes(view).find(n => n.count === 2 && n.visible);
            mouseClick(folded);
            compare(fakeApp.ui.folded, [], "a click on the folded node unfolds it");
        }
        function test_a_click_on_empty_space_unpicks_everything() {
            mouseClick(win, 560, 20);
            verify(!view.lit);
            verify(!fakeApp.inspShown, "the inspector closes");
            compare(view.beams.filter(b => b.mine).length, 0, "no beam is lit, so no dots move");
            verify(!node("IN1").selected);
            compare(node("B1").sub, "Vox B1 (Mic)", "no \"gets\" line with nothing picked");
            mouseClick(node("IN1"));
            verify(view.lit);
            compare(view.beams.filter(b => b.mine).length, 1);
        }
        function test_hidden_groups_leave_the_field() {
            fakeApp.showVirtual = false;
            wait(20);
            compare(view.inCol.nodes.length, 2);
            compare(view.beams.length, 1);
            compare(view.inCol.heads.length, 1);
        }
        function test_nodes_shrink_to_fit_and_stay_inside() {
            win.height = 300;
            wait(30);
            verify(view.size >= 36);
            for (const n of view.inCol.nodes.concat(view.outCol.nodes)) verify(n.cy + view.size / 2 <= 300 || view.size === 36, "node inside the view");
            win.height = 700;
        }
    }
}
