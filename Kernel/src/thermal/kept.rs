// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

//! What the solids fill of a study's grid, kept a while, so that a study solved again with only
//! its loads, temperatures, fixtures or materials changed does not cast its rays again.
//!
//! What the rays find follows from the solids and the grid alone: the solids, which never change
//! once made and are named by their ids ([`crate::DMSolid`]), the grid's corner, spacing and
//! cells, and how many rays go across a cell. Those are the key, compared exactly, so a mix taken
//! from here is the one casting the rays again would make, to the last bit. A solid made again,
//! even the same, has another id, and its mix is made anew.

use std::sync::{Arc, Mutex};

use springrep::topo::Brep;

use super::Mix;

/// All a mix is made from but the solids themselves.
#[derive(PartialEq, Clone)]
struct Key {
    ids: Vec<u64>,
    origin: [u64; 3],
    spacing: u64,
    cells: [usize; 3],
    samples: usize,
}

/// The mixes made lately, the most recently used first: a few, and no more than [`Kept::ROOM`]
/// bytes of them, though the last is kept whatever its size.
struct Kept {
    entries: Vec<(Key, Arc<Mix>)>,
}

impl Kept {
    const ROOM: usize = 1 << 30;
    const MOST: usize = 4;

    fn shared() -> &'static Mutex<Kept> {
        static KEPT: Mutex<Kept> = Mutex::new(Kept { entries: Vec::new() });
        &KEPT
    }

    fn take(key: &Key) -> Option<Arc<Mix>> {
        let mut kept = Self::shared().lock().ok()?;
        let at = kept.entries.iter().position(|(k, _)| k == key)?;
        let entry = kept.entries.remove(at);
        let mix = entry.1.clone();
        kept.entries.insert(0, entry);
        Some(mix)
    }

    fn keep(key: Key, mix: Arc<Mix>) {
        let Ok(mut kept) = Self::shared().lock() else { return };
        kept.entries.retain(|(k, _)| *k != key);
        kept.entries.insert(0, (key, mix));
        let (mut used, mut count) = (0, 0);
        kept.entries.retain(|(_, mix)| {
            used += mix.bytes();
            count += 1;
            count == 1 || (count <= Self::MOST && used <= Self::ROOM)
        });
    }
}

/// What `solids` fill of the grid of `n` cells of side `d` from `origin`, `samples` rays across
/// a cell each way: as [`Mix::new`] makes it, or as it made it before for the same solids, by
/// their `ids`, and the same grid. With no ids, or not one for each solid, it is made and not
/// kept.
pub fn mix(
    solids: &[&Brep], ids: &[u64], origin: [f64; 3], d: f64, n: [usize; 3], samples: usize,
) -> Result<Arc<Mix>, String> {
    if ids.is_empty() || ids.len() != solids.len() {
        return Mix::new(solids, origin, d, n, samples).map(Arc::new);
    }
    let key = Key { ids: ids.to_vec(), origin: origin.map(f64::to_bits), spacing: d.to_bits(), cells: n, samples };
    if let Some(mix) = Kept::take(&key) {
        #[cfg(test)]
        TAKEN.with(|taken| taken.set(taken.get() + 1));
        return Ok(mix);
    }
    let mix = Arc::new(Mix::new(solids, origin, d, n, samples)?);
    Kept::keep(key, mix.clone());
    Ok(mix)
}

#[cfg(test)]
thread_local! {
    /// How many mixes this thread has taken from those kept, for the tests.
    pub static TAKEN: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

impl Mix {
    /// About how many bytes it holds.
    fn bytes(&self) -> usize {
        let shares: usize = self.shares.iter().map(|s| s.f.len() * 6).sum();
        let casts: usize = self.casts.iter().map(|c| c.rays.len() * 24 + c.inside.len() * 32).sum();
        self.labels.len() * 2 + self.starts.len() * 4 + self.parts.len() * 8 + shares + casts
    }
}
