//! Positions: bytes that order siblings, with one more always mintable
//! between any two (Docs/Format.md, *Positions*).

use super::codec::Id;
use std::collections::HashMap;

/// A position strictly between `low` and `high`, `None` being past every
/// position. Never ends in a zero byte, so one more always fits after it.
pub fn between(low: &[u8], high: Option<&[u8]>) -> Vec<u8> {
    if let Some(high) = high {
        assert!(low < high, "no position fits between {low:?} and {high:?}");
        assert!(!high.is_empty(), "nothing sorts before the empty position");
    }
    let mut out = Vec::with_capacity(low.len() + 1);
    let mut open = high.is_none();
    for i in 0.. {
        let lo = u32::from(low.get(i).copied().unwrap_or(0));
        let hi = if open { 256 } else { u32::from(high.and_then(|h| h.get(i).copied()).unwrap_or(0)) };
        // Past every position, beside a digit `low` has, the next value is
        // the closest: appending, the common case, then grows a byte only
        // every 127 positions instead of every eight.
        if open && i < low.len() && lo + 1 < 256 {
            out.push((lo + 1) as u8);
            return out;
        }
        if hi > lo + 1 {
            out.push(((lo + hi) / 2) as u8);
            return out;
        }
        out.push(lo as u8);
        if hi == lo + 1 {
            open = true;
        }
    }
    unreachable!()
}

/// New positions for `desired`, an order of siblings, given `current`, the
/// siblings as they are listed now with their positions. The longest run of
/// siblings already in the desired order keeps its positions; every other
/// one, new ones included, is given a position between its kept
/// neighbours. Returns only what must be set.
pub fn reorder(current: &[(Id, Vec<u8>)], desired: &[Id]) -> Vec<(Id, Vec<u8>)> {
    let held: HashMap<Id, &[u8]> = current.iter().map(|(id, p)| (*id, p.as_slice())).collect();
    let mut seen = std::collections::HashSet::with_capacity(desired.len());
    for id in desired {
        assert!(seen.insert(*id), "{id:?} is ordered twice");
    }
    // The longest strictly increasing run of held positions, in desired
    // order: patience sorting over the positions.
    let candidates: Vec<(usize, &[u8])> = desired
        .iter()
        .enumerate()
        .filter_map(|(i, id)| held.get(id).filter(|p| !p.is_empty()).map(|p| (i, *p)))
        .collect();
    let mut tails: Vec<usize> = Vec::new();
    let mut back: Vec<Option<usize>> = vec![None; candidates.len()];
    for (k, (_, position)) in candidates.iter().enumerate() {
        let slot = tails.partition_point(|&t| candidates[t].1 < *position);
        back[k] = if slot > 0 { Some(tails[slot - 1]) } else { None };
        if slot == tails.len() {
            tails.push(k);
        } else {
            tails[slot] = k;
        }
    }
    let mut kept = vec![false; desired.len()];
    let mut at = tails.last().copied();
    while let Some(k) = at {
        kept[candidates[k].0] = true;
        at = back[k];
    }

    let mut moves = Vec::new();
    let mut low: Vec<u8> = Vec::new();
    let mut i = 0;
    while i < desired.len() {
        if kept[i] {
            low = held[&desired[i]].to_vec();
            i += 1;
            continue;
        }
        let end = (i..desired.len()).find(|&j| kept[j]).unwrap_or(desired.len());
        let high = (end < desired.len()).then(|| held[&desired[end]]);
        for id in &desired[i..end] {
            let position = between(&low, high);
            moves.push((*id, position.clone()));
            low = position;
        }
        i = end;
    }
    moves
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_position_always_fits_between_two_and_never_ends_in_zero() {
        let mut low = Vec::new();
        let high = vec![0x01];
        for _ in 0..200 {
            let next = between(&low, Some(&high));
            assert!(low < next && next < high);
            assert_ne!(next.last(), Some(&0));
            low = next;
        }
        let mut last = vec![0x80];
        for _ in 0..1000 {
            let next = between(&last, None);
            assert!(next > last && next.last() != Some(&0));
            last = next;
        }
        assert!(last.len() <= 9, "appending stays short: {}", last.len());
        let a = vec![0x10, 0xFF, 0xFF];
        let b = vec![0x11];
        let mid = between(&a, Some(&b));
        assert!(a < mid && mid < b);
    }

    fn apply(current: &[(Id, Vec<u8>)], moves: &[(Id, Vec<u8>)]) -> Vec<Id> {
        let mut all: HashMap<Id, Vec<u8>> = current.iter().cloned().collect();
        all.extend(moves.iter().cloned());
        let mut listed: Vec<(Vec<u8>, Id)> = all.into_iter().map(|(id, p)| (p, id)).collect();
        listed.sort();
        listed.into_iter().map(|(_, id)| id).collect()
    }

    #[test]
    fn a_reorder_moves_only_what_left_the_order() {
        let id = |n: u8| [n; 16];
        let mut current = Vec::new();
        let mut low = Vec::new();
        for n in 1..=6 {
            low = between(&low, None);
            current.push((id(n), low.clone()));
        }
        let desired = [id(1), id(5), id(2), id(3), id(4), id(6)];
        let moves = reorder(&current, &desired);
        assert_eq!(moves.len(), 1, "one page moved");
        assert_eq!(apply(&current, &moves), desired);

        let desired = [id(9), id(1), id(2), id(8), id(3), id(4), id(5), id(6), id(7)];
        let moves = reorder(&current, &desired);
        assert_eq!(moves.iter().map(|m| m.0).collect::<Vec<_>>(), [id(9), id(8), id(7)]);
        assert_eq!(apply(&current, &moves), desired);

        let reversed: Vec<Id> = (1..=6).rev().map(id).collect();
        let moves = reorder(&current, &reversed);
        assert_eq!(moves.len(), 5);
        assert_eq!(apply(&current, &moves), reversed);
    }

    #[test]
    fn siblings_sharing_a_position_are_parted() {
        let id = |n: u8| [n; 16];
        let current = vec![(id(1), vec![0x80]), (id(2), vec![0x80]), (id(3), vec![0xC0])];
        let desired = [id(2), id(1), id(3)];
        let moves = reorder(&current, &desired);
        assert_eq!(apply(&current, &moves), desired);
    }
}
