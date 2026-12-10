import QtQuick
import QtTest
import "../../qml"

Item {
    id: win; width: 900; height: 600
    QtObject {
        id: fakeApp
        property var cfg: ({ strips: [{ plugins: [{ uri: "clap:/x.clap|gate", name: "Gate Mono", on: true, params: {} }], fx_on: true }], buses: [] })
        property bool pluginsScanned: true
        property bool pluginsSafe: false
        property var pluginList: []
        // Shaped like what plug_clap.rs sends for LSP's Gate Mono.
        property var gate: ({ uri: "clap:/x.clap|gate", name: "Gate Mono", stereo: false, params: [
            { symbol: "1", name: "Input to Link mix", group: "", min: -80, max: 20, def: -80, kind: "float", unit: "db", options: [], curve: [[-80, null], [20, 20]] },
            { symbol: "2", name: "Bypass", group: "", min: 0, max: 1, def: 0, kind: "toggle", unit: "", options: [], bypass: true },
            { symbol: "3", name: "Input gain", group: "", min: -80, max: 60, def: 0, kind: "float", unit: "db", options: [], curve: [[-80, null], [60, 60]] },
            { symbol: "4", name: "Show mix overlay", group: "", min: 0, max: 1, def: 0, kind: "toggle", unit: "", options: [] },
            { symbol: "5", name: "High-pass filter frequency", group: "", min: 0, max: 1, def: 0, kind: "float", unit: "hz", options: [], curve: [[0, 10], [1, 20000]] },
            { symbol: "6", name: "Hysteresis", group: "", min: 0, max: 1, def: 0, kind: "toggle", unit: "", options: [] },
            { symbol: "7", name: "Curve threshold", group: "", min: -96, max: 0, def: -24, kind: "float", unit: "db", options: [], curve: [[-96, -96], [0, 0]] },
            { symbol: "8", name: "Attack", group: "", min: 0, max: 1, def: 0.726, kind: "float", unit: "ms", options: [], curve: [[0, 0], [0.6953125, 11.9], [0.71875, 17.7], [0.7421875, 26.2], [1, 2000]] },
            { symbol: "9", name: "Sidechain mode", group: "", min: 0, max: 3, def: 1, kind: "pick", unit: "", options: [{ value: 0, label: "Peak" }, { value: 1, label: "RMS" }] },
            { symbol: "10", name: "Dry/Wet balance", group: "", min: 0, max: 1, def: 1, kind: "float", unit: "pc", options: [], curve: [[0, 0], [1, 100]] }
        ] })
        property color accent: "#e040a0"; property color accentEnd: "#a040e0"; property color accentInk: "white"
        property color danger: "red"; property color dim: "#888"; property color faint: "#666"; property color ink: "white"
        property color line: "#444"; property color line2: "#666"; property color card2: "#333"; property color well: "#222"
        property color hover: "#2a2a3a"; property color bg: "#111"
        property bool soft: true; property bool glassy: false; property bool outlined: false; property bool diamond: false
        function t(s) { return s }
        function db(v) { return (v > 0 ? "+" : v < 0 ? "−" : "") + Math.abs(v).toFixed(1) + " dB" }
        function loadPlugins() {}
        function rescanPlugins() {}
        function pluginInfo(uri) { return gate }
        function tagOf(k, i) { return "IN1" }
        function nameOf(k, i) { return "Mic" }
        function change(f) {}
    }
    PluginRack { id: rack; anchors.fill: parent; app: fakeApp }

    TestCase {
        name: "PluginRack"
        when: windowShown

        function param(name) { return fakeApp.gate.params.find(p => p.name === name) }

        function test_values_read_in_the_plugins_units() {
            compare(rack.shown(param("Attack"), 0), "0.00 ms")
            // Between the points the plugin gave, on a log scale: 0.71 is about 15 ms, not "0.71".
            const a = rack.shown(param("Attack"), 0.71)
            verify(/^1[45]\.\d ms$/.test(a), a)
            compare(rack.shown(param("Attack"), 1), "2.00 s")
            compare(rack.shown(param("Curve threshold"), -24), "−24.0 dB")
            compare(rack.shown(param("Input gain"), -80), "−∞ dB")
            compare(rack.shown(param("Curve threshold"), -0.00001), "0.0 dB")
            compare(rack.shown(param("High-pass filter frequency"), 1), "20.0 kHz")
            compare(rack.shown(param("Dry/Wet balance"), 0.5), "50.0 %")
        }

        function test_words_are_shown_as_the_plugin_wrote_them() {
            compare(rack.shown({ kind: "float", unit: "", texts: [[0, "Soft"], [1, "Hard"]] }, 0.8), "Hard")
            compare(rack.shown({ kind: "int", unit: "", options: [{ value: 1, label: "1x" }, { value: 2, label: "2x" }] }, 2), "2x")
        }

        function test_controls_are_sorted_into_sections() {
            const names = rack.sections.map(s => s.name)
            compare(names, ["Main", "Levels", "Sidechain", "Filters", "Hysteresis"])
            compare(rack.sections[0].params.map(p => p.name), ["Curve threshold", "Attack"])
            compare(rack.sections[1].params.map(p => p.name), ["Input gain", "Dry/Wet balance"])
            compare(rack.sections[2].params.map(p => p.name), ["Input to Link mix", "Sidechain mode"])
            // The plugin's bypass and its window-only switches aren't shown.
            for (const s of rack.sections) for (const p of s.params) verify(!/Bypass|overlay/.test(p.name), p.name)
        }

        function test_the_sidechain_starts_folded_and_opens() {
            const side = rack.sections.find(s => s.name === "Sidechain")
            verify(rack.isOpen(rack.sections[0]))
            verify(!rack.isOpen(side))
            rack.fold(side)
            verify(rack.isOpen(side))
            rack.fold(side)
            verify(!rack.isOpen(side))
        }

        function test_a_plugins_own_sections_come_first() {
            compare(rack.sectionOf({ name: "Input gain", group: "Output stage" }), "Output stage")
            compare(rack.sectionOf({ name: "Ratio", group: "" }), "")
        }
    }
}
