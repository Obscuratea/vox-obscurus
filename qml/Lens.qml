import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic
import QtQuick.Shapes

// Lens: one channel opened up over the Orbit page. On the left a big dial for its level, mute/solo and where it
// goes. On the right its effects as tiles in the order the sound passes through them, and under them the picked
// effect's controls (the EQ to start with). Opened from the side card.
Item {
    id: lens
    required property var app
    readonly property string kind: app.sel.kind
    readonly property int slot: app.sel.index
    readonly property bool isBus: kind === "bus"
    readonly property var ch: (isBus ? app.cfg.buses[slot] : app.cfg.strips[slot]) || app.blank
    readonly property string group: app.groupOf(kind, slot)
    readonly property color tint: group === "a" ? app.accent : group === "b" ? app.accentEnd : app.dark ? app.ember : Qt.darker(app.ember, 1.7)
    readonly property color tintEnd: group === "a" ? app.accentEnd : app.accent
    readonly property string kindName: ({ hw: "HARDWARE IN", virt: "VIRTUAL IN", a: "LISTEN OUT", b: "SEND OUT" })[group] || ""
    readonly property real peak: {
        const m = isBus ? app.meters.buses : app.meters.strips;
        return m && m[slot] ? Math.max(m[slot][0], m[slot][1]) : 0;
    }
    readonly property real level: peak > 0.00001 ? Math.max(0, Math.min(1, (20 * Math.log10(peak) + 60) / 60)) : 0
    // Moves the halo around the dial; only steps while there is sound.
    property real beat: 0
    onLevelChanged: if (level > 0 && app.anim !== false) beat += 1
    // How far the compressor (inputs) or limiter (outputs) is turning it down right now, in dB.
    readonly property real reduction: { const m = isBus ? app.meters.limit : app.meters.comp; return m ? (m[slot] || 0) : 0; }
    readonly property bool recording: isBus && app.isRecording(slot)
    readonly property var plugins: ch.plugins || []
    readonly property var playing: !isBus && ch.virtual_input ? app.streams.filter(s => s.target === app.slug(ch.label)) : []
    readonly property color panel: app.dark && !app.glassy && !app.bgOn ? Qt.tint(app.bg, Qt.alpha(app.ink, 0.025)) : app.panel || app.panelFill
    readonly property color panelEdge: Qt.alpha(app.ink, 0.07)

    // The stages, in the order the sound goes through them (see dsp.rs and engine/mixer.rs).
    readonly property var stages: {
        const t = group === "hw" ? ["gate", "bass", "bright", "eq", "comp", "plugins", "pitch", "duck"]
                : group === "virt" ? ["eq", "comp", "plugins"]
                : group === "a" ? ["eq", "plugins", "limiter", "mono", "dim"]
                : ["eq", "plugins", "limiter"];
        return t.filter(x => x !== "plugins" || app.pro);
    }
    readonly property var names: ({ gate: "Gate", bass: "Bass", bright: "Bright", eq: "EQ", comp: "Comp", plugins: "Plugins",
                                    pitch: "Pitch", duck: "Duck", limiter: "Limiter", mono: "Mono", dim: "Dim" })
    readonly property var longNames: ({ gate: "GATE", bass: "BASS", bright: "BRIGHTNESS", comp: "COMPRESSOR", plugins: "PLUGINS",
                                        pitch: "PITCH", duck: "AUTO-DUCK", limiter: "LIMITER", mono: "MONO", dim: "DIM" })
    // The stage whose controls show under the tiles.
    readonly property string stage: stages.indexOf(app.lensStage) >= 0 ? app.lensStage : "eq"
    function pick(id) { app.lensStage = id; }

    function isOn(id) {
        const c = ch;
        return ({ gate: !!c.gate_on, bass: (c.bass_db || 0) !== 0, bright: (c.brightness_db || 0) !== 0, eq: !!c.eq_on, comp: !!c.comp_on,
                  plugins: !!c.fx_on && plugins.length > 0, pitch: (c.pitch_semitones || 0) !== 0, duck: !!c.duck_on,
                  limiter: !!c.limiter_on, mono: !!c.mono, dim: !!c.dim })[id];
    }
    // The settings field that switches a stage, or "" for the ones that are on whenever they are not at zero.
    function switchOf(id) {
        return ({ gate: "gate_on", eq: "eq_on", comp: "comp_on", plugins: "fx_on", duck: "duck_on", limiter: "limiter_on", mono: "mono", dim: "dim" })[id] || "";
    }
    function valueOf(id) {
        const c = ch;
        switch (id) {
        case "gate": return db(c.gate_threshold_db || 0) + " dB";
        case "bass": return db(c.bass_db || 0) + " dB";
        case "bright": return db(c.brightness_db || 0) + " dB";
        case "eq": return (c.eq || []).filter(x => x.on).length + " cells";
        case "comp": return (c.comp_ratio || 1).toFixed(c.comp_ratio % 1 ? 1 : 0) + ":1 · " + db(c.comp_threshold_db || 0);
        case "plugins": return plugins.length === 0 ? "None" : plugins.length === 1 ? "1 plugin" : plugins.length + " plugins";
        case "pitch": return app.semitones(c.pitch_semitones || 0);
        case "duck": return db(c.duck_db || 0) + " dB";
        case "limiter": return db(c.limiter_db || 0) + " dB";
        default: return isOn(id) ? "On" : "Off";
        }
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

    // A picture of what a stage does to the sound, w by h, from its settings: the main line and a dashed guide.
    function shapeOf(id, w, h) {
        const c = ch, mid = h / 2, f = n => n.toFixed(1);
        const P = (pts) => pts.map((p, i) => (i ? "L" : "M") + f(p[0]) + " " + f(p[1])).join(" ");
        switch (id) {
        case "gate": {
            const pts = [];
            for (let i = 0; i <= 22; i++)
                pts.push([i * w / 22, i < 6 || i > 17 ? mid : mid - Math.sin(i * 0.9) * h * 0.4 * Math.abs(Math.sin(i * 0.21 + 0.6))]);
            const ty = mid - (1 + Math.max(-80, c.gate_threshold_db || 0) / 80) * (mid - 3);
            return { line: P(pts), guide: P([[0, ty], [w, ty]]) };
        }
        case "bass": {
            const y = mid - Math.max(-12, Math.min(12, c.bass_db || 0)) / 12 * (mid - 4);
            return { line: "M0 " + f(y) + " C" + f(w * 0.27) + " " + f(y) + " " + f(w * 0.36) + " " + f(mid) + " " + f(w) + " " + f(mid), guide: "" };
        }
        case "bright": {
            const y = mid - Math.max(-12, Math.min(12, c.brightness_db || 0)) / 12 * (mid - 4);
            return { line: "M0 " + f(mid) + " C" + f(w * 0.55) + " " + f(mid) + " " + f(w * 0.73) + " " + f(y) + " " + f(w) + " " + f(y), guide: "" };
        }
        case "eq": {
            const n = Math.max(8, Math.round(w / 3));
            const r = app.peqCurve(c.eq || [], n, -1).total;
            const g = c.eq_gain_db || 0;
            const pts = [];
            for (let i = 0; i < r.length; i++) pts.push([i / (r.length - 1) * w, Math.max(1, Math.min(h - 1, mid - (r[i] + g) / 18 * (mid - 3)))]);
            return { line: P(pts), guide: "" };
        }
        case "comp": {
            const thr = Math.max(-60, Math.min(0, c.comp_threshold_db || 0)), ratio = Math.max(1, c.comp_ratio || 1);
            const kx = (thr + 60) / 60 * w, ky = h - 3 - (thr + 60) / 60 * (h - 6);
            return { line: P([[0, h - 3], [kx, ky], [w, ky - (-thr / 60) / ratio * (h - 6)]]), guide: P([[0, h - 3], [w, 3]]) };
        }
        case "plugins": {
            const count = Math.min(4, plugins.length), bw = Math.min(26, (w - 6 * 3) / 4), bh = Math.min(26, h * 0.5), y = mid - bh / 2;
            if (count === 0) return { line: "", guide: "M0 " + f(y) + " h" + f(bw) + " v" + f(bh) + " h" + f(-bw) + " Z" };
            let s = "";
            for (let i = 0; i < count; i++) {
                const x = i * (bw + 6);
                s += "M" + f(x) + " " + f(y) + " h" + f(bw) + " v" + f(bh) + " h" + f(-bw) + " Z ";
                if (i < count - 1) s += "M" + f(x + bw) + " " + f(mid) + " h6 ";
            }
            return { line: s, guide: "" };
        }
        case "pitch": {
            const y = mid - Math.max(-12, Math.min(12, c.pitch_semitones || 0)) / 12 * (mid - 4);
            return { line: P([[0, y], [w, y]]), guide: y !== mid ? P([[0, mid], [w, mid]]) : "" };
        }
        case "duck": {
            const top = h * 0.2, low = top + Math.min(30, -(c.duck_db || 0)) / 30 * (h * 0.6);
            return { line: P([[0, top], [w * 0.27, top], [w * 0.36, low], [w * 0.73, low], [w * 0.82, top], [w, top]]), guide: "" };
        }
        case "limiter": {
            const ky = 3 + Math.min(24, -(c.limiter_db || 0)) / 24 * (h * 0.5), kx = w * (h - 3 - ky) / (h - 6);
            return { line: P([[0, h - 3], [kx, ky], [w, ky]]), guide: P([[0, h - 3], [w, 3]]) };
        }
        case "mono":
            return isOn("mono") ? { line: P([[0, mid - h * 0.25], [w * 0.5, mid], [w, mid]]) + " " + P([[0, mid + h * 0.25], [w * 0.5, mid]]), guide: "" }
                                : { line: P([[0, mid - h * 0.25], [w, mid - h * 0.25]]) + " " + P([[0, mid + h * 0.25], [w, mid + h * 0.25]]), guide: "" };
        case "dim":
            return isOn("dim") ? { line: P([[0, mid - h * 0.2], [w * 0.4, mid - h * 0.2], [w * 0.5, mid + h * 0.15], [w, mid + h * 0.15]]), guide: P([[0, mid - h * 0.2], [w, mid - h * 0.2]]) }
                               : { line: P([[0, mid - h * 0.2], [w, mid - h * 0.2]]), guide: "" };
        }
        return { line: "", guide: "" };
    }

    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onWheel: wheel => wheel.accepted = true }

    // A stage's picture: its line in the channel's colours when on, grey when off, with a faint middle line.
    component Picture: Shape {
        id: pic
        property string stage
        property bool on: true
        property real lineWidth: 2
        readonly property var paths: lens.shapeOf(stage, width, height)
        // Fixed, so the size never follows the drawing (a layout would loop on it).
        implicitWidth: 100
        implicitHeight: 60
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: Qt.alpha(lens.app.ink, 0.06); strokeWidth: 1; fillColor: "transparent"
            PathSvg { path: "M0 " + (pic.height / 2) + " L" + pic.width + " " + (pic.height / 2) }
        }
        ShapePath {
            strokeColor: Qt.alpha(lens.app.ink, 0.35); strokeWidth: 1; fillColor: "transparent"
            strokeStyle: ShapePath.DashLine; dashPattern: [3, 3]
            PathSvg { path: pic.paths.guide }
        }
        ShapePath {
            strokeColor: pic.on ? lens.tint : Qt.alpha(lens.app.ink, 0.3)
            strokeGradient: pic.on ? sweep : null
            strokeWidth: pic.lineWidth; fillColor: "transparent"
            capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
            PathSvg { path: pic.paths.line }
        }
        LinearGradient {
            id: sweep
            x1: 0; y1: 0; x2: pic.width; y2: 0
            GradientStop { position: 0; color: lens.tint }
            GradientStop { position: 1; color: lens.tintEnd }
        }
    }
    // A large on/off button.
    component Big: Rectangle {
        id: big
        property string text
        property bool on: false
        property color onColor: lens.tint
        property bool dot: false
        signal clicked()
        implicitHeight: 48
        radius: lens.app.soft ? 14 : 0
        color: on ? Qt.alpha(onColor, 0.14) : bigMouse.containsMouse ? lens.app.hover : "transparent"
        border.color: on ? Qt.alpha(onColor, 0.6) : dot ? Qt.alpha(onColor, 0.35) : Qt.alpha(lens.app.ink, 0.1)
        Row {
            anchors.centerIn: parent
            spacing: 8
            Rectangle { visible: big.dot; anchors.verticalCenter: parent.verticalCenter; width: 8; height: 8; radius: 4; color: big.onColor }
            Text { text: big.text; color: big.on || big.dot ? big.onColor : lens.app.ink; font.pixelSize: 13; font.weight: big.on ? Font.DemiBold : Font.Normal }
        }
        MouseArea { id: bigMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: big.clicked() }
    }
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
    component Heading: Text {
        color: lens.app.faint
        font.pixelSize: 11
        font.weight: Font.Medium
        font.letterSpacing: 1.2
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

    // ---- Top: back, and who it is ----
    RowLayout {
        id: top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: 20
        anchors.rightMargin: 20
        height: 60
        spacing: 16
        IconButton { app: lens.app; icon: "back"; text: "Field"; onClicked: lens.app.lens = false }
        Text { text: lens.app.tagOf(lens.kind, lens.slot) + " · " + lens.kindName; color: lens.tint; font.family: lens.app.mono; font.pixelSize: 11; font.letterSpacing: 0.9 }
        Text { text: lens.app.nameOf(lens.kind, lens.slot); color: lens.app.ink; font.family: lens.app.display; font.pixelSize: 18; font.weight: Font.DemiBold }
        Text {
            readonly property string what: lens.app.subOf(lens.kind, lens.slot)
            Layout.fillWidth: true
            text: what !== lens.app.nameOf(lens.kind, lens.slot) ? what : ""
            color: lens.app.dim; font.pixelSize: 13; elide: Text.ElideRight
        }
    }
    Rectangle { anchors.top: top.bottom; width: parent.width; height: 1; color: lens.panelEdge }

    Flickable {
        id: page
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: top.bottom
        anchors.bottom: parent.bottom
        anchors.topMargin: 1
        contentWidth: width
        // The stage panel keeps at least 400 px; below that the whole page scrolls.
        contentHeight: Math.max(height, chain.y + chain.height + 20 + 400 + 24)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { width: 5; policy: ScrollBar.AsNeeded }

        readonly property real leftWidth: Math.round(Math.max(320, Math.min(420, width * 0.3)))

        // ---- Left: the dial, mute/solo, where it goes ----
        Rectangle {
            id: side
            x: 24; y: 24
            width: page.leftWidth
            height: page.contentHeight - 48
            radius: lens.app.soft ? 24 : 0
            color: lens.panel
            border.color: lens.panelEdge

            Flickable {
                id: sideScroll
                anchors.fill: parent
                anchors.margins: 1
                contentWidth: width
                contentHeight: sideBody.implicitHeight + 40
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { width: 5; policy: ScrollBar.AsNeeded }
                ColumnLayout {
                    id: sideBody
                    x: 19; y: 19
                    width: sideScroll.width - 38
                    spacing: 18

                    // The dial: drag or scroll to set the level, double-click for 0 dB, right-click to mute.
                    Item {
                        id: dial
                        Layout.alignment: Qt.AlignHCenter
                        readonly property real size: Math.min(sideBody.width, 360)
                        readonly property real k: size / 380
                        readonly property real c: size / 2
                        implicitWidth: size
                        implicitHeight: size
                        readonly property real fraction: Math.max(0, Math.min(1, ((lens.ch.gain_db || 0) + 60) / 72))
                        readonly property real valueAngle: 135 + 270 * fraction
                        readonly property bool muted: !!lens.ch.mute

                        // Tick marks around the outside, a longer one every third.
                        Repeater {
                            model: 28
                            Rectangle {
                                required property int index
                                readonly property bool major: index % 3 === 0
                                readonly property real outer: 182 * dial.k
                                width: major ? 1.5 : 1
                                height: (major ? 12 : 8) * dial.k
                                x: dial.c - width / 2
                                y: dial.c - outer
                                color: Qt.alpha(lens.app.ink, 0.18)
                                transform: Rotation { origin.x: width / 2; origin.y: outer; angle: -135 + index * 10 }
                            }
                        }
                        // The live signal as a ring of bars inside.
                        Repeater {
                            model: 64
                            Rectangle {
                                required property int index
                                readonly property real wobble: 0.35 + 0.65 * Math.abs(Math.sin(index * 0.7 + lens.beat * 0.45) * Math.cos(index * 0.23 - lens.beat * 0.31))
                                readonly property real inner: 112 * dial.k
                                readonly property real length: (2 + lens.level * 16 * wobble) * dial.k
                                width: 3; radius: 1.5
                                height: length
                                x: dial.c - width / 2
                                y: dial.c - inner - length
                                color: lens.tint
                                opacity: dial.muted ? 0.08 : 0.2 + lens.level * wobble * 0.6
                                transform: Rotation { origin.x: 1.5; origin.y: inner + length; angle: index * 360 / 64 }
                            }
                        }
                        Shape {
                            anchors.fill: parent
                            preferredRendererType: Shape.CurveRenderer
                            ShapePath {
                                strokeColor: Qt.alpha(lens.app.ink, 0.07); strokeWidth: 14 * dial.k; fillColor: "transparent"; capStyle: ShapePath.RoundCap
                                PathAngleArc { centerX: dial.c; centerY: dial.c; radiusX: 150 * dial.k; radiusY: 150 * dial.k; startAngle: 135; sweepAngle: 270 }
                            }
                            ShapePath {
                                strokeColor: dial.muted ? lens.app.faint : lens.tint
                                strokeGradient: dial.muted ? null : dialSweep
                                strokeWidth: 14 * dial.k; fillColor: "transparent"; capStyle: ShapePath.RoundCap
                                PathAngleArc { centerX: dial.c; centerY: dial.c; radiusX: 150 * dial.k; radiusY: 150 * dial.k; startAngle: 135; sweepAngle: Math.max(0.5, 270 * dial.fraction) }
                            }
                            LinearGradient {
                                id: dialSweep
                                x1: 0; y1: dial.size; x2: dial.size; y2: 0
                                GradientStop { position: 0; color: lens.tint }
                                GradientStop { position: 1; color: lens.tintEnd }
                            }
                        }
                        Rectangle {
                            width: 22 * dial.k; height: width; radius: width / 2
                            x: dial.c + 150 * dial.k * Math.cos(dial.valueAngle * Math.PI / 180) - width / 2
                            y: dial.c + 150 * dial.k * Math.sin(dial.valueAngle * Math.PI / 180) - height / 2
                            color: lens.app.ink
                        }
                        Column {
                            anchors.centerIn: parent
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: dial.muted ? "Muted" : lens.db(lens.ch.gain_db || 0)
                                color: dial.muted ? lens.app.danger : lens.app.ink
                                font.family: lens.app.mono; font.pixelSize: Math.round(64 * dial.k); font.weight: Font.Medium; font.letterSpacing: -2 * dial.k
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                visible: !dial.muted
                                text: lens.peak > 0.00001 ? "dB · peak " + lens.db(20 * Math.log10(lens.peak)) : "dB"
                                color: lens.app.dim; font.pixelSize: 13
                            }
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

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Big { Layout.fillWidth: true; text: "Mute"; on: !!lens.ch.mute; onColor: lens.app.danger; onClicked: lens.set(s => s.mute = !s.mute) }
                        Big { visible: !lens.isBus; Layout.fillWidth: true; text: "Solo"; on: !!lens.ch.solo; onColor: lens.app.warning; onClicked: lens.set(s => s.solo = !s.solo) }
                        Big {
                            visible: lens.isBus
                            Layout.fillWidth: true
                            dot: true
                            text: lens.recording ? "Recording " + lens.app.elapsed(lens.app.clock - (lens.app.recordingSince[lens.ch.label] || lens.app.clock)) : "Record"
                            on: lens.recording
                            onColor: lens.app.danger
                            onClicked: lens.app.recordBus(lens.slot, !lens.recording)
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        Heading { text: lens.isBus ? "SOURCES" : "SENDS" }
                        GridLayout {
                            Layout.fillWidth: true
                            columns: 2
                            columnSpacing: 8
                            rowSpacing: 8
                            Repeater {
                                model: lens.links
                                Rectangle {
                                    id: link
                                    required property var modelData
                                    readonly property color hue: lens.linkColor(modelData)
                                    readonly property bool on: modelData.on
                                    Layout.fillWidth: true
                                    Layout.preferredWidth: 100
                                    implicitHeight: 56
                                    radius: lens.app.soft ? 14 : 0
                                    color: on ? Qt.alpha(link.hue, 0.1) : linkMouse.containsMouse ? lens.app.hover : "transparent"
                                    border.color: on ? Qt.alpha(link.hue, 0.6) : Qt.alpha(lens.app.ink, 0.07)
                                    Row {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.leftMargin: 14
                                        anchors.rightMargin: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 10
                                        Text { id: linkTag; text: lens.app.tagOf(link.modelData.kind, link.modelData.index); color: link.on ? link.hue : lens.app.faint; font.family: lens.app.mono; font.pixelSize: 11; anchors.verticalCenter: parent.verticalCenter }
                                        Text { width: parent.width - linkTag.width - 10; text: lens.app.nameOf(link.modelData.kind, link.modelData.index); color: link.on ? lens.app.ink : lens.app.faint; font.pixelSize: 13; elide: Text.ElideRight; anchors.verticalCenter: parent.verticalCenter }
                                    }
                                    MouseArea { id: linkMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: lens.flip(link.modelData) }
                                }
                            }
                        }
                    }

                    ColumnLayout {
                        visible: lens.playing.length > 0
                        Layout.fillWidth: true
                        spacing: 10
                        Heading { text: "PLAYING HERE" }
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
        }

        // ---- Right: the chain ----
        Item {
            id: right
            x: side.x + side.width + 24
            y: 24
            width: page.width - x - 24
            height: page.contentHeight - 48
        }
        Heading { id: chainHead; x: right.x; y: right.y; text: "CHAIN" }
        // The tiles share each row evenly; as many to a row as fit at 80 px or more, the rest wrap.
        Item {
            id: chain
            x: right.x
            y: chainHead.y + chainHead.height + 12
            width: right.width
            readonly property int perRow: Math.max(1, Math.min(lens.stages.length, Math.floor((width + 10) / (80 + 10))))
            readonly property real tileWidth: Math.floor((width - (perRow - 1) * 10) / perRow)
            readonly property int rows: Math.ceil(lens.stages.length / perRow)
            height: rows * 170 + (rows - 1) * 10
            // The thread the sound follows, behind the first row.
            Rectangle {
                x: 20; y: 80
                width: Math.min(chain.perRow, lens.stages.length) * (chain.tileWidth + 10) - 50
                height: 1
                opacity: 0.5
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: lens.tint }
                    GradientStop { position: 1; color: lens.tintEnd }
                }
            }
            Repeater {
                model: lens.stages
                Rectangle {
                    id: tile
                    required property string modelData
                    required property int index
                    readonly property bool on: lens.isOn(modelData)
                    readonly property bool current: lens.stage === modelData
                    x: (index % chain.perRow) * (chain.tileWidth + 10)
                    y: Math.floor(index / chain.perRow) * 180
                    width: chain.tileWidth
                    height: 170
                    radius: lens.app.soft ? 18 : 0
                    color: Qt.tint(lens.app.bg, current ? Qt.alpha(lens.tint, 0.13) : on ? Qt.alpha(lens.tint, 0.06) : tileMouse.containsMouse ? lens.app.hover : "transparent")
                    border.width: current ? 2 : 1
                    border.color: current ? lens.tint : on ? Qt.alpha(lens.tint, 0.45) : Qt.alpha(lens.app.ink, 0.08)
                    Row {
                        x: 13; y: 14
                        spacing: 6
                        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 7; height: 7; radius: 3.5; color: tile.on ? lens.tint : Qt.alpha(lens.app.ink, 0.2) }
                        Text { text: lens.names[tile.modelData]; color: lens.app.ink; font.pixelSize: 13; font.weight: Font.DemiBold }
                    }
                    Picture {
                        x: 12; y: 44
                        width: tile.width - 24
                        height: 76
                        stage: tile.modelData
                        on: tile.on
                    }
                    Text {
                        x: 13; y: 136
                        width: tile.width - 26
                        text: lens.valueOf(tile.modelData)
                        color: tile.on ? lens.tint : lens.app.dim
                        font.family: lens.app.mono; font.pixelSize: 12
                        elide: Text.ElideRight
                    }
                    MouseArea { id: tileMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: lens.pick(tile.modelData) }
                }
            }
        }

        // ---- Under the chain: the picked stage ----
        Rectangle {
            id: detail
            x: right.x
            y: chain.y + chain.height + 20
            width: right.width
            height: page.contentHeight - y - 24
            radius: lens.app.soft ? 24 : 0
            color: lens.panel
            border.color: lens.panelEdge

            PeqEditor {
                visible: lens.stage === "eq"
                anchors.fill: parent
                anchors.margins: 22
                app: lens.app
                embedded: true
                compact: true
                kind: lens.kind
                index: lens.slot
                stroke: lens.tint
                strokeEnd: lens.tintEnd
            }
            Loader {
                active: lens.stage !== "eq"
                anchors.fill: parent
                anchors.margins: 22
                sourceComponent: stagePanel
            }
        }
    }

    // The controls of one stage, with its picture drawn large.
    Component {
        id: stagePanel
        ColumnLayout {
            id: sp
            readonly property string id_: lens.stage
            readonly property string key: lens.switchOf(id_)
            spacing: 16
            RowLayout {
                Layout.fillWidth: true
                spacing: 12
                Heading { Layout.fillWidth: true; text: lens.longNames[sp.id_] || "" }
                Text { text: lens.valueOf(sp.id_); color: lens.isOn(sp.id_) ? lens.tint : lens.app.dim; font.family: lens.app.mono; font.pixelSize: 13 }
                Toggle { visible: sp.key !== ""; app: lens.app; checked: lens.isOn(sp.id_); onToggled: lens.set(s => s[sp.key] = !s[sp.key]) }
            }
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 80
                Layout.maximumHeight: 220
                Picture {
                    anchors.fill: parent
                    stage: sp.id_
                    on: lens.isOn(sp.id_)
                    lineWidth: 3
                }
            }
            Loader {
                Layout.fillWidth: true
                sourceComponent: ({ gate: gateControls, bass: bassControls, bright: brightControls, comp: compControls, plugins: pluginControls,
                                    pitch: pitchControls, duck: duckControls, limiter: limiterControls })[sp.id_] || null
            }
            Item { Layout.fillHeight: true }
        }
    }
    component Controls: GridLayout {
        columns: width >= 760 ? 3 : 2
        uniformCellWidths: true
        columnSpacing: 24
        rowSpacing: 14
    }
    Component {
        id: gateControls
        Controls {
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Opens above"; from: -80; to: 0; resetValue: -45; value: lens.ch.gate_threshold_db || 0; onMoved: v => lens.set(s => s.gate_threshold_db = v) }
        }
    }
    Component {
        id: bassControls
        Controls {
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Bass"; value: lens.ch.bass_db || 0; onMoved: v => lens.set(s => s.bass_db = v) }
        }
    }
    Component {
        id: brightControls
        Controls {
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Brightness"; value: lens.ch.brightness_db || 0; onMoved: v => lens.set(s => s.brightness_db = v) }
        }
    }
    Component {
        id: compControls
        Controls {
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Threshold"; from: -60; to: 0; resetValue: -18; value: lens.ch.comp_threshold_db || 0; onMoved: v => lens.set(s => s.comp_threshold_db = v) }
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Ratio"; from: 1; to: 20; resetValue: 3; format: v => v.toFixed(1) + " : 1"; value: lens.ch.comp_ratio || 1; onMoved: v => lens.set(s => s.comp_ratio = v) }
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Make-up gain"; from: 0; to: 24; resetValue: 0; value: lens.ch.comp_makeup_db || 0; onMoved: v => lens.set(s => s.comp_makeup_db = v) }
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Attack"; from: 0.5; to: 200; step: 0.5; resetValue: 10; format: v => v.toFixed(1) + " ms"; value: lens.ch.comp_attack_ms || 10; onMoved: v => lens.set(s => s.comp_attack_ms = v) }
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Release"; from: 10; to: 1000; step: 5; resetValue: 120; format: v => Math.round(v) + " ms"; value: lens.ch.comp_release_ms || 120; onMoved: v => lens.set(s => s.comp_release_ms = v) }
            Reduction { label: "Turning down"; amount: lens.reduction }
        }
    }
    Component {
        id: pluginControls
        ColumnLayout {
            spacing: 8
            Repeater {
                model: lens.plugins
                Text { required property var modelData; Layout.fillWidth: true; text: modelData.name; color: modelData.on === false ? lens.app.dim : lens.app.ink; font.pixelSize: 13; elide: Text.ElideRight }
            }
            TextButton { Layout.alignment: Qt.AlignLeft; app: lens.app; text: lens.plugins.length > 0 ? "Edit plugins" : "Add plugins"; onClicked: { lens.app.lens = false; lens.app.openRack(lens.kind, lens.slot); } }
        }
    }
    Component {
        id: pitchControls
        Controls {
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Pitch"; format: lens.app.semitones; value: lens.ch.pitch_semitones || 0; onMoved: v => lens.set(s => s.pitch_semitones = v) }
            RowLayout {
                Layout.fillWidth: true
                Text { Layout.fillWidth: true; text: "Hear my natural voice"; color: lens.app.dim; font.pixelSize: 12; wrapMode: Text.WordWrap }
                Toggle { app: lens.app; checked: !!lens.ch.a_hears_dry; onToggled: lens.set(s => s.a_hears_dry = !s.a_hears_dry) }
            }
        }
    }
    Component {
        id: duckControls
        Controls {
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
        id: limiterControls
        Controls {
            ToneSlider { Layout.fillWidth: true; app: lens.app; label: "Ceiling"; from: -24; to: 0; resetValue: -1; value: lens.ch.limiter_db || 0; onMoved: v => lens.set(s => s.limiter_db = v) }
            Reduction { label: "Limiting"; amount: lens.reduction }
        }
    }
}
