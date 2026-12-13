import QtQuick
import QtQuick.Shapes

// One source or output in Orbit: a ring that shows (and sets) its level, with its live signal glowing behind.
// Click selects it, drag on the ring or scroll sets the level, double-click goes back to 0 dB, right-click mutes.
// On a source, a drag from the middle draws a beam: drop it on an output to patch or unpatch the two.
// A folded group is one node (`count` > 0): a click unfolds it.
Item {
    id: node
    required property var app
    property string side: "in"          // "in": label on the left; "out": label on the right
    property string tag: ""
    property string name: ""
    property string sub: ""
    property color subColor: app.faint
    property color color: app.accent
    property real gain: 0
    property bool muted: false
    property real level: 0              // 0-1, the live signal
    property bool selected: false
    property bool hot: false            // a beam is being dragged over this output
    property int count: 0               // > 0: a folded group of this many
    property bool canPatch: side === "in" && count === 0
    property real size: 64
    readonly property real from: -60
    readonly property real to: 12

    signal picked()
    signal gainMoved(real value)
    signal muteToggled()
    signal patchMoved(real x, real y)   // in this node's coordinates
    signal patchDropped(real x, real y)
    signal patchCancelled()

    width: size
    height: size

    function clamped(v) { return Math.round(Math.max(from, Math.min(to, v)) * 2) / 2; }
    function db(v) { return (v > 0 ? "+" : v < 0 ? "−" : "") + Math.abs(v).toFixed(1); }
    readonly property real fraction: Math.max(0, Math.min(1, (gain - from) / (to - from)))
    readonly property color ringColor: muted ? app.faint : color

    // The live signal: a soft disc behind the ring that swells and brightens with the level.
    Rectangle {
        anchors.centerIn: parent
        width: node.size * (0.9 + node.level * 0.45)
        height: width
        radius: width / 2
        color: node.ringColor
        opacity: node.muted ? 0 : 0.05 + node.level * 0.32
    }
    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: Qt.tint(node.app.bg, Qt.alpha(node.app.ink, node.app.dark ? 0.04 : 0.02))
        border.width: node.selected || node.hot ? 2 : 1
        border.color: node.hot ? node.color : node.selected ? node.ringColor : node.app.line
    }
    // The level ring: a 270° track with the gain drawn over it.
    Shape {
        id: ring
        anchors.fill: parent
        anchors.margins: 5
        preferredRendererType: Shape.CurveRenderer
        readonly property real r: width / 2 - 2
        ShapePath {
            strokeColor: Qt.alpha(node.app.ink, 0.10)
            strokeWidth: node.size >= 56 ? 4 : 3
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            PathAngleArc { centerX: ring.width / 2; centerY: ring.height / 2; radiusX: ring.r; radiusY: ring.r; startAngle: 135; sweepAngle: 270 }
        }
        ShapePath {
            strokeColor: node.count > 0 ? Qt.alpha(node.color, 0.55) : node.ringColor
            strokeWidth: node.size >= 56 ? 4 : 3
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            PathAngleArc { centerX: ring.width / 2; centerY: ring.height / 2; radiusX: ring.r; radiusY: ring.r; startAngle: 135; sweepAngle: node.count > 0 ? 270 : Math.max(0.5, 270 * node.fraction) }
        }
    }
    Column {
        anchors.centerIn: parent
        spacing: 0
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: node.count > 0 ? "×" + node.count : node.tag
            color: node.muted ? node.app.faint : node.color
            font.family: node.app.mono
            font.pixelSize: node.size >= 56 ? 11 : 10
            font.weight: Font.DemiBold
        }
        Text {
            visible: node.size >= 60 && node.count === 0
            anchors.horizontalCenter: parent.horizontalCenter
            text: node.muted ? "MUTE" : node.db(node.gain)
            color: node.muted ? node.app.danger : node.app.ink
            font.family: node.app.mono
            font.pixelSize: node.size >= 72 ? 14 : 12
        }
    }

    // Name and what it is connected to, beside the node.
    Column {
        anchors.verticalCenter: parent.verticalCenter
        anchors.right: node.side === "in" ? parent.left : undefined
        anchors.left: node.side === "out" ? parent.right : undefined
        anchors.rightMargin: 14
        anchors.leftMargin: 14
        width: 150
        spacing: 2
        Text {
            width: parent.width
            horizontalAlignment: node.side === "in" ? Text.AlignRight : Text.AlignLeft
            text: node.name
            color: node.muted ? node.app.dim : node.app.ink
            font.family: node.app.display
            font.pixelSize: node.size >= 56 ? 15 : 13
            font.weight: Font.DemiBold
            elide: Text.ElideRight
        }
        Text {
            visible: text !== ""
            width: parent.width
            horizontalAlignment: node.side === "in" ? Text.AlignRight : Text.AlignLeft
            text: node.sub
            color: node.subColor
            font.pixelSize: 11
            elide: Text.ElideRight
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: mode === "patch" ? Qt.CrossCursor : Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        property string mode: ""        // "", "gain", "patch"
        property real startX: 0
        property real startY: 0
        property real startGain: 0
        property bool moved: false
        function inRing(x, y) { return Math.hypot(x - width / 2, y - height / 2) > node.size * 0.34; }
        onPressed: mouse => {
            if (mouse.button !== Qt.LeftButton) return;
            startX = mouse.x; startY = mouse.y; startGain = node.gain; moved = false;
            mode = node.count > 0 ? "" : node.canPatch && !inRing(mouse.x, mouse.y) ? "patch" : "gain";
        }
        onPositionChanged: mouse => {
            if (!pressed || mode === "") return;
            if (!moved && Math.hypot(mouse.x - startX, mouse.y - startY) < 4) return;
            moved = true;
            if (mode === "gain") node.gainMoved(node.clamped(startGain + ((mouse.x - startX) - (mouse.y - startY)) * 0.25));
            else node.patchMoved(mouse.x, mouse.y);
        }
        onReleased: mouse => {
            if (mouse.button === Qt.RightButton) { if (node.count === 0) node.muteToggled(); return; }
            if (mode === "patch" && moved) node.patchDropped(mouse.x, mouse.y);
            else if (!moved) node.picked();
            mode = "";
        }
        onCanceled: { if (mode === "patch") node.patchCancelled(); mode = ""; }
        onDoubleClicked: mouse => { if (mouse.button === Qt.LeftButton && node.count === 0) node.gainMoved(0); }
        onWheel: wheel => { if (node.count === 0) node.gainMoved(node.clamped(node.gain + (wheel.angleDelta.y > 0 ? 1 : -1))); }
    }
}
