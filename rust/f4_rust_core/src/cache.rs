//! Bounded concurrent LRU cache with single-flight `OnceLock` deduplication.
//!
//! Architecture inspired by `julianthomas04/OpenFO4`'s `shared_cache.rs`:
//! - Loaders execute OUTSIDE the mutex so concurrent misses on distinct keys run in parallel.
//! - Concurrent misses on the SAME key coalesce onto one `Arc<OnceLock<V>>` so heavy BA2
//!   decompressions and DXBC->MSL shader translations never duplicate work.
//! - Weight-bounded tick-LRU eviction keeps memory footprint predictable under heavy cell
//!   streaming in Downtown Boston and DLC worldspaces (Far Harbor, Nuka-World).

use std::collections::hash_map::Entry;
use std::collections::HashMap;
use std::hash::Hash;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};

struct CacheEntry<V> {
    value: V,
    weight: u64,
    last_use: u64,
}

struct CacheState<K, V> {
    map: HashMap<K, CacheEntry<V>>,
    inflight: HashMap<K, Arc<OnceLock<V>>>,
    total_weight: u64,
    tick: u64,
}

pub struct SharedCache<K, V> {
    state: Mutex<CacheState<K, V>>,
    max_weight: u64,
    hits: AtomicU64,
    misses: AtomicU64,
}

impl<K, V> SharedCache<K, V>
where
    K: Eq + Hash + Clone,
    V: Clone,
{
    pub fn new(max_weight: u64) -> Self {
        Self {
            state: Mutex::new(CacheState {
                map: HashMap::new(),
                inflight: HashMap::new(),
                total_weight: 0,
                tick: 0,
            }),
            max_weight: max_weight.max(1),
            hits: AtomicU64::new(0),
            misses: AtomicU64::new(0),
        }
    }

    pub fn hits(&self) -> u64 {
        self.hits.load(Ordering::Relaxed)
    }

    pub fn misses(&self) -> u64 {
        self.misses.load(Ordering::Relaxed)
    }

    pub fn len(&self) -> usize {
        self.state.lock().map(|s| s.map.len()).unwrap_or(0)
    }

    pub fn total_weight(&self) -> u64 {
        self.state.lock().map(|s| s.total_weight).unwrap_or(0)
    }

    pub fn get_or_load<F, W>(&self, key: K, loader: F, weigher: W) -> V
    where
        F: FnOnce(&K) -> V,
        W: Fn(&V) -> u64,
    {
        let (cell, is_owner) = {
            let mut guard = self.state.lock().expect("SharedCache mutex poisoned");
            guard.tick = guard.tick.wrapping_add(1);
            let now = guard.tick;
            if let Some(entry) = guard.map.get_mut(&key) {
                entry.last_use = now;
                let val = entry.value.clone();
                drop(guard);
                self.hits.fetch_add(1, Ordering::Relaxed);
                return val;
            }
            match guard.inflight.entry(key.clone()) {
                Entry::Occupied(occ) => (Arc::clone(occ.get()), false),
                Entry::Vacant(vac) => {
                    let c = Arc::new(OnceLock::new());
                    vac.insert(Arc::clone(&c));
                    (c, true)
                }
            }
        };

        if !is_owner {
            self.hits.fetch_add(1, Ordering::Relaxed);
            return cell.wait().clone();
        }

        self.misses.fetch_add(1, Ordering::Relaxed);
        let value = loader(&key);
        let weight = weigher(&value).max(1);
        let _ = cell.set(value.clone());

        let mut guard = self.state.lock().expect("SharedCache mutex poisoned");
        guard.inflight.remove(&key);
        guard.tick = guard.tick.wrapping_add(1);
        let now = guard.tick;

        if let Some(old) = guard.map.insert(
            key,
            CacheEntry {
                value: value.clone(),
                weight,
                last_use: now,
            },
        ) {
            guard.total_weight = guard.total_weight.saturating_sub(old.weight);
        }
        guard.total_weight = guard.total_weight.saturating_add(weight);

        while guard.total_weight > self.max_weight && guard.map.len() > 1 {
            let victim = guard
                .map
                .iter()
                .min_by_key(|(_, e)| e.last_use)
                .map(|(k, _)| k.clone());
            if let Some(vk) = victim {
                if let Some(removed) = guard.map.remove(&vk) {
                    guard.total_weight = guard.total_weight.saturating_sub(removed.weight);
                }
            } else {
                break;
            }
        }
        value
    }
}
