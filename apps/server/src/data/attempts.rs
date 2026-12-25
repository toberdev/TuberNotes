//! How often somebody has tried to sign in, in memory: a restart forgets it.

use std::{
    collections::HashMap,
    sync::{Arc, Mutex, PoisonError},
    time::{Duration, Instant},
};

const WINDOW: Duration = Duration::from_secs(15 * 60);
const MOST: u32 = 10;
/// Past this many, those whose time is up are cleared out.
const CROWD: usize = 10_000;

#[derive(Clone, Default)]
pub struct Attempts(Arc<Mutex<HashMap<String, (Instant, u32)>>>);

impl Attempts {
    /// Counts a try by `who`. Answers whether it may go on.
    #[must_use]
    pub fn allow(&self, who: &str) -> bool {
        let mut held = self.0.lock().unwrap_or_else(PoisonError::into_inner);
        let now = Instant::now();
        if held.len() > CROWD {
            held.retain(|_, (since, _)| now.duration_since(*since) < WINDOW);
        }
        let entry = held.entry(who.to_owned()).or_insert((now, 0));
        if now.duration_since(entry.0) >= WINDOW {
            *entry = (now, 0);
        }
        entry.1 += 1;
        entry.1 <= MOST
    }

    /// `who` got it right.
    pub fn clear(&self, who: &str) {
        self.0.lock().unwrap_or_else(PoisonError::into_inner).remove(who);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_eleventh_try_waits_and_another_person_does_not() {
        let attempts = Attempts::default();
        for _ in 0..MOST {
            assert!(attempts.allow("a"));
        }
        assert!(!attempts.allow("a"));
        assert!(attempts.allow("b"));
        attempts.clear("a");
        assert!(attempts.allow("a"));
    }
}
