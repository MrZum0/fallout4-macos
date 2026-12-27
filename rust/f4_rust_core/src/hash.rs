//! Fast deterministic hashing utilities (FNV-1a 64-bit + SplitMix64 avalanche,
//! plus Bethesda BA2/BSA lowercase case-folding path hashers).

#[inline]
pub fn hash64(data: &[u8]) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for &b in data {
        h ^= u64::from(b);
        h = h.wrapping_mul(0x0000_0100_0000_01b3);
    }
    // SplitMix64 finalizer for strong avalanche on shader/cache keys
    h ^= h >> 30;
    h = h.wrapping_mul(0xbf58_476d_1ce4_e5b9);
    h ^= h >> 27;
    h = h.wrapping_mul(0x94d0_49bb_1331_11eb);
    h ^ (h >> 31)
}

/// Normalizes a Windows/Bethesda relative asset path (`\` -> `/`, ASCII lowercased,
/// strips leading `./`, `/`, or `data/` prefix when requested).
pub fn normalize_rel_path(raw: &str, strip_data_prefix: bool) -> String {
    let mut out = String::with_capacity(raw.len());
    let mut prev_slash = false;
    for ch in raw.chars() {
        let c = if ch == '\\' { '/' } else { ch.to_ascii_lowercase() };
        if c == '/' {
            if out.is_empty() || prev_slash {
                continue;
            }
            prev_slash = true;
            out.push('/');
        } else {
            prev_slash = false;
            out.push(c);
        }
    }
    while out.starts_with("./") {
        out.drain(..2);
    }
    if strip_data_prefix && out.starts_with("data/") {
        out.drain(..5);
    }
    if out.ends_with('/') {
        out.pop();
    }
    out
}

/// Bethesda FO4 BA2 hash (CRC32-like polynomial used in BA2 GNRL/DX10 directory tables).
pub fn ba2_name_hash(s: &str) -> u32 {
    let mut hash: u32 = 0;
    for b in s.bytes() {
        let mut c = b.to_ascii_lowercase();
        if c == b'/' {
            c = b'\\';
        }
        hash = hash.wrapping_mul(0x1003f).wrapping_add(u32::from(c));
    }
    hash
}
