import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic

// Orbit's side card for the picked channel: its level, its effects as on/off chips, and where it goes
// (sources) or what reaches it (outputs). "Open lens" opens it up; "All settings" swaps in the full inspector.
Rectangle {
    id: card
    required property var app
    property bool docked: true
    readonly property string kind: app.sel.kind
    readonly property int slot: app.sel.index
    readonly property bool isBus: kind === "bus"
    readonly property var ch: (isBus ? app.cfg.buses[slot] : app.cfg.strips[slot]) || app.blank
    readonly property string group: app.groupOf(kind, slot)
    readonly property color tint: group === "a" ? app.accent : group === "b" ? app.accentEnd : app.dark ? app.ember : Qt.darker(app.ember, 1.7)
    readonly property color tintEnd: group === "a" ? app.accentEnd : app.accent
    readonly property string kindName: ({ hw: "HARDWARE IN", virt: "VIRTUAL IN", a: "LISTEN OUT", b: "SEND OUT" })[group] || ""
    readonly property real level: {
        const m = isBus ? app.meters.buses : app.meters.strips;
        const p = m && m[slot] ? Math.max(m[slot][0], m[slot][1]) : 0;
        return p > 0.00001 ? Math.max(0, Math.min(1, (20 * Math.log10(p) + 60) / 60)) : 0;
    }
    readonly property var playing: !isBus && ch.virtual_input ? app.streams.filter(s => s.target === app.slug(ch.label)) : []
    readonly property bool recording: isBus && app.isRecording(slot)

    function set(mutate) { app.change(c => mutate(card.isBus ? c.buses[card.slot] : c.strips[card.slot])); }
    function db(v) { return (v > 0 ? "+" : v < 0 ? "−" : "") + Math.abs(v).toFixed(1); }

    // The effects this kind of channel has, in the order the sound goes through them, as { label, stage, key }.
    // key: the on/off field in its settings; Bass, Bright and Pitch have none (they are on when not at zero) and open Lens instead.
    readonly property var effects: {
        const gate = { label: "Gate", stage: "gate", key: "gate_on" }, eq = { label: "EQ", stage: "eq", key: "eq_on" },
              comp = { label: "Comp", stage: "comp", key: "comp_on" }, fx = { label: "Plugins", stage: "plugins", key: "fx_on" },
              lim = { label: "Limiter", stage: "limiter", key: "limiter_on" };
        const e = group === "hw" ? [gate, { label: "Bass", stage: "bass", value: "bass_db" }, { label: "Bright", stage: "bright", value: "brightness_db" }, eq, comp, fx,
                                    { label: "Pitch", stage: "pitch", value: "pitch_semitones" }, { label: "Duck", stage: "duck", key: "duck_on" }]
                : group === "virt" ? [eq, comp, fx]
                : group === "a" ? [eq, fx, lim, { label: "Mono", stage: "mono", key: "mono" }, { label: "Dim", stage: "dim", key: "dim" }]
                : [eq, fx, lim];
        return e.filter(x => x !== fx || (app.pro && (ch.plugins || []).length > 0));
    }
    function openLens(stage) { app.lensStage = stage; app.lens = true; }
    // Sources: the outputs it can go to. Outputs: the sources that can reach it.
    readonly property var links: isBus ? app.hwIdx.concat(app.virtIdx).map(i => ({ kind: "strip", index: i, on: !!((app.cfg.strips[i] || app.blank).routes || [])[slot] }))
                                       : app.aIdx.concat(app.bIdx).map(b => ({ kind: "bus", index: b, on: !!(ch.routes || [])[b] }))
    function flip(link) {
        if (isBus) app.change(c => c.strips[link.index].routes[card.slot] = !c.strips[link.index].routes[card.slot]);
        else set(s => s.routes[link.index] = !s.routes[link.index]);
    }

    color: app.glassy || app.bgOn ? Qt.alpha(app.bg, 0.94) : app.dark ? Qt.tint(app.bg, Qt.alpha(app.ink, 0.025)) : app.panel || Qt.tint(app.bg, Qt.alpha("#ffffff", 0.85))
    radius: docked && app.soft ? 22 : 0
    border.color: docked ? Qt.alpha(app.ink, 0.07) : "transparent"
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onWheel: wheel => wheel.accepted = true }

    // A small button that is on or off.
    component Switch: Rectangle {
        id: sw
        property string text
        property bool on: false
        property color onColor: card.tint
        signal clicked()
        implicitWidth: swText.implicitWidth + 26
        property int textSize: 12
        implicitHeight: 34
        radius: card.app.soft ? (height > 36 ? 12 : height / 2) : 0
        color: on ? Qt.alpha(onColor, 0.14) : swMouse.containsMouse ? card.app.hover : "transparent"
        border.color: on ? Qt.alpha(onColor, 0.6) : swMouse.containsMouse ? card.app.line2 : card.app.line
        Text {
            id: swText
            anchors.centerIn: parent
            text: sw.text
            color: sw.on ? sw.onColor : card.app.ink
            font.pixelSize: sw.textSize
            font.weight: Font.Medium
        }
        MouseArea { id: swMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: sw.clicked() }
    }
    component Heading: Text {
        color: card.app.faint
        font.pixelSize: 11
        font.weight: Font.Medium
        font.letterSpacing: 1.2
    }

    Flickable {
        id: scroller
        anchors.fill: parent
        anchors.margins: 22
        contentWidth: width
        contentHeight: body.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { width: 5; policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: body
            width: scroller.width - 6
            spacing: 20

            // ---- Who it is ----
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 3
                    Text { Layout.fillWidth: true; elide: Text.ElideRight; text: card.app.tagOf(card.kind, card.slot) + " · " + card.kindName; color: card.tint; font.family: card.app.mono; font.pixelSize: 11; font.letterSpacing: 0.8 }
                    Text { Layout.fillWidth: true; text: card.app.nameOf(card.kind, card.slot); color: card.app.ink; font.family: card.app.display; font.pixelSize: 24; font.weight: Font.DemiBold; elide: Text.ElideRight }
                    Text {
                        readonly property string what: card.app.subOf(card.kind, card.slot)
                        visible: what !== card.app.nameOf(card.kind, card.slot)
                        Layout.fillWidth: true; text: what; color: card.app.dim; font.pixelSize: 12; elide: Text.ElideRight
                    }
                }
                Rectangle {
                    id: lensButton
                    readonly property string text: "Open lens"
                    signal clicked()
                    onClicked: card.openLens(card.app.lensStage)
                    Layout.alignment: Qt.AlignTop
                    implicitWidth: lensText.implicitWidth + 24
                    implicitHeight: 36
                    radius: card.app.soft ? 10 : 0
                    color: lensMouse.containsMouse ? card.app.hover : "transparent"
                    border.color: Qt.alpha(card.app.ink, 0.12)
                    Text { id: lensText; anchors.centerIn: parent; text: lensButton.text; color: card.app.ink; font.pixelSize: 12 }
                    MouseArea { id: lensMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: lensButton.clicked() }
                }
            }

            // ---- Level ----
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 10
                // The number itself: drag up or down, scroll, double-click for 0 dB.
                Item {
                    implicitWidth: level.implicitWidth
                    implicitHeight: level.implicitHeight
                    Row {
                        id: level
                        spacing: 6
                        Text { text: card.ch.mute ? "Muted" : card.db(card.ch.gain_db || 0); color: card.ch.mute ? card.app.danger : card.app.ink; font.family: card.app.mono; font.pixelSize: 52; font.weight: Font.Medium; font.letterSpacing: -2 }
                        Text { visible: !card.ch.mute; anchors.baseline: parent.children[0].baseline; text: "dB"; color: card.app.dim; font.pixelSize: 14 }
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.SizeVerCursor
                        property real startY: 0
                        property real startGain: 0
                        function clamped(v) { return Math.round(Math.max(-60, Math.min(12, v)) * 2) / 2; }
                        onPressed: mouse => { startY = mouse.y; startGain = card.ch.gain_db || 0; }
                        onPositionChanged: mouse => { if (pressed) card.set(s => s.gain_db = clamped(startGain - (mouse.y - startY) * 0.25)); }
                        onDoubleClicked: card.set(s => s.gain_db = 0)
                        onWheel: wheel => card.set(s => s.gain_db = clamped((s.gain_db || 0) + (wheel.angleDelta.y > 0 ? 1 : -1)))
                    }
                }
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 6
                    radius: 3
                    color: Qt.alpha(card.app.ink, 0.06)
                    Rectangle {
                        width: parent.width * card.level; height: parent.height; radius: 3; opacity: card.ch.mute ? 0.3 : 1
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0; color: card.tint }
                            GradientStop { position: 1; color: card.tintEnd }
                        }
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    spacing: 8
                    Switch { text: "−"; textSize: 18; implicitWidth: 44; implicitHeight: 44; onClicked: card.set(s => s.gain_db = Math.max(-60, Math.ceil(s.gain_db || 0) - 1)) }
                    Switch { text: "+"; textSize: 18; implicitWidth: 44; implicitHeight: 44; onClicked: card.set(s => s.gain_db = Math.min(12, Math.floor(s.gain_db || 0) + 1)) }
                    Switch { Layout.fillWidth: true; implicitHeight: 44; text: "Mute"; on: !!card.ch.mute; onColor: card.app.danger; onClicked: card.set(s => s.mute = !s.mute) }
                    Switch { visible: !card.isBus; Layout.fillWidth: true; implicitHeight: 44; text: "Solo"; on: !!card.ch.solo; onColor: card.app.warning; onClicked: card.set(s => s.solo = !s.solo) }
                    Switch {
                        visible: card.isBus
                        Layout.fillWidth: true
                        implicitHeight: 44
                        text: card.recording ? "Recording " + card.app.elapsed(card.app.clock - (card.app.recordingSince[card.ch.label] || card.app.clock)) : "Record"
                        on: card.recording
                        onColor: card.app.danger
                        onClicked: card.app.recordBus(card.slot, !card.recording)
                    }
                }
            }

            // ---- Effects ----
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 10
                Heading { text: "CHAIN" }
                Flow {
                    Layout.fillWidth: true
                    spacing: 6
                    Repeater {
                        model: card.effects
                        Switch {
                            required property var modelData
                            implicitHeight: 32
                            text: modelData.label
                            on: modelData.key ? !!card.ch[modelData.key] && (modelData.key !== "fx_on" || (card.ch.plugins || []).length > 0)
                                              : (card.ch[modelData.value] || 0) !== 0
                            onClicked: {
                                if (modelData.key) { const k = modelData.key; card.set(s => s[k] = !s[k]); }
                                else card.openLens(modelData.stage);
                            }
                        }
                    }
                }
            }

            // ---- Where it goes / what reaches it ----
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Heading { text: card.isBus ? "SOURCES" : "SENDS"; Layout.bottomMargin: 4 }
                Repeater {
                    model: card.links
                    Item {
                        id: link
                        required property var modelData
                        readonly property color color: modelData.kind === "strip" ? (card.app.dark ? card.app.ember : Qt.darker(card.app.ember, 1.7))
                                                       : card.app.groupOf("bus", modelData.index) === "a" ? card.app.accent : card.app.accentEnd
                        Layout.fillWidth: true
                        implicitHeight: 44
                        RowLayout {
                            anchors.fill: parent
                            spacing: 10
                            Text { Layout.preferredWidth: 30; text: card.app.tagOf(link.modelData.kind, link.modelData.index); color: link.color; font.family: card.app.mono; font.pixelSize: 11 }
                            Text { Layout.fillWidth: true; text: card.app.nameOf(link.modelData.kind, link.modelData.index); color: link.modelData.on ? card.app.ink : card.app.dim; font.pixelSize: 13; elide: Text.ElideRight }
                            Toggle { app: card.app; checked: link.modelData.on; onToggled: card.flip(link.modelData) }
                        }
                        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: card.app.line }
                    }
                }
            }

            // ---- Programs playing into a virtual input ----
            ColumnLayout {
                visible: card.playing.length > 0
                Layout.fillWidth: true
                spacing: 10
                Heading { text: "PLAYING HERE" }
                Flow {
                    Layout.fillWidth: true
                    spacing: 6
                    Repeater {
                        model: card.playing
                        Rectangle {
                            required property var modelData
                            width: progText.implicitWidth + 20
                            height: 28
                            radius: card.app.soft ? 8 : 0
                            color: card.app.tonal
                            Text { id: progText; anchors.centerIn: parent; text: parent.modelData.name; color: card.app.ink; font.pixelSize: 12; opacity: parent.modelData.muted ? 0.5 : 1 }
                        }
                    }
                }
            }

            // ---- The rest ----
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 4
                spacing: 8
                TextButton { Layout.fillWidth: true; app: card.app; text: "All settings"; onClicked: card.app.cardFull = true }
                TextButton { visible: card.app.pro; Layout.fillWidth: true; app: card.app; text: "Plugins"; onClicked: card.app.openRack(card.kind, card.slot) }
            }
        }
    }
}
