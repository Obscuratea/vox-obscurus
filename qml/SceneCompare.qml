import QtQuick

// What a scene keeps of the mixer, and whether the mixer still matches a saved scene (Main.qml).
QtObject {
    // The channels without what a scene doesn't hold: solo (this session only), and the names and the mute
    // group, which belong to the channels.
    function snapshot(strips, buses) {
        const s = JSON.parse(JSON.stringify(strips)), b = JSON.parse(JSON.stringify(buses));
        for (const x of s) { delete x.solo; delete x.mute_group; x.name = ""; }
        for (const x of b) x.name = "";
        return { strips: s, buses: b };
    }
    function same(a, b) {
        if (a === b) return true;
        if (typeof a !== "object" || typeof b !== "object" || a === null || b === null) return false;
        const ka = Object.keys(a), kb = Object.keys(b);
        return ka.length === kb.length && ka.every(k => same(a[k], b[k]));
    }
    // The saved scene goes through snapshot() too: loading the settings file fills in every field, so after a
    // restart its channels have a mute_group again.
    function matches(scene, strips, buses) {
        return !!scene && same(snapshot(scene.strips, scene.buses), snapshot(strips, buses));
    }
}
