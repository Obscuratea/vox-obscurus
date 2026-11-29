import QtQuick

// The frequency response of a parametric EQ (six cells). Rust works it out from the filters the engine runs
// (peq::curve, at the engine's sample rate); this only draws it. Small on a card, big with a grid in the editor.
Canvas {
    id: curve
    required property var app
    property var cells: []
    property bool on: true
    /// Output gain after the cells (dB): the whole curve moves up or down by it.
    property real gain: 0
    property bool grid: false
    /// The cell whose own curve is drawn too (editor), or -1.
    property int selected: -1
    readonly property real range: 18        // dB above and below the middle

    // The editor's frequency scale, 20 Hz to 20 kHz (peq::CURVE_HZ), the same one the curve is worked out on.
    function xOf(hz) { return Math.log(hz / 20) / Math.log(1000) * width; }
    function hzAt(x) { return 20 * Math.pow(1000, Math.max(0, Math.min(1, x / width))); }
    function yOf(db) { return height / 2 - db / range * (height / 2 - (grid ? 10 : 2)); }
    function dbAt(y) { return (height / 2 - y) / (height / 2 - (grid ? 10 : 2)) * range; }
    // Bells and shelves have a gain; pass filters and the notch don't (peq.rs treats them the same way).
    function gained(cell) { return cell.kind === "peak" || cell.kind === "lowshelf" || cell.kind === "highshelf"; }

    onCellsChanged: requestPaint()
    onOnChanged: requestPaint()
    onGainChanged: requestPaint()
    onSelectedChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    readonly property color stroke: app.accent
    readonly property color strokeEnd: app.accentEnd
    readonly property color ink: app.ink
    onStrokeChanged: requestPaint()
    onStrokeEndChanged: requestPaint()
    onInkChanged: requestPaint()

    onPaint: {
        const ctx = getContext("2d");
        ctx.reset();
        const w = width, h = height;
        if (w < 4 || h < 4) return;
        if (grid) {
            ctx.lineWidth = 1;
            ctx.font = "10px sans-serif";
            for (const hz of [20, 30, 40, 50, 60, 70, 80, 90, 100, 200, 300, 400, 500, 600, 700, 800, 900, 1000, 2000, 3000, 4000, 5000, 6000, 7000, 8000, 9000, 10000, 20000]) {
                const major = hz === 100 || hz === 1000 || hz === 10000;
                ctx.strokeStyle = Qt.alpha(ink, major ? 0.16 : 0.06);
                const x = Math.round(xOf(hz)) + 0.5;
                ctx.beginPath(); ctx.moveTo(x, 0); ctx.lineTo(x, h); ctx.stroke();
            }
            ctx.fillStyle = Qt.alpha(ink, 0.45);
            for (const [hz, text] of [[50, "50"], [100, "100"], [200, "200"], [500, "500"], [1000, "1k"], [2000, "2k"], [5000, "5k"], [10000, "10k"]])
                ctx.fillText(text, xOf(hz) + 4, h - 5);
            for (let db = -12; db <= 12; db += 6) {
                ctx.strokeStyle = Qt.alpha(ink, db === 0 ? 0.28 : 0.08);
                const y = Math.round(yOf(db)) + 0.5;
                ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(w, y); ctx.stroke();
                ctx.fillText((db > 0 ? "+" : db < 0 ? "−" : "") + Math.abs(db) + " dB", 6, y - 4);
            }
        } else {
            ctx.strokeStyle = Qt.alpha(ink, 0.14);
            ctx.lineWidth = 1;
            const y0 = Math.round(h / 2) + 0.5;
            ctx.beginPath(); ctx.moveTo(0, y0); ctx.lineTo(w, y0); ctx.stroke();
        }

        // One point every pixel (two in the editor), spread over the width like xOf.
        const points = Math.max(2, Math.floor(w / (grid ? 2 : 1)) + 1);
        const response = app.peqCurve(cells, points, grid ? selected : -1);
        const lift = gain;
        function trace(dbs) {
            ctx.beginPath();
            for (let i = 0; i < dbs.length; i++) {
                const x = i / (dbs.length - 1) * w;
                const y = Math.max(-4, Math.min(h + 4, yOf(dbs[i] + lift)));
                if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
            }
        }
        const alive = on ? 1 : 0.35;
        if (response.selected.length > 0) {
            // The selected cell on its own, as a soft fill.
            trace(response.selected);
            ctx.lineTo(w, yOf(lift)); ctx.lineTo(0, yOf(lift)); ctx.closePath();
            ctx.fillStyle = Qt.alpha(strokeEnd, 0.16 * alive);
            ctx.fill();
        }
        if (Math.abs(lift) >= 0.05) {
            // Where "flat" now sits, so the lift or cut reads against the 0 dB line.
            const y = Math.round(yOf(lift)) + 0.5;
            ctx.strokeStyle = Qt.alpha(strokeEnd, 0.55 * alive);
            ctx.lineWidth = 1;
            ctx.setLineDash([5, 4]);
            ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(w, y); ctx.stroke();
            ctx.setLineDash([]);
            if (grid) {
                ctx.fillStyle = Qt.alpha(strokeEnd, 0.9 * alive);
                ctx.font = "bold 11px sans-serif";
                const text = "Output " + (lift > 0 ? "+" : "−") + Math.abs(lift).toFixed(1) + " dB";
                ctx.fillText(text, w - ctx.measureText(text).width - 12, lift > 0 ? y - 6 : y + 15);
            }
        }
        const sweep = ctx.createLinearGradient(0, 0, w, 0);
        sweep.addColorStop(0, Qt.alpha(stroke, alive));
        sweep.addColorStop(1, Qt.alpha(strokeEnd, alive));
        trace(response.total);
        ctx.lineTo(w, yOf(0)); ctx.lineTo(0, yOf(0)); ctx.closePath();
        ctx.fillStyle = Qt.alpha(stroke, (grid ? 0.10 : 0.16) * alive);
        ctx.fill();
        trace(response.total);
        ctx.strokeStyle = sweep;
        ctx.lineWidth = grid ? 2.5 : 1.5;
        ctx.lineJoin = "round";
        ctx.stroke();
    }
}
