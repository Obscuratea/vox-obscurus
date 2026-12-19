import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic

// The parametric EQ of one output or strip, over the whole window: the response curve with a dot per cell to drag
// (left-right frequency, up-down gain, wheel for width), and the six cells underneath for exact values.
Rectangle {
    id: editor
    required property var app
    /// "bus" or "strip", and which one.
    property string kind: "bus"
    property int index: 0
    signal done()
    /// Sits inside the EQ page instead of covering the window: no backdrop, no Done button, cells wrap to the width.
    property bool embedded: false
    /// Lens: the curve on a bare panel, the cells as small cards, and only the picked cell's controls, in one row.
    property bool compact: false
    property color stroke: app.accent
    property color strokeEnd: app.accentEnd
    /// The height it needs before the curve gets too small to use.
    readonly property real wantedHeight: layout.implicitHeight + (embedded ? 0 : 48)

    readonly property var target: kind === "bus" ? app.cfg.buses[index] : app.cfg.strips[index]
    readonly property var cells: target && target.eq ? target.eq : []
    readonly property bool on: !!(target && target.eq_on)
    readonly property real gain: target && target.eq_gain_db ? target.eq_gain_db : 0
    property int selected: 0

    readonly property var kinds: [
        { id: "peak", name: "Bell" }, { id: "lowshelf", name: "Low shelf" }, { id: "highshelf", name: "High shelf" },
        { id: "highpass", name: "High pass" }, { id: "lowpass", name: "Low pass" }, { id: "notch", name: "Notch" }
    ]
    // The flat curve comes from Rust (peq::default_cells), so there is one copy of it.
    readonly property var fresh: app.defaultEq
    // Starting points, each a full set of six cells and an output gain. The output gain is cut by the largest boost,
    // so a preset never makes anything louder than it was (no clipping). Unused cells sit flat where a new EQ has them.
    // Voice: high pass 80-100 Hz, mud 200-500 Hz, boxiness 500-800 Hz, presence 2.5-5 kHz, sibilance 5-8 kHz, air 10 kHz+.
    function cell(kind, hz, db, q) { return { on: true, kind: kind, hz: hz, db: db, q: q }; }
    readonly property var presets: [
        { group: "Voice" },
        { name: "Voice clarity", gain: -2.5, cells: [
            cell("highpass", 90, 0, 0.71), cell("peak", 250, -2, 1), cell("peak", 550, -1.5, 1.4),
            cell("peak", 3500, 2.5, 1), cell("peak", 6500, -2, 3), cell("highshelf", 10000, 2, 0.71) ] },
        { name: "Broadcast voice", gain: -2.5, cells: [
            cell("highpass", 70, 0, 0.71), cell("lowshelf", 150, 2.5, 0.71), cell("peak", 350, -3, 1.2),
            cell("peak", 3000, 2, 1), cell("peak", 6500, -2, 4), cell("highshelf", 12000, 2, 0.71) ] },
        { name: "Fuller headset mic", gain: -3, cells: [
            cell("highpass", 80, 0, 0.71), cell("lowshelf", 160, 3, 0.71), cell("peak", 1000, -2, 0.8),
            cell("peak", 2500, 1.5, 1), cell("peak", 5000, 0, 1), cell("highshelf", 10000, 1.5, 0.71) ] },
        { name: "Tame harsh S sounds", gain: 0, cells: [
            cell("highpass", 80, 0, 0.71), cell("peak", 200, 0, 1), cell("peak", 3500, -1.5, 1.5),
            cell("peak", 6500, -4, 3), cell("peak", 8500, -2, 3), cell("highshelf", 12000, -2, 0.71) ] },
        { name: "Cut hum and rumble (60 Hz)", gain: 0, cells: [
            cell("highpass", 80, 0, 0.71), cell("notch", 60, 0, 10), cell("notch", 120, 0, 12),
            cell("notch", 180, 0, 15), cell("peak", 5000, 0, 1), cell("highshelf", 10000, 0, 0.71) ] },
        { name: "Cut hum and rumble (50 Hz)", gain: 0, cells: [
            cell("highpass", 70, 0, 0.71), cell("notch", 50, 0, 10), cell("notch", 100, 0, 12),
            cell("notch", 150, 0, 15), cell("peak", 5000, 0, 1), cell("highshelf", 10000, 0, 0.71) ] },
        { name: "Telephone", gain: -4, cells: [
            cell("highpass", 300, 0, 0.71), cell("highpass", 300, 0, 0.71), cell("peak", 1500, 4, 1),
            cell("lowpass", 3400, 0, 0.71), cell("lowpass", 3400, 0, 0.71), cell("highshelf", 10000, 0, 0.71) ] },
        { group: "Music and video" },
        { name: "Bass boost", gain: -6, cells: [
            cell("lowshelf", 105, 6, 0.71), cell("peak", 200, 0, 1), cell("peak", 600, 0, 1),
            cell("peak", 2000, 0, 1), cell("peak", 5000, 0, 1), cell("highshelf", 10000, 0, 0.71) ] },
        { name: "Less bass (late night)", gain: 0, cells: [
            cell("lowshelf", 120, -8, 0.71), cell("peak", 200, 0, 1), cell("peak", 600, 0, 1),
            cell("peak", 2000, 0, 1), cell("peak", 5000, 0, 1), cell("highshelf", 10000, 0, 0.71) ] },
        { name: "Treble boost", gain: -5, cells: [
            cell("lowshelf", 80, 0, 0.71), cell("peak", 200, 0, 1), cell("peak", 600, 0, 1),
            cell("peak", 2000, 0, 1), cell("peak", 5000, 0, 1), cell("highshelf", 6000, 5, 0.71) ] },
        { name: "Loudness (V shape)", gain: -5, cells: [
            cell("lowshelf", 105, 5, 0.71), cell("peak", 200, 0, 1), cell("peak", 500, -1.5, 0.8),
            cell("peak", 2000, -1, 1), cell("peak", 5000, 0, 1), cell("highshelf", 10000, 4, 0.71) ] },
        { name: "Clear dialogue", gain: -3, cells: [
            cell("highpass", 100, 0, 0.71), cell("peak", 250, -2, 1), cell("peak", 600, 0, 1),
            cell("peak", 2500, 3, 0.9), cell("peak", 5000, 1, 1), cell("highshelf", 12000, -2, 0.71) ] },
        { name: "Warmer, less bright", gain: -2, cells: [
            cell("lowshelf", 150, 2, 0.71), cell("peak", 200, 0, 1), cell("peak", 600, 0, 1),
            cell("peak", 3000, -1.5, 1), cell("peak", 5000, 0, 1), cell("highshelf", 7000, -3, 0.71) ] },
        { group: "Genres" },
        // Deep sub and kick, a little less low-mid mud, bright top.
        { name: "EDM", gain: -5, cells: [
            cell("lowshelf", 70, 5, 0.71), cell("peak", 250, -1.5, 1), cell("peak", 800, -1, 0.8),
            cell("peak", 2000, 0, 1), cell("peak", 5000, 1.5, 1), cell("highshelf", 10000, 3.5, 0.71) ] },
        // Vocals forward: a mild lift in bass, presence and air.
        { name: "Pop", gain: -2, cells: [
            cell("lowshelf", 100, 2, 0.71), cell("peak", 250, -1, 1), cell("peak", 600, 0, 1),
            cell("peak", 3000, 2, 1), cell("peak", 5000, 0, 1), cell("highshelf", 10000, 2, 0.71) ] },
        // Punchy low end, less boxiness, more guitar bite and cymbals.
        { name: "Rock", gain: -3, cells: [
            cell("lowshelf", 100, 3, 0.71), cell("peak", 400, -1.5, 1), cell("peak", 600, 0, 1),
            cell("peak", 2500, 2, 1), cell("peak", 5000, 1, 1), cell("highshelf", 10000, 2, 0.71) ] },
        // Heavy 808 low end, cleaner low mids, clear vocals.
        { name: "Hip hop", gain: -6, cells: [
            cell("lowshelf", 90, 6, 0.71), cell("peak", 300, -2, 1), cell("peak", 600, 0, 1),
            cell("peak", 3000, 1.5, 1), cell("peak", 5000, 0, 1), cell("highshelf", 10000, 1.5, 0.71) ] },
        // Nearly flat: a touch of warmth and air, slightly softer upper mids.
        { name: "Classical", gain: -1.5, cells: [
            cell("lowshelf", 120, 1.5, 0.71), cell("peak", 200, 0, 1), cell("peak", 600, 0, 1),
            cell("peak", 3000, -1, 0.8), cell("peak", 5000, 0, 1), cell("highshelf", 10000, 1.5, 0.71) ] }
    ]
    // Curves the user saved (settings.rs eq_presets), shaped like the built-in ones, listed first under a "Yours" heading.
    readonly property var saved: (app.cfg.eq_presets || []).map(p => ({ name: p.name, gain: p.gain_db, cells: p.cells, user: true }))
    readonly property var menuItems: saved.length ? [{ group: "Yours" }].concat(saved, presets) : presets
    function applyPreset(p) {
        set(t => { t.eq = JSON.parse(JSON.stringify(p.cells)); t.eq_gain_db = p.gain; t.eq_on = true; });
    }
    // Save the curve as it is now. The same name (any case) replaces that preset.
    function savePreset(name) {
        name = name.trim();
        if (name === "") return;
        const preset = { name: name, cells: JSON.parse(JSON.stringify(cells)), gain_db: gain };
        app.change(c => {
            const list = c.eq_presets || [];
            const at = list.findIndex(p => p.name.toLowerCase() === name.toLowerCase());
            if (at >= 0) list[at] = preset; else list.push(preset);
            c.eq_presets = list;
        });
    }
    function deletePreset(name) {
        app.change(c => c.eq_presets = (c.eq_presets || []).filter(p => p.name !== name));
    }
    // The preset the curve still matches, if any, so the button can name it. Your own come first.
    readonly property string presetName: {
        const near = (a, b) => Math.abs(a - b) < 0.01;
        for (const p of saved.concat(presets)) {
            if (!p.cells || !near(p.gain, gain) || cells.length !== p.cells.length) continue;
            let same = true;
            for (let i = 0; i < cells.length && same; i++) {
                const a = cells[i], b = p.cells[i];
                same = a.on === b.on && a.kind === b.kind && near(a.hz, b.hz) && near(a.db, b.db) && near(a.q, b.q);
            }
            if (same) return p.name;
        }
        return "";
    }
    function kindName(id) { for (const k of kinds) if (k.id === id) return k.name; return "Bell"; }
    function hzText(hz) { return hz >= 1000 ? (hz / 1000).toFixed(hz >= 10000 ? 1 : 2) + " kHz" : Math.round(hz) + " Hz"; }

    function set(mutate) {
        app.change(c => mutate(editor.kind === "bus" ? c.buses[editor.index] : c.strips[editor.index]));
    }
    // Editing a cell switches the EQ on: a curve you are shaping should be heard.
    function setCell(i, mutate) {
        set(t => { mutate(t.eq[i]); t.eq_on = true; });
    }

    color: embedded ? "transparent" : app.bg
    MouseArea { anchors.fill: parent; enabled: !editor.embedded; acceptedButtons: Qt.AllButtons; onWheel: wheel => wheel.accepted = true }   // nothing reaches the mixer underneath

    ColumnLayout {
        id: layout
        anchors.fill: parent
        anchors.margins: editor.embedded ? 0 : 24
        spacing: 14

        RowLayout {
            Layout.fillWidth: true
            spacing: 10
            Text {
                visible: !editor.compact
                text: editor.target ? editor.target.label : ""
                color: editor.app.accent
                font.family: editor.app.mono
                font.pixelSize: 20
                font.weight: Font.Bold
            }
            Text {
                visible: editor.compact
                Layout.fillWidth: true
                text: "PARAMETRIC EQ"
                color: editor.app.faint
                font.pixelSize: 11
                font.weight: Font.Medium
                font.letterSpacing: 1.2
            }
            Text {
                visible: !editor.compact
                Layout.fillWidth: true
                text: editor.width >= 700 ? editor.app.t("Parametric EQ") : ""
                color: editor.app.dim
                font.family: editor.app.mono
                font.pixelSize: 13
                font.letterSpacing: editor.app.soft || editor.app.diamond ? 0.3 : 2
            }
            ToneSlider {
                Layout.preferredWidth: Math.max(120, Math.min(260, editor.width * 0.3))
                app: editor.app
                label: editor.app.t("Output")
                from: -12
                to: 12
                step: 0.1
                wheelStep: 0.5
                value: editor.gain
                onMoved: v => editor.set(t => { t.eq_gain_db = Math.round(v * 10) / 10; t.eq_on = true; })
            }
            Chip {
                app: editor.app
                text: editor.on ? editor.app.t("On") : editor.app.t("Off")
                checked: editor.on
                tip: "Switch this EQ on or off without losing its curve"
                onToggled: editor.set(t => t.eq_on = !t.eq_on)
            }
            TextButton {
                id: presetButton
                app: editor.app
                readonly property string name: editor.presetName || "Presets"
                text: (editor.app.diamond ? name.toLowerCase() : name) + "  ▾"
                tip: "Start from a ready-made curve"
                onClicked: presetMenu.open()
                Popup {
                    id: presetMenu
                    y: presetButton.height + 4
                    x: presetButton.width - width
                    width: 230
                    padding: 6
                    background: Rectangle {
                        radius: editor.app.rBox
                        color: editor.app.outlined ? editor.app.bg : Qt.tint(editor.app.bg, Qt.alpha(editor.app.ink, 0.08))
                        border.color: editor.app.soft && !editor.app.outlined ? Qt.alpha(editor.app.ink, 0.12) : editor.app.line
                    }
                    focus: true   // so the name field takes typing
                    // Pre-fill the name only when the curve is one of yours, so saving again updates it.
                    onOpened: presetField.text = editor.saved.some(p => p.name === editor.presetName) ? editor.presetName : ""
                    contentItem: ColumnLayout {
                        spacing: 2
                        // ---- Save the current curve under a name ----
                        Text {
                            Layout.topMargin: 2
                            leftPadding: 10
                            text: editor.app.t("Save current as")
                            color: editor.app.dim
                            font.family: editor.app.mono
                            font.pixelSize: 10
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 28
                                radius: editor.app.soft ? 8 : 0
                                color: editor.app.well
                                border.color: presetField.activeFocus ? editor.app.accent : editor.app.line
                                TextInput {
                                    id: presetField
                                    anchors.fill: parent
                                    anchors.leftMargin: 8; anchors.rightMargin: 8
                                    verticalAlignment: TextInput.AlignVCenter
                                    maximumLength: 40
                                    color: editor.app.ink
                                    selectByMouse: true
                                    selectionColor: editor.app.accent
                                    font.pixelSize: 12
                                    clip: true
                                    onAccepted: saveButton.clicked()
                                    Text { visible: !parent.text; anchors.verticalCenter: parent.verticalCenter; text: "Name"; color: editor.app.faint; font.pixelSize: 12 }
                                }
                            }
                            TextButton {
                                id: saveButton
                                app: editor.app
                                implicitHeight: 28
                                // A name already saved is replaced, so say so.
                                readonly property bool replaces: editor.saved.some(p => p.name.toLowerCase() === presetField.text.trim().toLowerCase())
                                text: replaces ? "Replace" : "Save"
                                enabled: presetField.text.trim() !== "" && (replaces || editor.saved.length < 50)
                                opacity: enabled ? 1 : 0.5
                                onClicked: {
                                    if (!enabled) return;
                                    editor.savePreset(presetField.text);
                                    presetMenu.close();
                                }
                            }
                        }

                        // The presets scroll once there are too many to fit.
                        Flickable {
                            Layout.topMargin: 8
                            Layout.fillWidth: true
                            Layout.preferredHeight: Math.min(presetList.implicitHeight, Math.max(160, editor.height - 160))
                            contentHeight: presetList.implicitHeight
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            ScrollBar.vertical: ScrollBar { policy: presetList.implicitHeight > parent.height ? ScrollBar.AlwaysOn : ScrollBar.AsNeeded }
                            ColumnLayout {
                                id: presetList
                                width: parent.width
                                spacing: 2
                                Repeater {
                                    model: editor.menuItems
                                    Rectangle {
                                        id: presetOption
                                        required property var modelData
                                        required property int index
                                        readonly property bool header: !!modelData.group
                                        readonly property bool current: !header && editor.presetName === modelData.name
                                        Layout.fillWidth: true
                                        Layout.topMargin: header && index > 0 ? 6 : 0
                                        implicitHeight: header ? 24 : 28
                                        radius: editor.app.rChip
                                        color: !header && presetMouse.containsMouse ? editor.app.hover : "transparent"
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            x: 10
                                            text: presetOption.header ? editor.app.t(presetOption.modelData.group) : presetOption.modelData.name
                                            color: presetOption.header ? editor.app.dim : presetOption.current ? editor.app.accent : editor.app.ink
                                            font.family: presetOption.header ? editor.app.mono : Qt.application.font.family
                                            font.pixelSize: presetOption.header ? 10 : 12
                                            font.weight: presetOption.current ? Font.DemiBold : Font.Normal
                                        }
                                        MouseArea {
                                            id: presetMouse
                                            anchors.fill: parent
                                            enabled: !presetOption.header
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                editor.applyPreset(presetOption.modelData);
                                                presetMenu.close();
                                            }
                                        }
                                        // Your own presets can be deleted; the built-in ones can't.
                                        Text {
                                            visible: !!presetOption.modelData.user && (presetMouse.containsMouse || deleteMouse.containsMouse)
                                            anchors.right: parent.right
                                            anchors.rightMargin: 8
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "✕"
                                            color: deleteMouse.containsMouse ? editor.app.accent : editor.app.dim
                                            font.pixelSize: 12
                                            MouseArea {
                                                id: deleteMouse
                                                anchors.fill: parent
                                                anchors.margins: -6
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: editor.deletePreset(presetOption.modelData.name)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            TextButton {
                app: editor.app
                text: editor.app.diamond ? "flat" : "Flat"
                tip: "Put every cell and the output gain back to flat"
                onClicked: editor.set(t => { t.eq = JSON.parse(JSON.stringify(editor.fresh)); t.eq_gain_db = 0; })
            }
            TextButton {
                app: editor.app
                visible: !editor.embedded
                text: "Done  ⟲"
                onClicked: editor.done()
            }
        }

        // ---- The curve ----
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 170
            radius: editor.app.rCard
            color: editor.app.diamond || editor.compact ? "transparent" : editor.app.panelFill
            border.color: editor.compact ? "transparent" : editor.app.diamond ? editor.app.frameDim : editor.app.edge
            clip: true

            PeqCurve {
                id: curve
                anchors.fill: parent
                anchors.margins: 1
                app: editor.app
                cells: editor.cells
                on: editor.on
                gain: editor.gain
                grid: true
                selected: editor.selected
                stroke: editor.stroke
                strokeEnd: editor.strokeEnd
            }

            MouseArea {
                id: pad
                anchors.fill: curve
                preventStealing: true
                hoverEnabled: true
                property int grabbed: -1
                property int hovered: -1
                // Dots ride on the curve, so they move with the output gain too.
                function nodeY(cell) { return curve.yOf((curve.gained(cell) ? cell.db : 0) + editor.gain); }
                function nearest(x, y) {
                    let best = -1, bestD = 22 * 22;
                    for (let i = 0; i < editor.cells.length; i++) {
                        const c = editor.cells[i];
                        const dx = curve.xOf(c.hz) - x, dy = nodeY(c) - y;
                        if (dx * dx + dy * dy < bestD) { bestD = dx * dx + dy * dy; best = i; }
                    }
                    return best;
                }
                cursorShape: grabbed >= 0 ? Qt.ClosedHandCursor : hovered >= 0 ? Qt.OpenHandCursor : Qt.ArrowCursor
                onPressed: mouse => {
                    grabbed = nearest(mouse.x, mouse.y);
                    if (grabbed >= 0) editor.selected = grabbed;
                }
                onReleased: grabbed = -1
                onPositionChanged: mouse => {
                    if (grabbed < 0) { hovered = nearest(mouse.x, mouse.y); return; }
                    const hz = Math.round(Math.max(20, Math.min(20000, curve.hzAt(mouse.x))));
                    const db = Math.round(Math.max(-18, Math.min(18, curve.dbAt(mouse.y) - editor.gain)) * 10) / 10;
                    editor.setCell(grabbed, c => { c.hz = hz; if (curve.gained(c)) c.db = db; c.on = true; });
                }
                onExited: hovered = -1
                onDoubleClicked: mouse => {
                    const i = nearest(mouse.x, mouse.y);
                    if (i >= 0) editor.setCell(i, c => { if (curve.gained(c)) c.db = 0; else c.on = !c.on; });
                }
                // In a panel that scrolls up and down the wheel scrolls the panel; Shift or Alt sets the width.
                function inScroller() {
                    for (let p = editor.parent; p; p = p.parent)
                        if (p instanceof Flickable && p.flickableDirection !== Flickable.HorizontalFlick && p.contentHeight > p.height + 1)
                            return true;
                    return false;
                }
                onWheel: wheel => {
                    if (!(wheel.modifiers & (Qt.ShiftModifier | Qt.AltModifier)) && inScroller()) { wheel.accepted = false; return; }
                    const turn = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : wheel.angleDelta.x;
                    const i = hovered >= 0 ? hovered : editor.selected;
                    if (turn === 0 || i < 0 || i >= editor.cells.length) return;
                    const q = editor.cells[i].q * (turn > 0 ? 1.12 : 1 / 1.12);
                    editor.selected = i;
                    editor.setCell(i, c => c.q = Math.round(Math.max(0.3, Math.min(12, q)) * 100) / 100);
                }
            }

            Repeater {
                model: editor.cells.length
                Rectangle {
                    id: node
                    required property int index
                    readonly property var cell: editor.cells[index]
                    readonly property bool current: editor.selected === index
                    x: curve.x + curve.xOf(cell.hz) - width / 2
                    y: curve.y + pad.nodeY(cell) - height / 2
                    width: current || pad.hovered === index ? 26 : 22
                    height: width
                    radius: editor.app.soft ? width / 2 : editor.app.diamond ? 0 : 4
                    opacity: cell.on && editor.on ? 1 : 0.4
                    color: editor.compact ? (current ? editor.strokeEnd : editor.stroke) : current ? editor.app.accent : editor.app.bg
                    border.width: 2
                    border.color: editor.compact ? editor.app.ink : editor.app.accent
                    Behavior on width { enabled: editor.app.anim !== false; NumberAnimation { duration: 90 } }
                    Text {
                        anchors.centerIn: parent
                        text: node.index + 1
                        color: editor.compact ? editor.app.bg : node.current ? editor.app.accentInk : editor.app.ink
                        font.family: editor.app.mono
                        font.pixelSize: 11
                        font.weight: Font.Bold
                    }
                }
            }
        }

        // ---- Compact: the six cells as small cards; a click picks one ----
        GridLayout {
            visible: editor.compact
            Layout.fillWidth: true
            columns: editor.width >= 640 ? 6 : 3
            columnSpacing: 8
            rowSpacing: 8
            Repeater {
                model: editor.compact ? editor.cells.length : 0
                Rectangle {
                    id: mini
                    required property int index
                    readonly property var cell: editor.cells[index]
                    readonly property bool current: editor.selected === index
                    Layout.fillWidth: true
                    Layout.preferredWidth: 100
                    implicitHeight: 52
                    radius: editor.app.soft ? 12 : 0
                    color: current ? Qt.alpha(editor.strokeEnd, 0.08) : miniMouse.containsMouse ? editor.app.hover : "transparent"
                    border.color: current ? Qt.alpha(editor.strokeEnd, 0.6) : editor.app.line
                    opacity: cell.on ? 1 : 0.5
                    Column {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 12
                        anchors.rightMargin: 8
                        spacing: 3
                        Text { width: parent.width; text: (mini.index + 1) + " · " + editor.kindName(mini.cell.kind).toLowerCase(); color: editor.stroke; font.family: editor.app.mono; font.pixelSize: 12; elide: Text.ElideRight }
                        Text {
                            width: parent.width
                            text: editor.hzText(mini.cell.hz) + (curve.gained(mini.cell) ? " · " + (mini.cell.db > 0 ? "+" : mini.cell.db < 0 ? "−" : "") + Math.abs(mini.cell.db).toFixed(1) + " dB" : "")
                            color: editor.app.ink; font.family: editor.app.mono; font.pixelSize: 12; elide: Text.ElideRight
                        }
                    }
                    MouseArea { id: miniMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: editor.selected = mini.index }
                }
            }
        }

        // ---- The six cells (compact: only the picked one, its controls in a row) ----
        GridLayout {
            Layout.fillWidth: true
            columns: editor.compact ? 1 : editor.width >= 1000 ? 6 : editor.width >= 520 ? 3 : 2
            columnSpacing: 12
            rowSpacing: 12
            Repeater {
                model: editor.cells.length
                Rectangle {
                    id: box
                    required property int index
                    readonly property var cell: editor.cells[index]
                    readonly property bool current: editor.selected === index
                    visible: !editor.compact || current
                    Layout.fillWidth: true
                    Layout.preferredWidth: 200
                    Layout.preferredHeight: column.implicitHeight + 24
                    radius: editor.app.rBox
                    color: editor.app.diamond ? "transparent" : editor.app.panelFill
                    border.color: editor.compact ? editor.app.line : current ? editor.app.accent : editor.app.diamond ? editor.app.frameDim : editor.app.edge

                    TapHandler { onTapped: editor.selected = box.index }

                    GridLayout {
                        id: column
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 12
                        columns: editor.compact && editor.width >= 640 ? 4 : 1
                        columnSpacing: 16
                        rowSpacing: 8
                        RowLayout {
                            Layout.fillWidth: !editor.compact
                            Layout.preferredWidth: editor.compact ? 200 : -1
                            spacing: 8
                            Text {
                                text: box.index + 1
                                color: editor.app.accent
                                font.family: editor.app.mono
                                font.pixelSize: 15
                                font.weight: Font.Bold
                            }
                            TextButton {
                                id: kindButton
                                Layout.fillWidth: true
                                app: editor.app
                                implicitHeight: 28
                                text: editor.kindName(box.cell.kind) + "  ▾"
                                onClicked: { editor.selected = box.index; kindMenu.open(); }
                                Popup {
                                    id: kindMenu
                                    y: kindButton.height + 4
                                    width: Math.max(kindButton.width, 130)
                                    padding: 6
                                    background: Rectangle {
                                        radius: editor.app.rBox
                                        color: editor.app.outlined ? editor.app.bg : Qt.tint(editor.app.bg, Qt.alpha(editor.app.ink, 0.08))
                                        border.color: editor.app.soft && !editor.app.outlined ? Qt.alpha(editor.app.ink, 0.12) : editor.app.line
                                    }
                                    contentItem: ColumnLayout {
                                        spacing: 2
                                        Repeater {
                                            model: editor.kinds
                                            Rectangle {
                                                id: option
                                                required property var modelData
                                                Layout.fillWidth: true
                                                implicitHeight: 28
                                                radius: editor.app.rChip
                                                color: optionMouse.containsMouse ? editor.app.hover : "transparent"
                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    x: 10
                                                    text: option.modelData.name
                                                    color: box.cell.kind === option.modelData.id ? editor.app.accent : editor.app.ink
                                                    font.pixelSize: 12
                                                    font.weight: box.cell.kind === option.modelData.id ? Font.DemiBold : Font.Normal
                                                }
                                                MouseArea {
                                                    id: optionMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        const id = option.modelData.id;
                                                        editor.setCell(box.index, c => { c.kind = id; c.on = true; });
                                                        kindMenu.close();
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                            Chip {
                                app: editor.app
                                text: box.cell.on ? editor.app.t("On") : editor.app.t("Off")
                                checked: box.cell.on
                                onToggled: editor.set(t => t.eq[box.index].on = !t.eq[box.index].on)
                            }
                        }
                        ToneSlider {
                            Layout.fillWidth: true
                            app: editor.app
                            label: "Frequency"
                            // The slider runs on log10(Hz), so each octave gets the same travel.
                            from: Math.log(20) / Math.LN10
                            to: Math.log(20000) / Math.LN10
                            step: 0.005
                            wheelStep: 0.02
                            resetValue: Math.log(editor.fresh[box.index].hz) / Math.LN10
                            format: v => editor.hzText(Math.pow(10, v))
                            value: Math.log(box.cell.hz) / Math.LN10
                            onMoved: v => { editor.selected = box.index; editor.setCell(box.index, c => c.hz = Math.round(Math.pow(10, v))); }
                        }
                        ToneSlider {
                            Layout.fillWidth: true
                            app: editor.app
                            enabled: curve.gained(box.cell)
                            label: "Gain"
                            from: -18
                            to: 18
                            step: 0.1
                            value: box.cell.db
                            onMoved: v => { editor.selected = box.index; editor.setCell(box.index, c => c.db = Math.round(v * 10) / 10); }
                        }
                        ToneSlider {
                            Layout.fillWidth: true
                            app: editor.app
                            label: "Width (Q)"
                            // Also logarithmic: 0.3 (wide) to 12 (narrow).
                            from: Math.log(0.3) / Math.LN10
                            to: Math.log(12) / Math.LN10
                            step: 0.005
                            wheelStep: 0.03
                            resetValue: Math.log(editor.fresh[box.index].q) / Math.LN10
                            format: v => Math.pow(10, v).toFixed(2)
                            value: Math.log(box.cell.q) / Math.LN10
                            onMoved: v => { editor.selected = box.index; editor.setCell(box.index, c => c.q = Math.round(Math.pow(10, v) * 100) / 100); }
                        }
                    }
                }
            }
        }
    }
}
