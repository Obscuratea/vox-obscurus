import QtQuick
import QtTest
import "../../qml"

// The wheel belongs to the panel when the slider sits in one that scrolls; Shift or Alt gives it to the slider.
Item {
    id: root
    width: 300
    height: 200

    QtObject {
        id: fakeApp
        property bool glassy: false
        property bool soft: false
        property color ink: "white"
        property color dim: "gray"
        property color faint: "gray"
        property color accent: "orange"
        property color line: "gray"
        property color rail: "gray"
        property color panel: "black"
        property color raised: "black"
        property color warning: "red"
        property string mono: "monospace"
        property real radius: 4
        function db(v) { return v.toFixed(1) + " dB"; }
    }

    Flickable {
        id: scroller
        width: 300
        height: 100
        contentHeight: 600
        ToneSlider { id: inside; app: fakeApp; width: 280; y: 20; onMoved: v => value = v }
    }
    ToneSlider { id: outside; app: fakeApp; width: 280; y: 140; onMoved: v => value = v }

    TestCase {
        name: "ToneSliderWheel"
        when: windowShown

        function init() { inside.value = 0; outside.value = 0; scroller.contentY = 0; }

        function test_plain_wheel_scrolls_the_panel() {
            mouseWheel(inside, inside.width / 2, inside.height / 2, 0, -120);
            compare(inside.value, 0);
            tryVerify(() => scroller.contentY > 0);
        }
        function test_shift_or_alt_moves_the_slider() {
            mouseWheel(inside, inside.width / 2, inside.height / 2, 0, 120, Qt.NoButton, Qt.ShiftModifier);
            compare(inside.value, 0.5);
            mouseWheel(inside, inside.width / 2, inside.height / 2, 120, 0, Qt.NoButton, Qt.AltModifier);
            compare(inside.value, 1);
            compare(scroller.contentY, 0);
        }
        function test_outside_a_panel_the_wheel_moves_the_slider() {
            mouseWheel(outside, outside.width / 2, outside.height / 2, 0, 120);
            compare(outside.value, 0.5);
        }
    }
}
