//! Sharded size-class slab allocator for Creation Engine memory hot-paths.
//!
//! Fallout 4's original `MemoryManager` / `ScrapHeap` suffers severe lock contention and
//! fragmentation across background streaming threads. Inspired by `OpenFO4`'s allocator
//! strategy (and Buffout 4's memory manager replacement), small allocations (<= 4 KiB) are
//! served from sharded lock-striped free lists with 16-byte SIMD alignment (matching Win64
//! `malloc` / SSE/NEON alignment guarantees), while larger blocks delegate to `std::alloc`.

use std::alloc::{alloc, alloc_zeroed, dealloc, Layout};
use std::ptr;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};

const HEADER_MAGIC: u64 = 0x4634_4D41_435F_414C; // "F4MAC_AL"
const HEADER_SIZE: usize = std::mem::size_of::<AllocHeader>();
const NUM_CLASSES: usize = 8;
const CLASS_SIZES: [usize; NUM_CLASSES] = [32, 64, 128, 256, 512, 1024, 2048, 4096];
const MAX_CACHED_PER_CLASS: usize = 256;

#[repr(C, align(16))]
struct AllocHeader {
    magic: u64,
    req_size: usize,
    actual_size: usize,
    align: usize,
    class_idx: i32,
    _pad: u32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct F4AllocStats {
    pub total_allocs: u64,
    pub total_frees: u64,
    pub live_bytes: u64,
    pub peak_bytes: u64,
    pub slab_hits: u64,
}

struct SlabPool {
    bins: [Mutex<Vec<usize>>; NUM_CLASSES],
    total_allocs: AtomicU64,
    total_frees: AtomicU64,
    live_bytes: AtomicU64,
    peak_bytes: AtomicU64,
    slab_hits: AtomicU64,
}

impl SlabPool {
    fn new() -> Self {
        Self {
            bins: std::array::from_fn(|_| Mutex::new(Vec::with_capacity(64))),
            total_allocs: AtomicU64::new(0),
            total_frees: AtomicU64::new(0),
            live_bytes: AtomicU64::new(0),
            peak_bytes: AtomicU64::new(0),
            slab_hits: AtomicU64::new(0),
        }
    }

    fn record_alloc(&self, bytes: u64) {
        self.total_allocs.fetch_add(1, Ordering::Relaxed);
        let live = self.live_bytes.fetch_add(bytes, Ordering::Relaxed) + bytes;
        let mut peak = self.peak_bytes.load(Ordering::Relaxed);
        while live > peak {
            match self.peak_bytes.compare_exchange_weak(
                peak,
                live,
                Ordering::Relaxed,
                Ordering::Relaxed,
            ) {
                Ok(_) => break,
                Err(cur) => peak = cur,
            }
        }
    }

    fn record_free(&self, bytes: u64) {
        self.total_frees.fetch_add(1, Ordering::Relaxed);
        self.live_bytes.fetch_sub(bytes, Ordering::Relaxed);
    }
}

fn pool() -> &'static SlabPool {
    static POOL: OnceLock<SlabPool> = OnceLock::new();
    POOL.get_or_init(SlabPool::new)
}

fn class_for(size: usize) -> Option<usize> {
    CLASS_SIZES.iter().position(|&c| size <= c)
}

pub fn fast_aligned_alloc(size: usize, alignment: usize) -> *mut u8 {
    let req_size = size.max(1);
    let eff_align = alignment.max(16).next_power_of_two();
    let p = pool();

    if eff_align <= 16 {
        if let Some(ci) = class_for(req_size) {
            let slot_size = CLASS_SIZES[ci];
            if let Ok(mut bin) = p.bins[ci].lock() {
                if let Some(raw_addr) = bin.pop() {
                    p.slab_hits.fetch_add(1, Ordering::Relaxed);
                    p.record_alloc(slot_size as u64);
                    let hdr = raw_addr as *mut AllocHeader;
                    unsafe {
                        (*hdr).req_size = req_size;
                        return (raw_addr as *mut u8).add(HEADER_SIZE);
                    }
                }
            }
            let total = HEADER_SIZE + slot_size;
            let layout = match Layout::from_size_align(total, 16) {
                Ok(l) => l,
                Err(_) => return ptr::null_mut(),
            };
            let raw = unsafe { alloc(layout) };
            if raw.is_null() {
                return ptr::null_mut();
            }
            unsafe {
                let hdr = raw as *mut AllocHeader;
                hdr.write(AllocHeader {
                    magic: HEADER_MAGIC,
                    req_size,
                    actual_size: slot_size,
                    align: 16,
                    class_idx: ci as i32,
                    _pad: 0,
                });
            }
            p.record_alloc(slot_size as u64);
            return unsafe { raw.add(HEADER_SIZE) };
        }
    }

    let hdr_pad = HEADER_SIZE.max(eff_align);
    let total = match hdr_pad.checked_add(req_size) {
        Some(t) => t,
        None => return ptr::null_mut(),
    };
    let layout = match Layout::from_size_align(total, eff_align) {
        Ok(l) => l,
        Err(_) => return ptr::null_mut(),
    };
    let raw = unsafe { alloc(layout) };
    if raw.is_null() {
        return ptr::null_mut();
    }
    let user_ptr = unsafe { raw.add(hdr_pad) };
    let hdr = unsafe { (user_ptr.sub(HEADER_SIZE)) as *mut AllocHeader };
    unsafe {
        hdr.write(AllocHeader {
            magic: HEADER_MAGIC,
            req_size,
            actual_size: total,
            align: eff_align,
            class_idx: -1,
            _pad: hdr_pad as u32,
        });
    }
    p.record_alloc(req_size as u64);
    user_ptr
}

pub fn fast_calloc(count: usize, size: usize) -> *mut u8 {
    let total = match count.checked_mul(size) {
        Some(t) => t,
        None => return ptr::null_mut(),
    };
    if total > 4096 {
        let eff_align = 16;
        let alloc_total = HEADER_SIZE + total.max(1);
        let layout = match Layout::from_size_align(alloc_total, eff_align) {
            Ok(l) => l,
            Err(_) => return ptr::null_mut(),
        };
        let raw = unsafe { alloc_zeroed(layout) };
        if raw.is_null() {
            return ptr::null_mut();
        }
        unsafe {
            let hdr = raw as *mut AllocHeader;
            hdr.write(AllocHeader {
                magic: HEADER_MAGIC,
                req_size: total.max(1),
                actual_size: alloc_total,
                align: eff_align,
                class_idx: -1,
                _pad: HEADER_SIZE as u32,
            });
        }
        pool().record_alloc(total.max(1) as u64);
        return unsafe { raw.add(HEADER_SIZE) };
    }
    let p = fast_aligned_alloc(total.max(1), 16);
    if !p.is_null() {
        unsafe { ptr::write_bytes(p, 0, total) };
    }
    p
}

pub fn fast_realloc(ptr: *mut u8, new_size: usize) -> *mut u8 {
    if ptr.is_null() {
        return fast_aligned_alloc(new_size, 16);
    }
    if new_size == 0 {
        fast_free(ptr);
        return ptr::null_mut();
    }
    let hdr = unsafe { (ptr.sub(HEADER_SIZE)) as *mut AllocHeader };
    let (old_req, old_actual, align, ci) = unsafe {
        if (*hdr).magic != HEADER_MAGIC {
            return ptr::null_mut();
        }
        ((*hdr).req_size, (*hdr).actual_size, (*hdr).align, (*hdr).class_idx)
    };
    if ci >= 0 && new_size <= old_actual {
        unsafe { (*hdr).req_size = new_size };
        return ptr;
    }
    let next = fast_aligned_alloc(new_size, align);
    if next.is_null() {
        return ptr::null_mut();
    }
    unsafe {
        ptr::copy_nonoverlapping(ptr, next, old_req.min(new_size));
    }
    fast_free(ptr);
    next
}

pub fn fast_free(ptr: *mut u8) {
    if ptr.is_null() {
        return;
    }
    let hdr = unsafe { (ptr.sub(HEADER_SIZE)) as *mut AllocHeader };
    let p = pool();
    unsafe {
        if (*hdr).magic != HEADER_MAGIC {
            return;
        }
        let ci = (*hdr).class_idx;
        if ci >= 0 && (ci as usize) < NUM_CLASSES {
            let slot_size = (*hdr).actual_size;
            let raw = ptr.sub(HEADER_SIZE);
            p.record_free(slot_size as u64);
            if let Ok(mut bin) = p.bins[ci as usize].lock() {
                if bin.len() < MAX_CACHED_PER_CLASS {
                    bin.push(raw as usize);
                    return;
                }
            }
            (*hdr).magic = 0;
            if let Ok(layout) = Layout::from_size_align(HEADER_SIZE + slot_size, 16) {
                dealloc(raw, layout);
            }
            return;
        }
        let req = (*hdr).req_size;
        let total = (*hdr).actual_size;
        let align = (*hdr).align;
        let hdr_pad = (*hdr)._pad as usize;
        (*hdr).magic = 0;
        p.record_free(req as u64);
        let raw = ptr.sub(hdr_pad);
        if let Ok(layout) = Layout::from_size_align(total, align) {
            dealloc(raw, layout);
        }
    }
}

pub fn stats() -> F4AllocStats {
    let p = pool();
    F4AllocStats {
        total_allocs: p.total_allocs.load(Ordering::Relaxed),
        total_frees: p.total_frees.load(Ordering::Relaxed),
        live_bytes: p.live_bytes.load(Ordering::Relaxed),
        peak_bytes: p.peak_bytes.load(Ordering::Relaxed),
        slab_hits: p.slab_hits.load(Ordering::Relaxed),
    }
}
