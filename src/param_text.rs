//! How a CLAP or VST3 control reads to a person. Those formats keep their own scale (LSP's CLAP attack runs
//! 0..1, not in ms) and only say what a value means when asked for its text. plug_clap.rs and plug_vst3.rs
//! ask at points along each control; this turns the answers into a curve the plugin rack can show in units.

use serde_json::{json, Value};

/// How many points along a control are asked for their text.
pub const POINTS: usize = 128;

/// A number with its unit, read from a plugin's text: "10.0 ms", "1.20 kHz", "-24 dB", "-inf dB", "50 %".
/// The unit comes back as plugins.rs names LV2 units ("ms", "hz", "db", "pc"), in that unit's base
/// (kHz as Hz, s as ms), or as the plugin wrote it when it is none of those.
fn reading(text: &str) -> Option<(Option<f64>, String)> {
    let t = text.trim().replace('\u{2212}', "-").replace(',', ".");
    let split = t
        .char_indices()
        .find(|&(i, c)| !(c.is_ascii_digit() || c == '.' || ((c == '-' || c == '+') && i == 0)))
        .map(|(i, _)| i)
        .unwrap_or(t.len());
    let (num, rest) = t.split_at(split);
    let rest = rest.trim();
    let (value, rest) = if num.is_empty() || num == "-" || num == "+" {
        // "-inf dB", "inf", "−∞ dB": the bottom of a gain.
        let r = rest.trim_start_matches(['∞']).trim_start_matches("inf").trim_start_matches("Inf");
        if r.len() == rest.len() {
            return None;
        }
        (None, r.trim())
    } else {
        (Some(num.parse::<f64>().ok()?), rest)
    };
    let (unit, scale) = match rest {
        "ms" => ("ms", 1.0),
        "s" | "sec" => ("ms", 1000.0),
        "Hz" | "hz" => ("hz", 1.0),
        "kHz" | "khz" | "KHz" => ("hz", 1000.0),
        "dB" | "db" | "dBFS" => ("db", 1.0),
        "%" => ("pc", 1.0),
        other => (other, 1.0),
    };
    Some((value.map(|v| v * scale), unit.to_string()))
}

/// Fields to add to a control's JSON from the texts at `points` (raw value, text), any order.
/// Numbers with one unit all along: "curve" (raw value → number, null at −∞) and "unit".
/// Anything else (names, mixed units): "texts", the nearest of which is shown.
pub fn readout(mut points: Vec<(f64, String)>) -> Option<Value> {
    points.retain(|(v, t)| v.is_finite() && !t.trim().is_empty());
    points.sort_by(|a, b| a.0.total_cmp(&b.0));
    points.dedup_by(|a, b| a.0 == b.0);
    if points.len() < 2 {
        return None;
    }
    let read: Option<Vec<(Option<f64>, String)>> = points.iter().map(|(_, t)| reading(t)).collect();
    if let Some(read) = read {
        let unit = &read[0].1;
        if read.iter().all(|(_, u)| u == unit) && read.iter().any(|(v, _)| v.is_some()) {
            let curve: Vec<Value> = points.iter().zip(&read).map(|((x, _), (v, _))| json!([x, v])).collect();
            return Some(json!({ "curve": curve, "unit": unit }));
        }
    }
    let texts: Vec<Value> = points.iter().map(|(x, t)| json!([x, t.trim()])).collect();
    Some(json!({ "texts": texts }))
}

/// Puts readout()'s fields into a control's JSON; the unit read from the texts wins over a stated one.
pub fn merge(param: &mut Value, extra: Option<Value>) {
    for (k, v) in extra.as_ref().and_then(Value::as_object).into_iter().flatten() {
        param[k] = v.clone();
    }
}

/// A unit as written by a plugin (VST3's own "dB", "Hz"…) in the names the rack knows.
pub fn unit_name(unit: &str) -> String {
    match unit.trim() {
        "dB" | "db" | "dBFS" => "db".into(),
        "Hz" | "hz" => "hz".into(),
        "ms" => "ms".into(),
        "s" | "sec" => "s".into(),
        "%" => "pc".into(),
        other => other.into(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn plugin_texts_become_numbers_in_one_unit() {
        assert_eq!(reading("10.0 ms"), Some((Some(10.0), "ms".into())));
        assert_eq!(reading("1.20 kHz"), Some((Some(1200.0), "hz".into())));
        assert_eq!(reading("0.5 s"), Some((Some(500.0), "ms".into())));
        assert_eq!(reading("\u{2212}24.0 dB"), Some((Some(-24.0), "db".into())));
        assert_eq!(reading("-inf dB"), Some((None, "db".into())));
        assert_eq!(reading("3.00"), Some((Some(3.0), "".into())));
        assert_eq!(reading("50 %"), Some((Some(50.0), "pc".into())));
        assert_eq!(reading("RMS"), None);
    }

    #[test]
    fn a_time_control_gets_a_curve_in_ms() {
        let points = vec![(1.0, "5.00 s".to_string()), (0.0, "0.00 ms".to_string()), (0.5, "120 ms".to_string())];
        let r = readout(points).unwrap();
        assert_eq!(r["unit"], "ms");
        assert_eq!(r["curve"], json!([[0.0, 0.0], [0.5, 120.0], [1.0, 5000.0]]));
    }

    #[test]
    fn the_bottom_of_a_gain_is_minus_infinity() {
        let r = readout(vec![(0.0, "-inf dB".into()), (1.0, "0.0 dB".into())]).unwrap();
        assert_eq!(r["curve"], json!([[0.0, null], [1.0, 0.0]]));
    }

    #[test]
    fn words_and_mixed_units_are_shown_as_written() {
        let r = readout(vec![(0.0, "Peak".into()), (1.0, "RMS".into())]).unwrap();
        assert_eq!(r["texts"], json!([[0.0, "Peak"], [1.0, "RMS"]]));
        let r = readout(vec![(0.0, "10 ms".into()), (1.0, "3 dB".into())]).unwrap();
        assert!(r.get("texts").is_some());
    }

    #[test]
    fn too_little_to_go_on_gives_nothing() {
        assert!(readout(vec![(0.0, "1 ms".into())]).is_none());
        assert!(readout(vec![(0.0, "".into()), (1.0, " ".into())]).is_none());
    }
}
