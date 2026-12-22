import QtQuick
import QtTest
import "../../qml"

TestCase {
    name: "SceneCompare"
    SceneCompare { id: compare }

    function strips() {
        return [{ label: "Mic", name: "My mic", gain_db: -1.5, solo: true, mute_group: true, routes: [false, true] },
                { label: "Apps", name: "", gain_db: 0, solo: false, mute_group: false, routes: [true, false] }];
    }
    function buses() { return [{ label: "A1", name: "Headphones", gain_db: -8 }, { label: "B1", name: "", gain_db: 0 }]; }
    function saved() { const s = compare.snapshot(strips(), buses()); return { name: "Stream", strips: s.strips, buses: s.buses }; }

    function test_active_right_after_saving() { verify(compare.matches(saved(), strips(), buses())); }

    // Reading the settings file back fills in mute_group, which the scene was saved without.
    function test_active_after_a_restart() {
        const scene = saved();
        for (const s of scene.strips) s.mute_group = false;
        verify(compare.matches(scene, strips(), buses()));
    }
    function test_names_solo_and_mute_group_do_not_count() {
        const now = strips();
        now[0].name = "Other"; now[0].solo = false; now[0].mute_group = false;
        verify(compare.matches(saved(), now, buses()));
    }
    function test_not_active_after_a_change() {
        const level = strips(); level[0].gain_db = -3;
        verify(!compare.matches(saved(), level, buses()));
        const route = strips(); route[1].routes = [true, true];
        verify(!compare.matches(saved(), route, buses()));
        const bus = buses(); bus[0].gain_db = 0;
        verify(!compare.matches(saved(), strips(), bus));
        verify(!compare.matches(saved(), strips().slice(0, 1), buses()));
        verify(!compare.matches(undefined, strips(), buses()));
    }
}
