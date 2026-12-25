//! The few colors a photo is made of, for a palette made from one.
//!
//! Its pixels are gathered into small boxes of OKLab, where near colors look
//! alike, and the boxes into groups round the colors that stand furthest
//! apart. Each group answers with a color that is in the photo, not with an
//! average of it, which is always muddier than what a person sees there. The
//! same pixels give the same colors, whatever machine asks.

use crate::appearance::{linear, oklab};

/// Two colors nearer than this look like one in a palette.
const APART: f64 = 0.09;
/// A smaller share of the photo than this is a speck.
const SPECK: f64 = 0.004;
const ROUNDS: usize = 16;

#[derive(Clone, Copy)]
struct Shade {
    at: [f64; 3],
    weight: f64,
    rgba: u32,
}

fn apart(a: [f64; 3], b: [f64; 3]) -> f64 {
    // A hue tells two colors apart sooner than a shadow over one does.
    let (l, x, y) = (0.7 * (a[0] - b[0]), 1.5 * (a[1] - b[1]), 1.5 * (a[2] - b[2]));
    (l * l + x * x + y * y).sqrt()
}

/// At most `most` of the colors in `pixels`, the one there is most of first.
/// Pixels that can be seen through are left out, and so is paper white, which
/// nobody writes in, unless there is nothing else.
pub fn photo_colors(pixels: &[u32], most: usize) -> Vec<u32> {
    let mut boxes: std::collections::BTreeMap<[i32; 3], (f64, [f64; 3])> = Default::default();
    for &pixel in pixels {
        let [r, g, b, a] = pixel.to_be_bytes();
        if a < 0x80 {
            continue;
        }
        let (l, x, y) = oklab(linear(r), linear(g), linear(b));
        let place = [(l * 24.0).floor() as i32, (x * 40.0).floor() as i32, (y * 40.0).floor() as i32];
        let held = boxes.entry(place).or_insert((0.0, [0.0; 3]));
        held.0 += 1.0;
        for (sum, byte) in held.1.iter_mut().zip([r, g, b]) {
            *sum += f64::from(byte);
        }
    }
    let shades: Vec<Shade> = boxes
        .values()
        .map(|&(weight, sum)| {
            let [r, g, b] = sum.map(|v| (v / weight).round() as u8);
            let (l, x, y) = oklab(linear(r), linear(g), linear(b));
            Shade { at: [l, x, y], weight, rgba: u32::from_be_bytes([r, g, b, 0xFF]) }
        })
        .collect();
    let written: Vec<Shade> = shades.iter().copied().filter(|s| s.at[0] < 0.955 || s.at[1].hypot(s.at[2]) > 0.03).collect();
    let shades = if written.is_empty() { shades } else { written };
    let total: f64 = shades.iter().map(|s| s.weight).sum();
    let Some(first) = shades.iter().copied().reduce(|a, b| if b.weight > a.weight { b } else { a }) else { return Vec::new() };
    if most == 0 {
        return Vec::new();
    }

    // The heaviest box, and then whichever is furthest from those chosen, so
    // long as it is no speck beside how far it is.
    let mut middles = vec![first.at];
    while middles.len() < most {
        let (next, far, _) = shades
            .iter()
            .map(|s| {
                let far = middles.iter().map(|m| apart(*m, s.at)).fold(f64::INFINITY, f64::min);
                (s, far, far * (s.weight / total).powf(0.35))
            })
            .fold((&shades[0], 0.0, 0.0), |held, next| if next.2 > held.2 { next } else { held });
        if far < APART {
            break;
        }
        middles.push(next.at);
    }

    let nearest = |middles: &[[f64; 3]], at: [f64; 3]| {
        (0..middles.len()).fold(0, |held, n| if apart(middles[n], at) < apart(middles[held], at) { n } else { held })
    };
    for _ in 0..ROUNDS {
        let mut sums = vec![(0.0, [0.0; 3]); middles.len()];
        for shade in &shades {
            let sum = &mut sums[nearest(&middles, shade.at)];
            sum.0 += shade.weight;
            for (sum, v) in sum.1.iter_mut().zip(shade.at) {
                *sum += v * shade.weight;
            }
        }
        for (middle, (weight, sum)) in middles.iter_mut().zip(sums) {
            if weight > 0.0 {
                *middle = sum.map(|v| v / weight);
            }
        }
    }

    // Each group's own color: of its boxes, the one there is most of near its
    // middle.
    let mut groups: Vec<(f64, Option<(f64, Shade)>)> = vec![(0.0, None); middles.len()];
    for shade in &shades {
        let n = nearest(&middles, shade.at);
        let score = shade.weight / (0.05 + apart(middles[n], shade.at)).powi(2);
        groups[n].0 += shade.weight;
        if groups[n].1.is_none_or(|(held, _)| score > held) {
            groups[n].1 = Some((score, *shade));
        }
    }
    let mut found: Vec<(f64, Shade)> = groups.into_iter().filter_map(|(weight, shade)| shade.map(|(_, shade)| (weight, shade))).collect();
    found.sort_by(|a, b| b.0.total_cmp(&a.0).then(a.1.rgba.cmp(&b.1.rgba)));
    let mut colors: Vec<Shade> = Vec::new();
    for (weight, shade) in found {
        let is_speck = weight / total < SPECK && !colors.is_empty();
        if !is_speck && colors.iter().all(|c| apart(c.at, shade.at) >= APART) {
            colors.push(shade);
        }
    }
    colors.iter().map(|c| c.rgba).collect()
}

/// `photo_colors`, into `colors`, which has room for `most`. How many there
/// were.
///
/// # Safety
/// `pixels` is `count` words and `colors` is `most`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_photo_colors(pixels: *const u32, count: usize, colors: *mut u32, most: usize) -> usize {
    if count == 0 || most == 0 {
        return 0;
    }
    let found = photo_colors(unsafe { std::slice::from_raw_parts(pixels, count) }, most);
    unsafe { std::slice::from_raw_parts_mut(colors, found.len()) }.copy_from_slice(&found);
    found.len()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scattered(parts: &[(u32, usize)]) -> Vec<u32> {
        // A little noise on each, as a photo has.
        let mut seed = 7u32;
        let mut noise = || {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            ((seed >> 24) as i32 % 9) - 4
        };
        let mut pixels = Vec::new();
        for &(color, count) in parts {
            for _ in 0..count {
                let [r, g, b, a] = color.to_be_bytes();
                let moved = [r, g, b].map(|v| (i32::from(v) + noise()).clamp(0, 255) as u8);
                pixels.push(u32::from_be_bytes([moved[0], moved[1], moved[2], a]));
            }
        }
        pixels
    }

    fn near(a: u32, b: u32) -> bool {
        a.to_be_bytes().iter().zip(b.to_be_bytes()).all(|(a, b)| a.abs_diff(b) < 14)
    }

    #[test]
    fn the_colors_of_a_photo_most_first() {
        let (sky, sand, leaf, coat) = (0x7FB2_E5FF, 0xD9B3_82FF, 0x2F6B_3AFF, 0xC92A_33FF);
        let found = photo_colors(&scattered(&[(sand, 900), (sky, 2400), (coat, 60), (leaf, 700)]), 6);
        assert_eq!(found.len(), 4, "{found:08X?}");
        for (found, want) in found.iter().zip([sky, sand, leaf, coat]) {
            assert!(near(*found, want), "{found:08X} for {want:08X}");
        }
    }

    #[test]
    fn a_small_bright_thing_is_found_and_a_speck_is_not() {
        let found = photo_colors(&scattered(&[(0x5058_60FF, 4000), (0xF2B9_1DFF, 40), (0xE93D_A1FF, 4)]), 6);
        assert!(found.iter().any(|c| near(*c, 0xF2B9_1DFF)), "{found:08X?}");
        assert!(!found.iter().any(|c| near(*c, 0xE93D_A1FF)), "{found:08X?}");
    }

    #[test]
    fn shades_that_look_alike_are_one_color_and_there_are_no_more_than_asked_for() {
        assert_eq!(photo_colors(&scattered(&[(0x4070_A0FF, 500), (0x4373_A4FF, 500)]), 6).len(), 1);
        let rainbow: Vec<(u32, usize)> = (0..24)
            .map(|n| (crate::appearance::tint_rgba(crate::appearance::Tint { hue: f64::from(n) / 24.0, vividness: 0.9, lightness: 0.6 }), 100))
            .collect();
        for most in 1..=6 {
            assert_eq!(photo_colors(&scattered(&rainbow), most).len(), most);
        }
    }

    #[test]
    fn paper_and_what_is_clear_are_left_out() {
        let found = photo_colors(&scattered(&[(0xFDFD_FCFF, 5000), (0x2020_28FF, 200), (0x00FF_0000, 5000)]), 6);
        assert_eq!(found.len(), 1, "{found:08X?}");
        assert!(near(found[0], 0x2020_28FF));
        assert_eq!(photo_colors(&[0xFFFF_FFFF; 10], 6), [0xFFFF_FFFF], "but a white photo is white");
        assert!(photo_colors(&[], 6).is_empty());
        assert!(photo_colors(&[0x1234_5600], 6).is_empty());
    }
}
