import QtQuick
import QtQuick.Shapes

// Orbit: the mixer page drawn as sources on the left and outputs on the right, joined by a beam for every route.
// The picked source's beams are bright and carry moving dots; the rest stay faint. A group can be folded into
// one node. Everything here reads and writes the same settings as the strips (app.cfg through app.change).
Item {
    id: view
    required property var app

    readonly property var folded: app.ui.folded || []
    readonly property color inColor: app.dark ? app.ember : Qt.darker(app.ember, 1.7)
    readonly property color aColor: app.accent
    readonly property color bColor: app.accentEnd

    // The groups on each side, in order, as { id, label, kind, color, members: [index...] }.
    readonly property var inGroups: {
        const g = [];
        if (app.showInputs) g.push({ id: "hw", label: "HARDWARE", kind: "strip", color: inColor, members: app.hwIdx });
        if (app.showVirtual) g.push({ id: "virt", label: "VIRTUAL", kind: "strip", color: inColor, members: app.virtIdx });
        return g;
    }
    readonly property var outGroups: app.showOutputs ? [
        { id: "a", label: "LISTEN", kind: "bus", color: aColor, members: app.aIdx },
        { id: "b", label: "SEND", kind: "bus", color: bColor, members: app.bIdx }
    ] : []

    // Where everything sits in a column `height` tall: group headers and nodes, each node `step` apart.
    // A folded group is a single node. Returns { heads: [{group, y}], nodes: [{group, members, index, cy}], size }.
    function layout(groups, height, foldedIds) {
        const top = 18, bottom = 18, head = 30, gap = 14;
        let count = 0;
        for (const g of groups) count += foldedIds.indexOf(g.id) >= 0 ? 1 : g.members.length;
        const avail = Math.max(0, height - top - bottom - groups.length * head - Math.max(0, groups.length - 1) * gap);
        const step = count > 0 ? Math.min(150, avail / count) : 0;
        const size = Math.round(Math.max(36, Math.min(88, step - 14)));
        let y = top + Math.max(0, (avail - step * count) / 2);
        const heads = [], nodes = [];
        groups.forEach((g, gi) => {
            if (gi > 0) y += gap;
            heads.push({ group: g, y: y });
            y += head;
            if (foldedIds.indexOf(g.id) >= 0) {
                nodes.push({ group: g, members: g.members, index: -1, cy: y + step / 2 });
                y += step;
            } else {
                for (const i of g.members) { nodes.push({ group: g, members: [i], index: i, cy: y + step / 2 }); y += step; }
            }
        });
        return { heads: heads, nodes: nodes, size: size };
    }
    readonly property var inCol: layout(inGroups, height, folded)
    readonly property var outCol: layout(outGroups, height, folded)
    // Both columns use the smaller node size, so a side with few channels doesn't dwarf the other.
    readonly property real size: Math.min(inCol.size, outCol.size)
    readonly property real labelRoom: 178
    readonly property real inX: Math.max(labelRoom + size / 2, width * 0.2)
    readonly property real outX: Math.min(width - labelRoom - size / 2, width * 0.8)

    function fold(id) {
        app.setUi(u => {
            const f = (u.folded || []).slice();
            const at = f.indexOf(id);
            if (at >= 0) f.splice(at, 1); else f.push(id);
            u.folded = f;
        });
    }
    // The live level of channels, 0-1: the loudest of them (as the meters show it).
    function levelOf(kind, members) {
        const m = kind === "bus" ? app.meters.buses : app.meters.strips;
        let peak = 0;
        for (const i of members) { const p = m && m[i]; if (p) peak = Math.max(peak, p[0], p[1]); }
        return peak > 0.00001 ? Math.max(0, Math.min(1, (20 * Math.log10(peak) + 60) / 60)) : 0;
    }
    function channel(kind, i) { return (kind === "bus" ? app.cfg.buses[i] : app.cfg.strips[i]) || app.blank; }
    function routed(strip, bus) { return !!(channel("strip", strip).routes || [])[bus]; }
    function toggleRoute(strip, bus) { app.change(c => c.strips[strip].routes[bus] = !c.strips[strip].routes[bus]); }
    function setGain(kind, i, v) { app.change(c => (kind === "bus" ? c.buses[i] : c.strips[i]).gain_db = v); }
    function toggleMute(kind, i) { app.change(c => { const ch = kind === "bus" ? c.buses[i] : c.strips[i]; ch.mute = !ch.mute; }); }
    // The line under a source's name: the programs playing into a virtual input, else what it is connected to.
    function subOf(kind, i) {
        const ch = channel(kind, i);
        if (kind === "strip" && ch.virtual_input) {
            const here = app.streams.filter(s => s.target === app.slug(ch.label)).map(s => s.name);
            if (here.length > 0) return here.join(", ");
        }
        return app.subOf(kind, i);
    }

    // Something is picked and lit up. A click on empty space puts everything out (and the dots stop).
    property bool lit: true
    function pick(kind, index) { lit = true; app.pickChannel(kind, index); }
    function unpick() { if (!lit) return; lit = false; if (app.inspShown) app.closeInspector(); }
    readonly property bool selIsStrip: lit && app.sel.kind === "strip"
    readonly property bool selIsBus: lit && app.sel.kind === "bus"
    // Moves the dots along the picked source's beams; runs only while they can be seen.
    property real phase: 0
    NumberAnimation on phase {
        from: 0; to: 1; duration: 1800; loops: Animation.Infinite
        running: view.app.anim && view.app.awake && view.visible && Qt.application.state === Qt.ApplicationActive && view.beams.some(b => b.mine)
    }
    // The beams: one per (source node, output node) pair with at least one route between their channels.
    readonly property var beams: {
        const out = [];
        for (const a of inCol.nodes) for (const b of outCol.nodes) {
            let n = 0;
            for (const s of a.members) for (const o of b.members) if (routed(s, o)) n++;
            if (n === 0) continue;
            // Lit: the beams leaving the picked source, or the beams reaching the picked output.
            const mine = selIsStrip && a.members.indexOf(app.sel.index) >= 0 || selIsBus && b.members.indexOf(app.sel.index) >= 0;
            out.push({ from: a, to: b, count: n, mine: mine });
        }
        // The picked source's beams last, so they are drawn on top.
        out.sort((p, q) => (p.mine ? 1 : 0) - (q.mine ? 1 : 0));
        return out;
    }

    MouseArea { anchors.fill: parent; onClicked: view.unpick() }

    // ---- Beams ----
    Repeater {
        model: view.beams
        Shape {
            id: beam
            required property var modelData
            readonly property bool mine: modelData.mine
            readonly property real x1: view.inX + view.size / 2
            readonly property real y1: modelData.from.cy
            readonly property real x2: view.outX - view.size / 2
            readonly property real y2: modelData.to.cy
            readonly property real mid: (x1 + x2) / 2
            readonly property real level: view.levelOf("strip", modelData.from.members)
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            opacity: mine ? 0.55 + level * 0.45 : 0.22 + level * 0.25
            // A wide soft glow under the picked source's beams.
            ShapePath {
                strokeColor: beam.mine ? Qt.alpha(beam.modelData.to.group.color, 0.18) : "transparent"
                strokeWidth: 10
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                startX: beam.x1; startY: beam.y1
                PathCubic { x: beam.x2; y: beam.y2; control1X: beam.mid; control1Y: beam.y1; control2X: beam.mid; control2Y: beam.y2 }
            }
            ShapePath {
                strokeColor: beam.modelData.to.group.color
                strokeWidth: beam.mine ? 2.5 : Math.min(6, 1.2 + (beam.modelData.count - 1) * 0.9)
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                startX: beam.x1; startY: beam.y1
                PathCubic { x: beam.x2; y: beam.y2; control1X: beam.mid; control1Y: beam.y1; control2X: beam.mid; control2Y: beam.y2 }
            }
            // Dots riding the picked source's beams, so you can see which way the sound goes.
            Repeater {
                model: beam.mine && view.app.anim ? 3 : 0
                Rectangle {
                    id: dot
                    required property int index
                    width: 6; height: 6; radius: 3
                    color: Qt.lighter(beam.modelData.to.group.color, 1.3)
                    x: follow.x - 3
                    y: follow.y - 3
                    PathInterpolator {
                        id: follow
                        progress: (view.phase + dot.index / 3) % 1
                        path: Path {
                            startX: beam.x1; startY: beam.y1
                            PathCubic { x: beam.x2; y: beam.y2; control1X: beam.mid; control1Y: beam.y1; control2X: beam.mid; control2Y: beam.y2 }
                        }
                    }
                }
            }
        }
    }

    // The beam being dragged out of a source.
    Shape {
        id: drag
        anchors.fill: parent
        visible: false
        preferredRendererType: Shape.CurveRenderer
        property real x1: 0
        property real y1: 0
        property real x2: 0
        property real y2: 0
        property color tint: view.inColor
        ShapePath {
            strokeColor: drag.tint
            strokeWidth: 2.5
            strokeStyle: ShapePath.DashLine
            dashPattern: [2, 3]
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            startX: drag.x1; startY: drag.y1
            PathCubic { x: drag.x2; y: drag.y2; control1X: (drag.x1 + drag.x2) / 2; control1Y: drag.y1; control2X: (drag.x1 + drag.x2) / 2; control2Y: drag.y2 }
        }
    }
    // The output node under a point (view coordinates), or null.
    function outputAt(x, y) {
        for (const n of outCol.nodes) if (n.index >= 0 && Math.hypot(x - outX, y - n.cy) <= size / 2 + 8) return n;
        return null;
    }
    property int hotBus: -1

    // ---- Group headers: name, count, fold, and + to add one ----
    component Head: Item {
        id: head
        required property var modelData
        property bool onLeft: true
        readonly property var g: modelData.group
        readonly property bool isFolded: view.folded.indexOf(g.id) >= 0
        readonly property bool canAdd: g.members.length < view.app.limits[g.id]
        y: modelData.y
        width: 240
        height: 26
        Row {
            anchors.verticalCenter: parent.verticalCenter
            anchors.right: head.onLeft ? parent.right : undefined
            anchors.left: head.onLeft ? undefined : parent.left
            layoutDirection: head.onLeft ? Qt.LeftToRight : Qt.RightToLeft
            spacing: 6
            Rectangle {
                visible: head.canAdd && !head.isFolded
                width: 22; height: 22; radius: 11
                color: addMouse.containsMouse ? view.app.hover : "transparent"
                Icon { anchors.centerIn: parent; name: "plus"; width: 11; height: 11; color: addMouse.containsMouse ? view.app.ink : view.app.faint }
                MouseArea { id: addMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: view.app.addChannel(head.g.id) }
            }
            Rectangle {
                width: foldRow.implicitWidth + 12; height: 22; radius: 11
                color: foldMouse.containsMouse ? view.app.hover : "transparent"
                Row {
                    id: foldRow
                    anchors.centerIn: parent
                    spacing: 6
                    Text { text: head.g.label + " · " + head.g.members.length; color: view.app.faint; font.pixelSize: 11; font.weight: Font.Medium; font.letterSpacing: 1.2 }
                    Icon { anchors.verticalCenter: parent.verticalCenter; name: "chev"; rotation: head.isFolded ? 0 : 90; width: 11; height: 11; color: view.app.faint }
                }
                MouseArea { id: foldMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: view.fold(head.g.id) }
            }
        }
    }
    Repeater { model: view.inCol.heads; Head { x: view.inX + view.size / 2 - width; onLeft: true } }
    Repeater { model: view.outCol.heads; Head { x: view.outX - view.size / 2; onLeft: false } }

    // ---- Sources ----
    Repeater {
        model: view.inCol.nodes
        OrbitNode {
            id: src
            required property var modelData
            readonly property bool bundle: modelData.index < 0
            readonly property var ch: view.channel("strip", modelData.index)
            app: view.app
            side: "in"
            size: view.size
            x: view.inX - size / 2
            y: modelData.cy - size / 2
            color: modelData.group.color
            count: bundle ? modelData.members.length : 0
            tag: bundle ? "" : view.app.tagOf("strip", modelData.index)
            name: bundle ? (modelData.group.id === "hw" ? "Hardware inputs" : "Virtual inputs") : view.app.nameOf("strip", modelData.index)
            sub: bundle ? "" : view.subOf("strip", modelData.index)
            gain: ch.gain_db || 0
            muted: !!ch.mute
            level: view.levelOf("strip", modelData.members)
            selected: !bundle && view.lit && view.app.sel.kind === "strip" && view.app.sel.index === modelData.index
            onPicked: bundle ? view.fold(modelData.group.id) : view.pick("strip", modelData.index)
            onGainMoved: v => view.setGain("strip", modelData.index, v)
            onMuteToggled: view.toggleMute("strip", modelData.index)
            onPatchMoved: (px, py) => {
                const p = mapToItem(view, px, py);
                drag.x1 = view.inX + size / 2; drag.y1 = modelData.cy; drag.x2 = p.x; drag.y2 = p.y;
                const hit = view.outputAt(p.x, p.y);
                view.hotBus = hit ? hit.index : -1;
                drag.tint = hit ? hit.group.color : view.inColor;
                drag.visible = true;
            }
            onPatchDropped: (px, py) => {
                const p = mapToItem(view, px, py);
                const hit = view.outputAt(p.x, p.y);
                if (hit) view.toggleRoute(modelData.index, hit.index);
                drag.visible = false; view.hotBus = -1;
            }
            onPatchCancelled: { drag.visible = false; view.hotBus = -1; }
        }
    }

    // ---- Outputs ----
    Repeater {
        model: view.outCol.nodes
        OrbitNode {
            id: out
            required property var modelData
            readonly property bool bundle: modelData.index < 0
            readonly property var ch: view.channel("bus", modelData.index)
            // While a source is picked, an output it reaches says so.
            readonly property bool gets: !bundle && view.selIsStrip && view.routed(view.app.sel.index, modelData.index)
            app: view.app
            side: "out"
            size: view.size
            x: view.outX - size / 2
            y: modelData.cy - size / 2
            color: modelData.group.color
            count: bundle ? modelData.members.length : 0
            tag: bundle ? "" : view.app.tagOf("bus", modelData.index)
            name: bundle ? (modelData.group.id === "a" ? "Listen outputs" : "Send outputs") : view.app.nameOf("bus", modelData.index)
            // An output without a name of its own is called after its device; don't say it twice.
            readonly property string device: view.app.subOf("bus", modelData.index)
            sub: bundle ? "" : gets ? "gets " + view.app.nameOf("strip", view.app.sel.index) : device === name ? "" : device
            subColor: gets ? modelData.group.color : view.app.faint
            gain: ch.gain_db || 0
            muted: !!ch.mute
            level: view.levelOf("bus", modelData.members)
            hot: !bundle && view.hotBus === modelData.index
            selected: !bundle && view.lit && (view.app.sel.kind === "bus" && view.app.sel.index === modelData.index || gets)
            onPicked: bundle ? view.fold(modelData.group.id) : view.pick("bus", modelData.index)
            onGainMoved: v => view.setGain("bus", modelData.index, v)
            onMuteToggled: view.toggleMute("bus", modelData.index)
        }
    }
}
