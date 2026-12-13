import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic

// Orbit's side card for the picked channel: its level, its effects as on/off chips, and where it goes
// (sources) or what reaches it (outputs). "All settings" swaps in the full inspector for the details.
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

    // The effects this kind of channel has, as { label, key } (key: the on/off field in its settings).
    readonly property var effects: {
        const e = group === "hw" ? [{ label: "Gate", key: "gate_on" }, { label: "Duck", key: "duck_on" }, { label: "EQ", key: "eq_on" }, { label: "Comp", key: "comp_on" }]
                : group === "virt" ? [{ label: "EQ", key: "eq_on" }, { label: "Comp", key: "comp_on" }]
                : group === "a" ? [{ label: "EQ", key: "eq_on" }, { label: "Limiter", key: "limiter_on" }, { label: "Mono", key: "mono" }, { label: "Dim", key: "dim" }]
                : [{ label: "EQ", key: "eq_on" }, { label: "Limiter", key: "limiter_on" }];
        if (app.pro && (ch.plugins || []).length > 0) e.push({ label: "Plugins", key: "fx_on" });
        return e;
    }
    // Sources: the outputs it can go to. Outputs: the sources that can reach it.
    readonly property var links: isBus ? app.hwIdx.concat(app.virtIdx).map(i => ({ kind: "strip", index: i, on: !!((app.cfg.strips[i] || app.blank).routes || [])[slot] }))
                                       : app.aIdx.concat(app.bIdx).map(b => ({ kind: "bus", index: b, on: !!(ch.routes || [])[b] }))
    function flip(link) {
        if (isBus) app.change(c => c.strips[link.index].routes[card.slot] = !c.strips[link.index].routes[card.slot]);
        else set(s => s.routes[link.index] = !s.routes[link.index]);
    }

    color: docked ? "transparent" : app.glassy || app.bgOn ? Qt.alpha(app.bg, 0.94) : Qt.tint(app.bg, Qt.alpha(app.ink, 0.035))
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onWheel: wheel => wheel.accepted = true }

    // A small button that is on or off.
    component Switch: Rectangle {
        id: sw
        property string text
        property bool on: false
        property color onColor: card.tint
        signal clicked()
        implicitWidth: swText.implicitWidth + 26
        implicitHeight: 34
        radius: card.app.soft ? height / 2 : 0
        color: on ? Qt.alpha(onColor, 0.14) : swMouse.containsMouse ? card.app.hover : "transparent"
        border.color: on ? Qt.alpha(onColor, 0.6) : swMouse.containsMouse ? card.app.line2 : card.app.line
        Text {
            id: swText
            anchors.centerIn: parent
            text: sw.text
            color: sw.on ? sw.onColor : card.app.ink
            font.pixelSize: 12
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
        anchors.margins: 18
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
                    Text { text: card.app.tagOf(card.kind, card.slot) + " · " + card.kindName; color: card.tint; font.family: card.app.mono; font.pixelSize: 11; font.letterSpacing: 0.8 }
                    Text { Layout.fillWidth: true; text: card.app.nameOf(card.kind, card.slot); color: card.app.ink; font.family: card.app.display; font.pixelSize: 24; font.weight: Font.DemiBold; elide: Text.ElideRight }
                    Text {
                        readonly property string what: card.app.subOf(card.kind, card.slot)
                        visible: what !== card.app.nameOf(card.kind, card.slot)
                        Layout.fillWidth: true; text: what; color: card.app.dim; font.pixelSize: 12; elide: Text.ElideRight
                    }
                }
                IconButton { Layout.alignment: Qt.AlignTop; app: card.app; icon: "x"; quiet: true; tip: "Close"; onClicked: card.app.closeInspector() }
            }

            // ---- Level ----
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 10
                Row {
                    spacing: 6
                    Text { text: card.ch.mute ? "Muted" : card.db(card.ch.gain_db || 0); color: card.ch.mute ? card.app.danger : card.app.ink; font.family: card.app.mono; font.pixelSize: 44; font.weight: Font.Medium }
                    Text { visible: !card.ch.mute; anchors.baseline: parent.children[0].baseline; text: "dB"; color: card.app.dim; font.pixelSize: 14 }
                }
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 6
                    radius: 3
                    color: card.app.well
                    Rectangle { width: parent.width * card.level; height: parent.height; radius: 3; color: card.tint; opacity: card.ch.mute ? 0.3 : 1 }
                }
                Fader {
                    Layout.fillWidth: true
                    app: card.app
                    vertical: false
                    value: card.ch.gain_db || 0
                    onMoved: v => card.set(s => s.gain_db = v)
                }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Switch { Layout.fillWidth: true; text: "Mute"; on: !!card.ch.mute; onColor: card.app.danger; onClicked: card.set(s => s.mute = !s.mute) }
                    Switch { visible: !card.isBus; Layout.fillWidth: true; text: "Solo"; on: !!card.ch.solo; onColor: card.app.warning; onClicked: card.set(s => s.solo = !s.solo) }
                    Switch {
                        visible: card.isBus
                        Layout.fillWidth: true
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
                Heading { text: "EFFECTS" }
                Flow {
                    Layout.fillWidth: true
                    spacing: 6
                    Repeater {
                        model: card.effects
                        Switch {
                            required property var modelData
                            text: modelData.label
                            on: !!card.ch[modelData.key]
                            onClicked: card.set(s => s[modelData.key] = !s[modelData.key])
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
                TextButton { Layout.fillWidth: true; app: card.app; text: "Lens"; onClicked: card.app.lens = true }
                TextButton { Layout.fillWidth: true; app: card.app; text: "All settings"; onClicked: card.app.cardFull = true }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                TextButton { Layout.fillWidth: true; app: card.app; text: "Edit EQ"; onClicked: card.app.openEq(card.kind, card.slot) }
                TextButton { visible: card.app.pro; Layout.fillWidth: true; app: card.app; text: "Plugins"; onClicked: card.app.openRack(card.kind, card.slot) }
            }
        }
    }
}
