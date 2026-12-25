//! A page's two appearances: the colour of its paper, and the colour each
//! ink colour is drawn in on it.
//!
//! A stroke keeps one colour, its day colour, and the page draws it two
//! ways. On light paper it is drawn as kept. On dark paper it is drawn as
//! its night twin: [`night_twin`], one pure function that is its own
//! inverse, so the twin of a night colour is the day colour it came from,
//! and a colour mixed on a dark page is kept as its twin. It lives here,
//! beside the pens, because this crate is what every platform links: a page
//! drawn on another platform is drawn in the same colours.
//!
//! The twin keeps a colour's hue and how saturated it is for its
//! lightness, and moves its lightness so that it holds its contrast against
//! the paper: a colour that reads on white by day reads as well on the
//! night paper, and one that barely reads by day barely reads by night.
//! Black and white trade places. The highlighter is the one pen drawn the
//! same on both papers ([`pen_rgba`]): a highlight is a wash laid under
//! writing at the highlighter's opacity, and its twin, which is dark,
//! would not be there on dark paper at all.

/// The paper by day: white, in every theme.
pub const DAY_PAPER: u32 = 0xFFFF_FFFF;

/// The paper by night: one near-black, in every theme. Not black, because
/// white ink on black is the harshest pairing a page can have; dark enough
/// that every palette colour's twin reads on it.
pub const NIGHT_PAPER: u32 = 0x1C1E_22FF;

/// The night twin of a colour, red in the high byte, alpha kept. Its own
/// inverse to within the rounding to whole bytes: `night_twin(night_twin(c))`
/// is `c`, or a colour a few thousandths of the way across OKLab from it
/// where the gamut pinches (`round_trip` in the tests says how far).
///
/// How: the colour goes to OKLab, where its lightness `L` is a cube root of
/// the luminance of the grey as light as it. That luminance is mapped by
/// the curve below, which is an involution, and the hue is kept; the
/// chroma is kept as a share of the most this hue can have at that
/// lightness inside sRGB, so the twin is as vivid for its new lightness as
/// the colour was for its own, and the share comes back unchanged.
pub fn night_twin(rgba: u32) -> u32 {
    let [r, g, b, a] = rgba.to_be_bytes();
    let (l, ok_a, ok_b) = oklab(linear(r), linear(g), linear(b));
    let twin_l = twin_lightness(l);
    let chroma = (ok_a * ok_a + ok_b * ok_b).sqrt();
    let (twin_a, twin_b) = if chroma < 1e-7 {
        (0.0, 0.0)
    } else {
        let hue = ok_b.atan2(ok_a);
        let share = (chroma / max_chroma(l, hue)).min(1.0);
        let twin_chroma = share * max_chroma(twin_l, hue);
        (twin_chroma * hue.cos(), twin_chroma * hue.sin())
    };
    let (lr, lg, lb) = linear_rgb(twin_l, twin_a, twin_b);
    u32::from_be_bytes([srgb(lr), srgb(lg), srgb(lb), a])
}

/// The colour a pen's stroke is drawn in on a page of either appearance.
pub fn pen_rgba(kind: crate::InkPenKind, rgba: u32, dark: bool) -> u32 {
    if !dark || kind == crate::InkPenKind::Highlighter { rgba } else { night_twin(rgba) }
}

/// The page's paper.
pub fn paper_rgba(dark: bool) -> u32 {
    if dark { NIGHT_PAPER } else { DAY_PAPER }
}

// MARK: The highlighter's colors

/// How light a highlight is on white paper, in OKLab, whatever its hue.
const HIGHLIGHT_LIGHTNESS: f64 = 0.915;
/// The most color one has there.
const HIGHLIGHT_CHROMA: f64 = 0.075;

/// The color the highlighter lays for `rgba`: its hue, so chosen that at
/// `opacity` over white paper every highlight is as light as every other.
/// Ink of the same color keeps three quarters of its contrast on it, where
/// at its own lightness it would sink into it.
///
/// What is solved for is what is seen, and the color laid is worked back from
/// that, so it is often lighter and more vivid than what is seen. Where no
/// color of a pen could be seen that vivid, it is as vivid as one can be. A
/// color that is a highlight already comes back as it is.
pub fn highlight(rgba: u32, opacity: f64) -> u32 {
    let [r, g, b, a] = rgba.to_be_bytes();
    let seen = |v: u8| (f64::from(v) * opacity + 255.0 * (1.0 - opacity)) / 255.0;
    let (l, ok_a, ok_b) = oklab(linear_of(seen(r)), linear_of(seen(g)), linear_of(seen(b)));
    if (l - HIGHLIGHT_LIGHTNESS).abs() < 0.004 && ok_a.hypot(ok_b) < HIGHLIGHT_CHROMA + 0.0015 {
        return rgba;
    }
    let (_, ok_a, ok_b) = oklab(linear(r), linear(g), linear(b));
    let chroma = ok_a.hypot(ok_b);
    let laid = |share: f64| {
        let (r, g, b) = linear_rgb(HIGHLIGHT_LIGHTNESS, ok_a * share, ok_b * share);
        [r, g, b].map(|v| (encoded(v) - (1.0 - opacity)) / opacity)
    };
    let fits = |share: f64| laid(share).iter().all(|v| (-1e-4..=1.0 + 1e-4).contains(v));
    let (mut low, mut high) = (0.0, if chroma < 1e-6 { 0.0 } else { (HIGHLIGHT_CHROMA / chroma).min(1.0) });
    if fits(high) {
        low = high;
    }
    for _ in 0..48 {
        let mid = 0.5 * (low + high);
        if fits(mid) { low = mid } else { high = mid }
    }
    let [r, g, b] = laid(low).map(|v| (v * 255.0).round().clamp(0.0, 255.0) as u8);
    u32::from_be_bytes([r, g, b, a])
}

// MARK: Reading on a paper

/// `rgba` moved just far enough to have `least` contrast with `paper`: the
/// same hue, as vivid for its lightness as it was, darker on a paper black
/// reads better on and lighter on one white does. A color with that much
/// already comes back as it is.
pub fn legible(rgba: u32, paper: u32, least: f64) -> u32 {
    if contrast(rgba, paper) >= least {
        return rgba;
    }
    let tint = tint(rgba);
    let end = if contrast(0xFF, paper) >= contrast(0xFFFF_FFFF, paper) { 0.0 } else { 1.0 };
    let moved = |far: f64| tint_rgba(Tint { lightness: tint.lightness + (end - tint.lightness) * far, ..tint });
    let (mut near, mut far) = (0.0, 1.0);
    for _ in 0..24 {
        let mid = 0.5 * (near + far);
        if contrast(moved(mid), paper) >= least { far = mid } else { near = mid }
    }
    moved(far) & 0xFFFF_FF00 | rgba & 0xFF
}

/// WCAG contrast, from 1 to 21.
pub fn contrast(x: u32, y: u32) -> f64 {
    let light = |c: u32| {
        let [r, g, b, _] = c.to_be_bytes();
        luminance(linear(r), linear(g), linear(b)) + 0.05
    };
    let (x, y) = (light(x), light(y));
    x.max(y) / x.min(y)
}

// MARK: Mixing

/// A color as a person mixes one: its hue in turns, how vivid it is as a
/// share of the most its hue can be at that lightness, and its lightness in
/// OKLab. Steps of any of them look like even steps, which steps of red, green
/// and blue do not. The share is a little over one for the deepest blues, where
/// the edge of sRGB turns back on itself.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Tint {
    pub hue: f64,
    pub vividness: f64,
    pub lightness: f64,
}

pub fn tint(rgba: u32) -> Tint {
    let [r, g, b, _] = rgba.to_be_bytes();
    let (l, a, b) = oklab(linear(r), linear(g), linear(b));
    let chroma = a.hypot(b);
    // A gray in whole bytes has a little chroma left by the rounding.
    if chroma < 1e-4 {
        return Tint { hue: 0.0, vividness: 0.0, lightness: l };
    }
    let hue = b.atan2(a);
    let most = max_chroma(l, hue);
    Tint { hue: (hue / std::f64::consts::TAU).rem_euclid(1.0), vividness: if most > 0.0 { chroma / most } else { 0.0 }, lightness: l }
}

/// Opaque, and in sRGB whatever it is given.
pub fn tint_rgba(tint: Tint) -> u32 {
    let hue = tint.hue * std::f64::consts::TAU;
    let l = tint.lightness.clamp(0.0, 1.0);
    let chroma = tint.vividness.max(0.0) * max_chroma(l, hue);
    let (r, g, b) = linear_rgb(l, chroma * hue.cos(), chroma * hue.sin());
    u32::from_be_bytes([srgb(r), srgb(g), srgb(b), 0xFF])
}

// MARK: The lightness curve
//
// Contrast as WCAG counts it is a ratio of `Y + 0.05`, so the curve works on
// `u = ln(Y + 0.05)`, which runs from ln 0.05 (black) to ln 1.05 (white), and
// on `t`, the same scaled to run from 0 to 1. On that scale
// `t' = (1 - t) / (1 + k t)` is an involution for any `k > -1`: it sends 0
// to 1 and 1 to 0, and applied twice gives `t` back. `k` sets its fixed
// point, the one grey that is its own twin, and that is put where a grey
// has the same contrast against both papers. Near it the curve keeps a
// colour's contrast against white as its twin's contrast against the night
// paper, to within a few percent across every palette colour; at the ends
// it bends so that black and white still trade places.

const U_BLACK: f64 = -2.995_732_273_553_991; // ln 0.05
const U_WHITE: f64 = 0.048_790_164_169_432; // ln 1.05

fn twin_lightness(l: f64) -> f64 {
    let span = U_WHITE - U_BLACK;
    let grey = l.max(0.0).powi(3);
    let t = (((grey + 0.05).ln() - U_BLACK) / span).clamp(0.0, 1.0);
    let k = bend();
    let twin_t = (1.0 - t) / (1.0 + k * t);
    let twin_grey = ((U_BLACK + twin_t * span).exp() - 0.05).max(0.0);
    twin_grey.cbrt()
}

/// `k`, from the night paper: the grey `y* = sqrt(1.05 (Y_night + 0.05))`
/// reads as well on white as on the night paper, and the curve's fixed
/// point `t*` solves `k t*^2 + 2 t* - 1 = 0`.
fn bend() -> f64 {
    let [r, g, b, _] = NIGHT_PAPER.to_be_bytes();
    let paper = luminance(linear(r), linear(g), linear(b));
    let fixed = 0.5 * (1.05 * (paper + 0.05)).ln();
    let t = (fixed - U_BLACK) / (U_WHITE - U_BLACK);
    (1.0 - 2.0 * t) / (t * t)
}

/// WCAG relative luminance of linear sRGB.
pub fn luminance(r: f64, g: f64, b: f64) -> f64 {
    0.2126 * r + 0.7152 * g + 0.0722 * b
}

// MARK: Colour spaces

/// One sRGB byte to linear light.
pub fn linear(byte: u8) -> f64 {
    linear_of(f64::from(byte) / 255.0)
}

/// The same of a share of a byte's range.
fn linear_of(c: f64) -> f64 {
    if c <= 0.040_45 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
}

/// Linear light to an sRGB byte, rounded, the gamut's edge kept.
fn srgb(value: f64) -> u8 {
    (encoded(value.clamp(0.0, 1.0)) * 255.0).round().clamp(0.0, 255.0) as u8
}

/// Linear light as sRGB writes it, neither rounded nor kept in the gamut.
fn encoded(v: f64) -> f64 {
    if v <= 0.003_130_8 { 12.92 * v } else { 1.055 * v.powf(1.0 / 2.4) - 0.055 }
}

/// Björn Ottosson's OKLab, from linear sRGB.
pub(crate) fn oklab(r: f64, g: f64, b: f64) -> (f64, f64, f64) {
    let l = (0.412_221_470_8 * r + 0.536_332_536_3 * g + 0.051_445_992_9 * b).cbrt();
    let m = (0.211_903_498_2 * r + 0.680_699_545_1 * g + 0.107_396_956_6 * b).cbrt();
    let s = (0.088_302_461_9 * r + 0.281_718_837_6 * g + 0.629_978_700_5 * b).cbrt();
    (
        0.210_454_255_3 * l + 0.793_617_785_0 * m - 0.004_072_046_8 * s,
        1.977_998_495_1 * l - 2.428_592_205_0 * m + 0.450_593_709_9 * s,
        0.025_904_037_1 * l + 0.782_771_766_2 * m - 0.808_675_766_0 * s,
    )
}

fn linear_rgb(l: f64, a: f64, b: f64) -> (f64, f64, f64) {
    let l_ = (l + 0.396_337_777_4 * a + 0.215_803_757_3 * b).powi(3);
    let m_ = (l - 0.105_561_345_8 * a - 0.063_854_172_8 * b).powi(3);
    let s_ = (l - 0.089_484_177_5 * a - 1.291_485_548_0 * b).powi(3);
    (
        4.076_741_662_1 * l_ - 3.307_711_591_3 * m_ + 0.230_969_929_2 * s_,
        -1.268_438_004_6 * l_ + 2.609_757_401_1 * m_ - 0.341_319_396_5 * s_,
        -0.004_196_086_3 * l_ - 0.703_418_614_7 * m_ + 1.707_614_701_0 * s_,
    )
}

/// The most chroma a hue has at a lightness inside sRGB, found by halving:
/// deterministic, and exact to far below a byte.
fn max_chroma(l: f64, hue: f64) -> f64 {
    if l <= 0.0 || l >= 1.0 {
        return 0.0;
    }
    let (cos, sin) = (hue.cos(), hue.sin());
    let inside = |c: f64| {
        let (r, g, b) = linear_rgb(l, c * cos, c * sin);
        let e = 1e-9;
        (-e..=1.0 + e).contains(&r) && (-e..=1.0 + e).contains(&g) && (-e..=1.0 + e).contains(&b)
    };
    let (mut low, mut high) = (0.0, 0.5);
    for _ in 0..48 {
        let mid = 0.5 * (low + high);
        if inside(mid) { low = mid } else { high = mid }
    }
    low
}

// MARK: C boundary

/// `night_twin`.
#[unsafe(no_mangle)]
pub extern "C" fn ink_night_twin(rgba: u32) -> u32 {
    night_twin(rgba)
}

/// `pen_rgba`. `kind` is an `InkPenKind` number, or `INK_FILL`: a fill has a
/// pen's colours, so what is written on it reads as well at night.
#[unsafe(no_mangle)]
pub extern "C" fn ink_pen_rgba(kind: u32, rgba: u32, dark: bool) -> u32 {
    let kind = if kind == crate::INK_FILL { crate::InkPenKind::Ball } else { crate::InkPenKind::from_raw(kind) };
    pen_rgba(kind, rgba, dark)
}

/// `paper_rgba`.
#[unsafe(no_mangle)]
pub extern "C" fn ink_paper_rgba(dark: bool) -> u32 {
    paper_rgba(dark)
}

/// `highlight`.
#[unsafe(no_mangle)]
pub extern "C" fn ink_highlight(rgba: u32, opacity: f64) -> u32 {
    assert!(opacity > 0.0 && opacity <= 1.0, "a highlight laid at an opacity of {opacity}");
    highlight(rgba, opacity)
}

/// `legible`. Black or white has 4.58 on any paper, so no more may be asked.
#[unsafe(no_mangle)]
pub extern "C" fn ink_legible(rgba: u32, paper: u32, least: f64) -> u32 {
    assert!((1.0..=4.58).contains(&least), "a contrast of {least} asked for, which not every paper has");
    legible(rgba, paper, least)
}

/// `tint`.
#[unsafe(no_mangle)]
pub extern "C" fn ink_tint(rgba: u32) -> Tint {
    tint(rgba)
}

/// `tint_rgba`.
#[unsafe(no_mangle)]
pub extern "C" fn ink_tint_rgba(tint: Tint) -> u32 {
    tint_rgba(tint)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Everyday, the palette a new app has (`ColorPalette.everyday`).
    const EVERYDAY: [u32; 20] = [
        0x2527_24FF, 0x0D31_4BFF, 0x162F_57FF, 0x2F5B_A2FF, 0x2493_C0FF, 0x6ACF_EBFF, 0x60D3_DAFF, 0x047D_54FF, 0x0190_5AFF, 0x99C9_35FF,
        0xF4BC_5BFF, 0xED7E_5CFF, 0xE96B_3BFF, 0xF647_4EFF, 0xE942_CEFF, 0xE93D_A1FF, 0xF159_88FF, 0xF581_C8FF, 0xB0AE_AFFF, 0x301F_15FF,
    ];
    const OPACITY: f64 = 0.4;

    /// `rgba` at the highlighter's opacity over `paper`, as the canvas has it.
    fn washed(rgba: u32, paper: u32) -> u32 {
        let (c, p) = (rgba.to_be_bytes(), paper.to_be_bytes());
        let over = |n: usize| (f64::from(c[n]) * OPACITY + f64::from(p[n]) * (1.0 - OPACITY)).round() as u8;
        u32::from_be_bytes([over(0), over(1), over(2), 0xFF])
    }

    #[test]
    fn ink_reads_on_a_highlight_of_its_own_color() {
        for ink in EVERYDAY {
            let seen = washed(highlight(ink, OPACITY), DAY_PAPER);
            let kept = contrast(ink, seen) / contrast(ink, DAY_PAPER);
            assert!(kept >= 0.75, "{ink:08X} on {seen:08X} keeps {kept:.3}");
        }
    }

    #[test]
    fn every_highlight_is_as_light_as_another_and_can_be_seen_on_the_paper() {
        for r in (0u32..=255).step_by(17) {
            for g in (0u32..=255).step_by(17) {
                for b in (0u32..=255).step_by(17) {
                    let ink = r << 24 | g << 16 | b << 8 | 0xFF;
                    let laid = highlight(ink, OPACITY);
                    let seen = washed(laid, DAY_PAPER);
                    let (r, g, b) = rgb(seen);
                    let (l, x, y) = oklab(r, g, b);
                    assert!((l - HIGHLIGHT_LIGHTNESS).abs() < 0.006, "{ink:08X} is seen as light as {l:.3}");
                    assert!(x.hypot(y) < HIGHLIGHT_CHROMA + 0.003, "{ink:08X}");
                    assert!(contrast(seen, DAY_PAPER) > 1.2, "{ink:08X}");
                    // One that is taken again does not fade.
                    assert_eq!(highlight(laid, OPACITY), laid, "{ink:08X}");
                    assert_eq!(washed(highlight(seen, OPACITY), DAY_PAPER) & 0xFFFF_FF00, washed(highlight(highlight(seen, OPACITY), OPACITY), DAY_PAPER) & 0xFFFF_FF00);
                }
            }
        }
    }

    #[test]
    fn highlights_keep_their_hue_and_are_told_apart_by_it() {
        let turn = |x: f64, y: f64| ((x - y).rem_euclid(1.0)).min((y - x).rem_euclid(1.0)) * 360.0;
        for (n, a) in EVERYDAY.iter().enumerate() {
            let seen_a = washed(highlight(*a, OPACITY), DAY_PAPER);
            if tint(*a).vividness > 0.2 {
                assert!(turn(tint(*a).hue, tint(seen_a).hue) < 6.0, "{a:08X}");
            }
            for b in &EVERYDAY[..n] {
                let (p, q) = (tint(*a), tint(*b));
                if p.vividness > 0.5 && q.vividness > 0.5 && turn(p.hue, q.hue) > 30.0 {
                    let seen_b = washed(highlight(*b, OPACITY), DAY_PAPER);
                    assert!(distance(seen_a, seen_b) > 0.02, "{a:08X} and {b:08X}");
                }
            }
        }
        // Black is a gray, and not nothing.
        let gray = washed(highlight(0x2527_24FF, OPACITY), DAY_PAPER);
        assert!(contrast(gray, DAY_PAPER) > 1.2);
    }

    #[test]
    fn what_is_hard_to_read_is_moved_just_far_enough() {
        for paper in [DAY_PAPER, NIGHT_PAPER, 0xFFF8_DCFF, 0x7777_77FF, 0x1521_33FF] {
            for ink in EVERYDAY {
                let moved = legible(ink, paper, 4.5);
                if contrast(ink, paper) >= 4.5 {
                    assert_eq!(moved, ink);
                    continue;
                }
                let (was, is) = (contrast(ink, paper), contrast(moved, paper));
                assert!((4.5..4.75).contains(&is), "{ink:08X} on {paper:08X} went from {was:.2} to {is:.2}");
                // Near black and white, whole bytes hold no hue to speak of.
                if tint(ink).vividness > 0.2 && (0.25..0.97).contains(&tint(moved).lightness) {
                    let turn = (tint(ink).hue - tint(moved).hue).rem_euclid(1.0);
                    assert!(turn.min(1.0 - turn) < 0.02, "{ink:08X} to {moved:08X}");
                }
            }
        }
    }

    #[test]
    fn a_color_taken_apart_goes_back_together() {
        for r in (0u32..=255).step_by(15) {
            for g in (0u32..=255).step_by(15) {
                for b in (0u32..=255).step_by(15) {
                    let c = r << 24 | g << 16 | b << 8 | 0xFF;
                    assert!(distance(c, tint_rgba(tint(c))) < 0.004, "{c:08X} came back as {:08X}", tint_rgba(tint(c)));
                }
            }
        }
    }

    fn rgb(rgba: u32) -> (f64, f64, f64) {
        let [r, g, b, _] = rgba.to_be_bytes();
        (linear(r), linear(g), linear(b))
    }

    fn distance(x: u32, y: u32) -> f64 {
        let (a, b) = (rgb(x), rgb(y));
        let (p, q) = (oklab(a.0, a.1, a.2), oklab(b.0, b.1, b.2));
        ((p.0 - q.0).powi(2) + (p.1 - q.1).powi(2) + (p.2 - q.2).powi(2)).sqrt()
    }

    fn hue(c: u32) -> f64 {
        let (r, g, b) = rgb(c);
        let (_, a, b) = oklab(r, g, b);
        b.atan2(a)
    }

    #[test]
    fn black_and_white_trade_places() {
        assert_eq!(night_twin(0x0000_00FF), 0xFFFF_FFFF);
        assert_eq!(night_twin(0xFFFF_FFFF), 0x0000_00FF);
    }

    #[test]
    fn alpha_is_kept() {
        assert_eq!(night_twin(0x1D6F_B880) & 0xFF, 0x80);
        assert_eq!(night_twin(0x0000_0000), 0xFFFF_FF00);
    }

    #[test]
    fn a_grey_stays_grey() {
        for v in (0u32..=255).step_by(5) {
            let twin = night_twin(v << 24 | v << 16 | v << 8 | 0xFF);
            let [r, g, b, _] = twin.to_be_bytes();
            assert!(r.abs_diff(g) <= 1 && g.abs_diff(b) <= 1, "grey {v} became {twin:08X}");
        }
    }

    #[test]
    fn lightness_runs_the_other_way() {
        let mut previous = u8::MAX;
        for v in 0u32..=255 {
            let [r, _, _, _] = night_twin(v << 24 | v << 16 | v << 8 | 0xFF).to_be_bytes();
            assert!(r <= previous, "the twin of grey {v} is lighter than the twin of a darker grey");
            previous = r;
        }
    }

    /// Every colour of a 6-bit grid, each channel's 64 levels spanning 0 to
    /// 255: 262144 colours. Within 0.07 of OKLab everywhere (the worst is a
    /// deep pure blue, where the gamut pinches, at 0.062), and within 0.01,
    /// half a just-noticeable difference, for 99 in 100.
    #[test]
    fn round_trip() {
        let mut worst = (0.0_f64, 0u32);
        let mut close = 0usize;
        let mut count = 0usize;
        for r in 0u32..64 {
            for g in 0u32..64 {
                for b in 0u32..64 {
                    let level = |v: u32| (v * 255 + 31) / 63;
                    let c = level(r) << 24 | level(g) << 16 | level(b) << 8 | 0xFF;
                    let back = night_twin(night_twin(c));
                    let d = distance(c, back);
                    if d > worst.0 {
                        worst = (d, c);
                    }
                    if d <= 0.01 {
                        close += 1;
                    }
                    count += 1;
                }
            }
        }
        eprintln!("round trip: worst {:08X} at {:.4}, {close} of {count} within 0.01", worst.1, worst.0);
        assert!(worst.0 <= 0.07, "{:08X} comes back {:.4} away", worst.1, worst.0);
        assert!(close * 100 >= count * 99, "only {close} of {count} come back within 0.01");
    }

    /// In real numbers the curve is an exact involution: the only error the
    /// round trip has is the rounding to whole bytes.
    #[test]
    fn the_lightness_curve_is_its_own_inverse() {
        for i in 0..=1000 {
            let l = f64::from(i) / 1000.0;
            let back = twin_lightness(twin_lightness(l));
            // Compared as the grey's luminance: a cube root this near black
            // turns the last bit of a double into a millionth of lightness.
            assert!((back.powi(3) - l.powi(3)).abs() < 1e-12, "lightness {l} came back {back}");
        }
    }

    /// The twin's hue is the colour's, for every colour with hue enough to
    /// have one, on a coarse grid.
    #[test]
    fn hue_is_kept() {
        for r in (0u32..=255).step_by(17) {
            for g in (0u32..=255).step_by(17) {
                for b in (0u32..=255).step_by(17) {
                    let c = r << 24 | g << 16 | b << 8 | 0xFF;
                    let twin = night_twin(c);
                    let (_, a1, b1) = { let (x, y, z) = rgb(c); oklab(x, y, z) };
                    let (_, a2, b2) = { let (x, y, z) = rgb(twin); oklab(x, y, z) };
                    // Hue is noise in a colour this near a grey, and in a
                    // twin squeezed to a handful of bytes near black.
                    if (a1 * a1 + b1 * b1).sqrt() < 0.04 || (a2 * a2 + b2 * b2).sqrt() < 0.04 {
                        continue;
                    }
                    let mut turn = (hue(c) - hue(twin)).abs();
                    if turn > std::f64::consts::PI {
                        turn = std::f64::consts::TAU - turn;
                    }
                    assert!(turn < 0.12, "{c:08X} turned {turn:.3} rad to {twin:08X}");
                }
            }
        }
    }

    /// The contrast a colour has against white is the contrast its twin has
    /// against the night paper, no less than 0.7 of it and no more than 1.3
    /// (measured: 0.71 at a saturated purple, 1.17 at a mid green), across
    /// every colour of the coarse grid whose day contrast a line of writing
    /// could use.
    #[test]
    fn contrast_is_held() {
        let (mut low, mut high) = (f64::MAX, 0.0_f64);
        for r in (0u32..=255).step_by(15) {
            for g in (0u32..=255).step_by(15) {
                for b in (0u32..=255).step_by(15) {
                    let c = r << 24 | g << 16 | b << 8 | 0xFF;
                    let day = contrast(c, DAY_PAPER);
                    let night = contrast(night_twin(c), NIGHT_PAPER);
                    if day < 2.0 {
                        continue;
                    }
                    let ratio = night / day;
                    low = low.min(ratio);
                    high = high.max(ratio);
                    assert!((0.7..=1.3).contains(&ratio), "{c:08X}: {day:.2} by day, {night:.2} by night");
                }
            }
        }
        eprintln!("contrast held between {low:.3} and {high:.3} of the day's");
    }

    #[test]
    fn the_highlighter_is_drawn_as_kept() {
        assert_eq!(pen_rgba(crate::InkPenKind::Highlighter, 0xFFE0_66FF, true), 0xFFE0_66FF);
        assert_eq!(pen_rgba(crate::InkPenKind::Ball, 0x1414_14FF, false), 0x1414_14FF);
        assert_eq!(pen_rgba(crate::InkPenKind::Ball, 0x1414_14FF, true), night_twin(0x1414_14FF));
    }

    #[test]
    fn the_curve_has_one_fixed_point_where_a_grey_reads_alike_on_both_papers() {
        let k = bend();
        assert!(k > -1.0 && k < 0.0, "k is {k}");
        let t = (-1.0 + (1.0 + k).sqrt()) / k;
        let grey = ((U_BLACK + t * (U_WHITE - U_BLACK)).exp() - 0.05).cbrt();
        assert!((twin_lightness(grey) - grey).abs() < 1e-9);
    }
}
