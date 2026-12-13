import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import QtQuick.Shapes

// Lens: one channel opened up over the Orbit page. A big dial for its level, where it goes, its effects as tiles
// in the order the sound passes through them, and its EQ underneath. Opened from the side card's Lens button.
Item {
    id: lens
    required property var app
    readonly property string kind: app.sel.kind
    readonly property int slot: app.sel.index
    readonly property bool isBus: kind === "bus"
    readonly property var ch: (isBus ? app.cfg.buses[slot] : app.cfg.strips[slot]) || app.blank
    readonly property string group: app.groupOf(kind, slot)
    readonly property color tint: group === "a" ? app.accent : group === "b" ? app.accentEnd : app.dark ? app.ember : Qt.darker(app.ember, 1.7)
    readonly property string kindName: ({ hw: "HARDWARE IN", virt: "VIRTUAL IN", a: "LISTEN OUT", b: "SEND OUT" })[group] || ""
    readonly property real level: {
        const m = isBus ? app.meters.buses : app.meters.strips;
        const p = m && m[slot] ? Math.max(m[slot][0], m[slot][1]) : 0;
        return p > 0.00001 ? Math.max(0, Math.min(1, (20 * Math.log10(p) + 60) / 60)) : 0;
    }
    // How far the compressor (inputs) or limiter (outputs) is turning it down right now, in dB.
    readonly property real reduction: { const m = isBus ? app.meters.limit : app.meters.comp; return m ? (m[slot] || 0) : 0; }
    readonly property bool recording: isBus && app.isRecording(slot)
    readonly property var plugins: ch.plugins || []
    readonly property var playing: !isBus && ch.virtual_input ? app.streams.filter(s => s.target === app.slug(ch.label)) : []

    // The tiles, in the order the sound goes through them (see dsp.rs and engine/mixer.rs).
    readonly property var tiles: {
        const t = group === "hw" ? ["gate", "tone", "eq", "comp", "plugins", "pitch", "duck"]
                : group === "virt" ? ["eq", "comp", "plugins"]
                : group === "a" ? ["eq", "plugins", "limiter", "mono", "dim"]
                : ["eq", "plugins", "limiter"];
        return t.filter(x => x !== "plugins" || app.pro);
    }
    readonly property var links: isBus ? app.hwIdx.concat(app.virtIdx).map(i => ({ kind: "strip", index: i, on: !!((app.cfg.strips[i] || app.blank).routes || [])[slot] }))
                                       : app.aIdx.concat(app.bIdx).map(b => ({ kind: "bus", index: b, on: !!(ch.routes || [])[b] }))

    function set(mutate) { app.change(c => mutate(lens.isBus ? c.buses[lens.slot] : c.strips[lens.slot])); }
    function flip(link) {
        if (isBus) app.change(c => c.strips[link.index].routes[lens.slot] = !c.strips[link.index].routes[lens.slot]);
        else set(s => s.routes[link.index] = !s.routes[link.index]);
    }
    function db(v) { return (v > 0 ? "+" : v < 0 ? "−" : "") + Math.abs(v).toFixed(1); }
    function linkColor(link) {
        if (link.kind === "strip") return app.dark ? app.ember : Qt.darker(app.ember, 1.7);
        return app.groupOf("bus", link.index) === "a" ? app.accent : app.accentEnd;
    }

    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onWheel: wheel => wheel.accepted = true }

    // A small on/off button.
    component Switch: Rectangle {
        id: sw
        property string text
        property bool on: false
        property color onColor: lens.tint
        signal clicked()
        implicitWidth: swText.implicitWidth + 26
        implicitHeight: 36
        radius: lens.app.soft ? height / 2 : 0
        color: on ? Qt.alpha(onColor, 0.14) : swMouse.containsMouse ? lens.app.hover : "transparent"
        border.color: on ? Qt.alpha(onColor, 0.6) : swMouse.containsMouse ? lens.app.line2 : lens.app.line
        Text { id: swText; anchors.centerIn: parent; text: sw.text; color: sw.on ? sw.onColor : lens.app.ink; font.pixelSize: 12; font.weight: Font.Medium }
        MouseArea { id: swMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: sw.clicked() }
    }
    // One effect: its name, its switch, its controls.
    component Tile: Card {
        id: tile
        property string title
        property bool on: false
        property bool switchable: true
        signal toggled()
        default property alias body: tileBody.data
        app: lens.app
        corner: lens.app.soft ? 16 : 0
        width: chainRow.tileWidth
        height: tileHead.height + (tileBody.implicitHeight > 0 ? tileBody.implicitHeight + 14 : 0) + 28
        RowLayout {
            id: tileHead
            x: 14; y: 14
            width: parent.width - 28
            height: 22
            Rectangle { width: 8; height: 8; radius: 4; color: tile.on ? lens.tint : lens.app.line2 }
            Text { Layout.fillWidth: true; text: tile.title; color: lens.app.ink; font.pixelSize: 14; font.weight: Font.DemiBold; elide: Text.ElideRight }
            Toggle { visible: tile.switchable; app: lens.app; checked: tile.on; onToggled: tile.toggled() }
        }
        ColumnLayout {
            id: tileBody
            x: 14
            y: tileHead.y + tileHead.height + 14
            width: parent.width - 28
            spacing: 10
            opacity: tile.on || !tile.switchable ? 1 : 0.45
        }
    }
    component Reduction: Item {
        property string label
        property real amount: 0
        Layout.fillWidth: true
        implicitHeight: 26
        Text { text: parent.label; color: lens.app.dim; font.pixelSize: 11 }
        Text { anchors.right: parent.right; text: "−" + parent.amount.toFixed(1) + " dB"; color: lens.app.dim; font.family: lens.app.mono; font.pixelSize: 11 }
        Rectangle {
            anchors.bottom: parent.bottom; width: parent.width; height: 5; radius: 3; color: lens.app.well
            Rectangle { anchors.right: parent.right; height: parent.height; radius: 3; width: parent.width * Math.min(1, parent.parent.amount / 20); color: lens.tint }
        }
    }

    // ---- Top: back, who it is, mute / solo / record ----
    RowLayout {
        id: top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 18
        height: 52
        spacing: 14
        IconButton { app: lens.app; icon: "back"; text: "Field"; onClicked: lens.app.lens = false }
        ColumnLayout {
            spacing: 2
            Text { text: lens.app.tagOf(lens.kind, lens.slot) + " · " + lens.kindName; color: lens.tint; font.family: lens.app.mono; font.pixelSize: 11; font.letterSpacing: 0.8 }
            Row {
                spacing: 10
                Text { text: lens.app.nameOf(lens.kind, lens.slot); color: lens.app.ink; font.family: lens.app.display; font.pixelSize: 22; font.weight: Font.DemiBold }
                Text {
                    readonly property string what: lens.app.subOf(lens.kind, lens.slot)
                    visible: what !== lens.app.nameOf(lens.kind, lens.slot)
                    anchors.baseline: parent.children[0].baseline
                    text: what; color: lens.app.dim; font.pixelSize: 13
                }
            }
        }
        Item { Layout.fillWidth: true }
        Row {
            spacing: 8
            Switch { text: "Mute"; on: !!lens.ch.mute; onColor: lens.app.danger; onClicked: lens.set(s => s.mute = !s.mute) }
            Switch { visible: !lens.isBus; text: "Solo"; on: !!lens.ch.solo; onColor: lens.app.warning; onClicked: lens.set(s => s.solo = !s.solo) }
            Switch {
                visible: lens.isBus
                text: lens.recording ? "Recording " + lens.app.elapsed(lens.app.clock - (lens.app.recordingSince[lens.ch.label] || lens.app.clock)) : "Record"
                on: lens.recording
                onColor: lens.app.danger
                onClicked: lens.app.recordBus(lens.slot, !lens.recording)
            }
        }
    }
    Rectangle { anchors.top: top.bottom; anchors.topMargin: 14; width: parent.width; height: 1; color: lens.app.line }

    // ---- Left: the dial and where it goes ----
    Flickable {
        id: side
        anchors.left: parent.left
        anchors.top: top.bottom
        anchors.bottom: parent.bottom
        anchors.topMargin: 15
        width: 320
        contentWidth: width
        contentHeight: sideBody.implicitHeight + 36
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { width: 5; policy: ScrollBar.AsNeeded }
        ColumnLayout {
            id: sideBody
            x: 18; y: 18
            width: side.width - 36
            spacing: 18

            // The dial: drag or scroll to set the level, double-click for 0 dB, right-click to mute.
            Item {
                id: dial
                Layout.alignment: Qt.AlignHCenter
                implicitWidth: 260
                implicitHeight: 260
                readonly property real fraction: Math.max(0, Math.min(1, ((lens.ch.gain_db || 0) + 60) / 72))
                readonly property color ring: lens.ch.mute ? lens.app.faint : lens.tint
                Rectangle {
                    anchors.centerIn: parent
                    width: 190 * (0.85 + lens.level * 0.3); height: width; radius: width / 2
                    color: dial.ring
                    opacity: lens.ch.mute ? 0 : 0.04 + lens.level * 0.22
                }
                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        strokeColor: Qt.alpha(lens.app.ink, 0.08); strokeWidth: 12; fillColor: "transparent"; capStyle: ShapePath.RoundCap
                        PathAngleArc { centerX: 130; centerY: 130; radiusX: 118; radiusY: 118; startAngle: 135; sweepAngle: 270 }
                    }
                    ShapePath {
                        strokeColor: dial.ring; strokeWidth: 12; fillColor: "transparent"; capStyle: ShapePath.RoundCap
                        PathAngleArc { centerX: 130; centerY: 130; radiusX: 118; radiusY: 118; startAngle: 135; sweepAngle: Math.max(0.5, 270 * dial.fraction) }
                    }
                }
                Column {
                    anchors.centerIn: parent
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: lens.ch.mute ? "Muted" : lens.db(lens.ch.gain_db || 0); color: lens.ch.mute ? lens.app.danger : lens.app.ink; font.family: lens.app.mono; font.pixelSize: 48; font.weight: Font.Medium }
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: "dB"; color: lens.app.dim; font.pixelSize: 13; visible: !lens.ch.mute }
                }
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.SizeVerCursor
                    property real startX: 0
                    property real startY: 0
                    property real startGain: 0
                    function clamped(v) { return Math.round(Math.max(-60, Math.min(12, v)) * 2) / 2; }
                    onPressed: mouse => { startX = mouse.x; startY = mouse.y; startGain = lens.ch.gain_db || 0; }
                    onPositionChanged: mouse => { if (pressed && (mouse.buttons & Qt.LeftButton)) lens.set(s => s.gain_db = clamped(startGain + ((mouse.x - startX) - (mouse.y - startY)) * 0.25)); }
                    onClicked: mouse => { if (mouse.button === Qt.RightButton) lens.set(s => s.mute = !s.mute); }
                    onDoubleClicked: mouse => { if (mouse.button === Qt.LeftButton) lens.set(s => s.gain_db = 0); }
                    onWheel: wheel => lens.set(s => s.gain_db = clamped((s.gain_db || 0) + (wheel.angleDelta.y > 0 ? 1 : -1)))
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Text { text: lens.isBus ? "SOURCES" : "SENDS"; color: lens.app.faint; font.pixelSize: 11; font.weight: Font.Medium; font.letterSpacing: 1.2; Layout.bottomMargin: 4 }
                Repeater {
                    model: lens.links
                    Item {
                        id: link
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 42
                        RowLayout {
                            anchors.fill: parent
                            spacing: 10
                            Text { Layout.preferredWidth: 30; text: lens.app.tagOf(link.modelData.kind, link.modelData.index); color: lens.linkColor(link.modelData); font.family: lens.app.mono; font.pixelSize: 11 }
                            Text { Layout.fillWidth: true; text: lens.app.nameOf(link.modelData.kind, link.modelData.index); color: link.modelData.on ? lens.app.ink : lens.app.dim; font.pixelSize: 13; elide: Text.ElideRight }
                            Toggle { app: lens.app; checked: link.modelData.on; onToggled: lens.flip(link.modelData) }
                        }
                        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: lens.app.line }
                    }
                }
            }

            ColumnLayout {
                visible: lens.playing.length > 0
                Layout.fillWidth: true
                spacing: 10
                Text { text: "PLAYING HERE"; color: lens.app.faint; font.pixelSize: 11; font.weight: Font.Medium; font.letterSpacing: 1.2 }
                Flow {
                    Layout.fillWidth: true
                    spacing: 6
                    Repeater {
                        model: lens.playing
                        Rectangle {
                            required property var modelData
                            width: progText.implicitWidth + 20
                            height: 28
                            radius: lens.app.soft ? 8 : 0
                            color: lens.app.tonal
                            Text { id: progText; anchors.centerIn: parent; text: parent.modelData.name; color: lens.app.ink; font.pixelSize: 12; opacity: parent.modelData.muted ? 0.5 : 1 }
                        }
                    }
                }
            }
        }
    }
    Rectangle { anchors.left: side.right; anchors.top: side.top; anchors.bottom: parent.bottom; width: 1; color: lens.app.line }

    // ---- Right: the chain, then the EQ ----
    Flickable {
        id: main
        anchors.left: side.right
        anchors.right: parent.right
        anchors.top: top.bottom
        anchors.bottom: parent.bottom
        anchors.topMargin: 15
        anchors.leftMargin: 1
        contentWidth: width
        contentHeight: mainBody.implicitHeight + 36
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { width: 5; policy: ScrollBar.AsNeeded }
        ColumnLayout {
            id: mainBody
            x: 18; y: 18
            width: main.width - 36
            spacing: 14

            Text { text: "CHAIN"; color: lens.app.faint; font.pixelSize: 11; font.weight: Font.Medium; font.letterSpacing: 1.2 }
            // The tiles share each row evenly; as many to a row as fit at 210 px or more, the rest wrap.
            Flow {
                id: chainRow
                Layout.fillWidth: true
                spacing: 10
                readonly property int perRow: Math.max(1, Math.min(lens.tiles.length, Math.floor((width + spacing) / (210 + spacing))))
                readonly property real tileWidth: Math.floor((width - (perRow - 1) * spacing) / perRow)
                Repeater {
                    model: lens.tiles
                    Loader {
                        required property string modelData
                        sourceComponent: ({ gate: gateTile, tone: toneTile, eq: eqTile, comp: compTile, plugins: pluginsTile, pitch: pitchTile,
                                            duck: duckTile, limiter: limiterTile, mono: monoTile, dim: dimTile })[modelData]
                    }
                }
            }

            Text { Layout.topMargin: 6; text: "EQ"; color: lens.app.faint; font.pixelSize: 11; font.weight: Font.Medium; font.letterSpacing: 1.2 }
            PeqEditor {
                Layout.fillWidth: true
                Layout.preferredHeight: wantedHeight
                app: lens.app
                embedded: true
                kind: lens.kind
                index: lens.slot
            }
        }
    }

    Component {
        id: gateTile
        Tile {
            title: "Gate"; on: !!lens.ch.gate_on; onToggled: lens.set(s => s.gate_on = !s.gate_on)
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Opens above"; from: -80; to: 0; resetValue: -45; value: lens.ch.gate_threshold_db || 0; onMoved: v => lens.set(s => s.gate_threshold_db = v) }
        }
    }
    Component {
        id: toneTile
        Tile {
            title: "Tone"; switchable: false; on: (lens.ch.bass_db || 0) !== 0 || (lens.ch.brightness_db || 0) !== 0
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Bass"; value: lens.ch.bass_db || 0; onMoved: v => lens.set(s => s.bass_db = v) }
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Brightness"; value: lens.ch.brightness_db || 0; onMoved: v => lens.set(s => s.brightness_db = v) }
        }
    }
    Component {
        id: eqTile
        Tile {
            title: "EQ"; on: !!lens.ch.eq_on; onToggled: lens.set(s => s.eq_on = !s.eq_on)
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Output"; from: -12; to: 12; step: 0.1; wheelStep: 0.5; value: lens.ch.eq_gain_db || 0; onMoved: v => lens.set(s => { s.eq_gain_db = Math.round(v * 10) / 10; s.eq_on = true; }) }
        }
    }
    Component {
        id: compTile
        Tile {
            title: "Compressor"; on: !!lens.ch.comp_on; onToggled: lens.set(s => s.comp_on = !s.comp_on)
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Threshold"; from: -60; to: 0; resetValue: -18; value: lens.ch.comp_threshold_db || 0; onMoved: v => lens.set(s => s.comp_threshold_db = v) }
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Ratio"; from: 1; to: 20; resetValue: 3; format: v => v.toFixed(1) + " : 1"; value: lens.ch.comp_ratio || 1; onMoved: v => lens.set(s => s.comp_ratio = v) }
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Attack"; from: 0.5; to: 200; step: 0.5; resetValue: 10; format: v => v.toFixed(1) + " ms"; value: lens.ch.comp_attack_ms || 10; onMoved: v => lens.set(s => s.comp_attack_ms = v) }
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Release"; from: 10; to: 1000; step: 5; resetValue: 120; format: v => Math.round(v) + " ms"; value: lens.ch.comp_release_ms || 120; onMoved: v => lens.set(s => s.comp_release_ms = v) }
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Make-up gain"; from: 0; to: 24; resetValue: 0; value: lens.ch.comp_makeup_db || 0; onMoved: v => lens.set(s => s.comp_makeup_db = v) }
            Reduction { label: "Turning down"; amount: lens.reduction }
        }
    }
    Component {
        id: pluginsTile
        Tile {
            title: "Plugins"; on: !!lens.ch.fx_on && lens.plugins.length > 0; onToggled: lens.set(s => s.fx_on = !s.fx_on)
            Repeater {
                model: lens.plugins
                Text { required property var modelData; Layout.fillWidth: true; text: modelData.name; color: modelData.on === false ? lens.app.dim : lens.app.ink; font.pixelSize: 12; elide: Text.ElideRight }
            }
            Text { visible: lens.plugins.length === 0; text: "None yet"; color: lens.app.dim; font.pixelSize: 12 }
            TextButton { Layout.fillWidth: true; app: lens.app; text: lens.plugins.length > 0 ? "Edit plugins" : "Add plugins"; onClicked: { lens.app.lens = false; lens.app.openRack(lens.kind, lens.slot); } }
        }
    }
    Component {
        id: pitchTile
        Tile {
            title: "Pitch"; switchable: false; on: (lens.ch.pitch_semitones || 0) !== 0
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Pitch"; format: lens.app.semitones; value: lens.ch.pitch_semitones || 0; onMoved: v => lens.set(s => s.pitch_semitones = v) }
            RowLayout {
                Layout.fillWidth: true
                Text { Layout.fillWidth: true; text: "Hear my natural voice"; color: lens.app.dim; font.pixelSize: 12; wrapMode: Text.WordWrap }
                Toggle { app: lens.app; checked: !!lens.ch.a_hears_dry; onToggled: lens.set(s => s.a_hears_dry = !s.a_hears_dry) }
            }
        }
    }
    Component {
        id: duckTile
        Tile {
            title: "Auto-duck"; on: !!lens.ch.duck_on; onToggled: lens.set(s => s.duck_on = !s.duck_on)
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "When louder than"; from: -80; to: -6; resetValue: -40; value: lens.ch.duck_threshold_db || 0; onMoved: v => lens.set(s => s.duck_threshold_db = v) }
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Lower by"; from: -30; to: 0; resetValue: -10; value: lens.ch.duck_db || 0; onMoved: v => lens.set(s => s.duck_db = v) }
            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                Switch { Layout.fillWidth: true; text: "On B mics"; on: lens.ch.duck_b !== false; onClicked: lens.set(s => s.duck_b = !(s.duck_b !== false)) }
                Switch { Layout.fillWidth: true; text: "On A"; on: !!lens.ch.duck_a; onClicked: lens.set(s => s.duck_a = !s.duck_a) }
            }
        }
    }
    Component {
        id: limiterTile
        Tile {
            title: "Limiter"; on: !!lens.ch.limiter_on; onToggled: lens.set(s => s.limiter_on = !s.limiter_on)
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Ceiling"; from: -24; to: 0; resetValue: -1; value: lens.ch.limiter_db || 0; onMoved: v => lens.set(s => s.limiter_db = v) }
            Reduction { label: "Limiting"; amount: lens.reduction }
        }
    }
    Component { id: monoTile; Tile { title: "Mono"; on: !!lens.ch.mono; onToggled: lens.set(s => s.mono = !s.mono) } }
    Component { id: dimTile; Tile { title: "Dim"; on: !!lens.ch.dim; onToggled: lens.set(s => s.dim = !s.dim) } }
}
