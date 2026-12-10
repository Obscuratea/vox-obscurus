import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic

// One control of a plugin in the rack: a switch, a choice or a slider, as the plugin describes it.
Item {
    id: cell
    required property var view
    required property var p
    readonly property real value: cell.view.valueOf(p)
    Layout.fillWidth: true
    Layout.preferredWidth: 260
    Layout.preferredHeight: 36

    // A switch
    RowLayout {
        visible: cell.p.kind === "toggle"
        anchors.fill: parent
        spacing: 8
        Text {
            Layout.fillWidth: true
            text: cell.p.name
            color: cell.view.app.dim
            font.pixelSize: 11
            elide: Text.ElideRight
        }
        Toggle {
            app: cell.view.app
            checked: cell.value > (cell.p.min + cell.p.max) / 2
            onToggled: cell.view.setParam(cell.p.symbol, checked ? cell.p.min : cell.p.max)
        }
    }
    // A choice
    RowLayout {
        visible: cell.p.kind === "pick"
        anchors.fill: parent
        spacing: 8
        Text {
            Layout.fillWidth: true
            text: cell.p.name
            color: cell.view.app.dim
            font.pixelSize: 11
            elide: Text.ElideRight
        }
        TextButton {
            id: pickButton
            app: cell.view.app
            implicitHeight: 28
            Layout.maximumWidth: 170
            readonly property var chosen: {
                let best = null;
                for (const o of cell.p.options) if (best === null || Math.abs(o.value - cell.value) < Math.abs(best.value - cell.value)) best = o;
                return best;
            }
            text: (chosen ? chosen.label : "") + "  ▾"
            onClicked: pickMenu.open()
            Popup {
                id: pickMenu
                y: pickButton.height + 4
                x: pickButton.width - width
                width: 220
                height: Math.min(implicitHeight, 320)
                padding: 6
                background: Rectangle { radius: cell.view.app.soft ? 12 : 0; color: Qt.tint(cell.view.app.bg, Qt.alpha(cell.view.app.ink, 0.06)); border.color: cell.view.app.line2 }
                contentItem: ListView {
                    implicitHeight: contentHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: cell.p.options
                    delegate: Rectangle {
                        id: option
                        required property var modelData
                        width: ListView.view.width
                        height: 28
                        radius: cell.view.app.soft ? 8 : 0
                        color: optionMouse.containsMouse ? cell.view.app.hover : "transparent"
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            x: 10
                            width: parent.width - 20
                            text: option.modelData.label
                            elide: Text.ElideRight
                            color: pickButton.chosen && pickButton.chosen.value === option.modelData.value ? cell.view.app.accent : cell.view.app.ink
                            font.pixelSize: 12
                        }
                        MouseArea {
                            id: optionMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { cell.view.setParam(cell.p.symbol, option.modelData.value); pickMenu.close(); }
                        }
                    }
                }
            }
        }
    }
    // A range
    ToneSlider {
        visible: cell.p.kind === "int" || cell.p.kind === "float"
        anchors.fill: parent
        app: cell.view.app
        label: cell.p.name
        readonly property bool logScale: cell.view.isLog(cell.p)
        readonly property real lo: cell.view.low(cell.p)
        from: logScale ? Math.log(lo) / Math.LN10 : cell.p.min
        to: logScale ? Math.log(cell.p.max) / Math.LN10 : cell.p.max
        step: cell.p.kind === "int" && !logScale ? 1 : (to - from) / 400
        wheelStep: cell.p.kind === "int" && !logScale ? 1 : (to - from) / 100
        centered: !logScale && cell.p.min < 0 && cell.p.max > 0
        resetValue: logScale ? Math.log(Math.max(lo, cell.p.def)) / Math.LN10 : cell.p.def
        value: logScale ? Math.log(Math.max(lo, cell.value)) / Math.LN10 : cell.value
        format: v => cell.view.shown(cell.p, logScale ? (v <= from + 1e-6 && cell.p.min <= 0 ? cell.p.min : Math.pow(10, v)) : v)
        onMoved: v => {
            let out = logScale ? (v <= from + 1e-6 && cell.p.min <= 0 ? cell.p.min : Math.pow(10, v)) : v;
            if (cell.p.kind === "int") out = Math.round(out);
            cell.view.setParam(cell.p.symbol, Math.max(cell.p.min, Math.min(cell.p.max, out)));
        }
    }
}
