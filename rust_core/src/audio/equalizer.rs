use serde::{Deserialize, Serialize};

pub const EQ_FREQUENCIES: [u32; 10] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EqualizerState {
    pub enabled: bool,
    pub preset: String,
    pub bands: [f64; 10], // -12.0 .. +12.0 dB
}

impl Default for EqualizerState {
    fn default() -> Self {
        Self {
            enabled: false,
            preset: "Flat".into(),
            bands: [0.0; 10],
        }
    }
}

pub fn equalizer_presets() -> Vec<(&'static str, [f64; 10])> {
    vec![
        ("Flat", [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]),
        ("Cinema", [3.0, 2.5, 1.0, -0.5, 0.0, 1.5, 2.5, 2.0, 1.5, 1.0]),
        ("Music", [2.5, 2.0, 1.0, 0.0, -1.0, 0.0, 1.5, 2.5, 3.0, 2.5]),
        ("Vocal", [-2.0, -1.5, 0.0, 2.5, 4.0, 4.0, 3.0, 1.0, 0.0, -1.0]),
        ("Bass Boost", [6.0, 5.0, 4.0, 2.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]),
        ("Treble", [0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 2.5, 4.0, 5.0, 5.5]),
        ("Night Mode", [-3.0, -2.0, 0.0, 2.0, 2.5, 2.0, 1.0, -1.0, -2.0, -3.0]),
        ("Electronic", [4.5, 3.5, 1.5, 0.0, -1.5, 1.0, 2.0, 3.5, 4.5, 4.0]),
    ]
}

/// Generates a real libmpv `lavfi` parametric equalizer filter string.
pub fn build_mpv_equalizer_af(state: &EqualizerState) -> String {
    if !state.enabled {
        return String::new();
    }
    let parts: Vec<String> = EQ_FREQUENCIES
        .iter()
        .zip(state.bands.iter())
        .filter(|(_, gain)| gain.abs() > 0.05)
        .map(|(freq, gain)| format!("equalizer=f={freq}:t=q:w=1.4:g={gain:.1}"))
        .collect();
    if parts.is_empty() {
        String::new()
    } else {
        format!("lavfi=[{}]", parts.join(","))
    }
}
