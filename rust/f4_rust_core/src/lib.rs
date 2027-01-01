//! MacFO4 Rust Performance Core (`libf4_rust_core`)
//!
//! C-ABI static library providing Apple Silicon accelerated subsystems inspired by
//! `julianthomas04/OpenFO4` and integrated directly into the `f4_decomp` native macOS runtime.

pub mod alloc;
pub mod audio;
pub mod ba2;
pub mod cache;
pub mod dds;
pub mod dxbc;
pub mod hash;
pub mod plugins;
pub mod savegame;
pub mod vfs;

use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_int};
use std::path::Path;
use std::ptr;
use std::slice;

use crate::alloc::F4AllocStats;
use crate::audio::F4AudioClipInfo;
use crate::ba2::{Ba2Archive, Ba2Kind};
use crate::dds::F4DdsInfo;
use crate::dxbc::F4DxbcShaderInfo;
use crate::vfs::Vfs;

#[repr(C)]
pub struct F4Ba2Info {
    pub version: u32,
    pub is_dx10: u32,
    pub file_count: u32,
    pub name_table_offset: u64,
}

#[repr(C)]
pub struct F4DlcStatus {
    pub filename: [c_char; 64],
    pub display_name: [c_char; 64],
    pub steam_appid: u32,
    pub present: u32,
    pub enabled: u32,
    pub is_esl: u32,
    pub record_count: u32,
}

#[repr(C)]
pub struct F4SaveHeaderC {
    pub save_number: u32,
    pub player_level: u32,
    pub plugin_count: u32,
    pub player_name: [c_char; 64],
    pub location: [c_char; 128],
    pub playtime: [c_char; 32],
}

fn cstr_to_str<'a>(p: *const c_char) -> Option<&'a str> {
    if p.is_null() {
        return None;
    }
    unsafe { CStr::from_ptr(p).to_str().ok() }
}

fn copy_str_to_fixed<const N: usize>(src: &str, dst: &mut [c_char; N]) {
    dst.fill(0);
    let bytes = src.as_bytes();
    let n = bytes.len().min(N - 1);
    for i in 0..n {
        dst[i] = bytes[i] as c_char;
    }
}

/* ---- Allocator FFI ---- */

#[unsafe(no_mangle)]
pub extern "C" fn f4_rust_alloc(size: usize) -> *mut u8 {
    alloc::fast_aligned_alloc(size, 16)
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_rust_aligned_alloc(size: usize, alignment: usize) -> *mut u8 {
    alloc::fast_aligned_alloc(size, alignment)
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_rust_calloc(count: usize, size: usize) -> *mut u8 {
    alloc::fast_calloc(count, size)
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_rust_realloc(ptr: *mut u8, new_size: usize) -> *mut u8 {
    alloc::fast_realloc(ptr, new_size)
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_rust_free(ptr: *mut u8) {
    alloc::fast_free(ptr);
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_rust_alloc_stats(out_stats: *mut F4AllocStats) {
    if !out_stats.is_null() {
        unsafe { *out_stats = alloc::stats() };
    }
}

/* ---- BA2 FFI ---- */

#[unsafe(no_mangle)]
pub extern "C" fn f4_ba2_open(path: *const c_char) -> *mut Ba2Archive {
    let Some(s) = cstr_to_str(path) else {
        return ptr::null_mut();
    };
    match Ba2Archive::open(s) {
        Ok(arc) => Box::into_raw(Box::new(arc)),
        Err(_) => ptr::null_mut(),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_ba2_close(handle: *mut Ba2Archive) {
    if !handle.is_null() {
        unsafe { drop(Box::from_raw(handle)) };
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_ba2_get_info(handle: *const Ba2Archive, out_info: *mut F4Ba2Info) -> c_int {
    if handle.is_null() || out_info.is_null() {
        return -1;
    }
    let arc = unsafe { &*handle };
    unsafe {
        *out_info = F4Ba2Info {
            version: arc.version,
            is_dx10: u32::from(arc.kind == Ba2Kind::Dx10),
            file_count: arc.file_count,
            name_table_offset: arc.name_table_offset,
        };
    }
    0
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_ba2_contains(handle: *const Ba2Archive, rel_path: *const c_char) -> c_int {
    if handle.is_null() {
        return 0;
    }
    let Some(rel) = cstr_to_str(rel_path) else {
        return 0;
    };
    let arc = unsafe { &*handle };
    c_int::from(arc.contains(rel))
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_ba2_extract_file(
    handle: *const Ba2Archive,
    rel_path: *const c_char,
    out_buf: *mut *mut u8,
    out_len: *mut usize,
) -> c_int {
    if handle.is_null() || out_buf.is_null() || out_len.is_null() {
        return -1;
    }
    let Some(rel) = cstr_to_str(rel_path) else {
        return -1;
    };
    let arc = unsafe { &*handle };
    match arc.extract(rel) {
        Ok(mut vec) => {
            vec.shrink_to_fit();
            let len = vec.len();
            let p = vec.as_mut_ptr();
            std::mem::forget(vec);
            unsafe {
                *out_buf = p;
                *out_len = len;
            }
            0
        }
        Err(_) => -1,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_rust_free_buffer(buf: *mut u8, len: usize) {
    if !buf.is_null() {
        unsafe { drop(Vec::from_raw_parts(buf, len, len)) };
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_ba2_transcode_v7_to_v1(
    src_path: *const c_char,
    dst_path: *const c_char,
) -> c_int {
    let (Some(src), Some(dst)) = (cstr_to_str(src_path), cstr_to_str(dst_path)) else {
        return -1;
    };
    match ba2::transcode_ba2_v7_to_v1(src, dst) {
        Ok(_) => 0,
        Err(_) => -1,
    }
}

/* ---- VFS FFI ---- */

#[unsafe(no_mangle)]
pub extern "C" fn f4_vfs_create(game_root: *const c_char) -> *mut Vfs {
    let Some(root) = cstr_to_str(game_root) else {
        return ptr::null_mut();
    };
    Box::into_raw(Box::new(Vfs::new(root)))
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_vfs_destroy(vfs: *mut Vfs) {
    if !vfs.is_null() {
        unsafe { drop(Box::from_raw(vfs)) };
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_vfs_mount_ba2(vfs: *mut Vfs, ba2_path: *const c_char) -> c_int {
    if vfs.is_null() {
        return -1;
    }
    let Some(p) = cstr_to_str(ba2_path) else {
        return -1;
    };
    let v = unsafe { &mut *vfs };
    match v.mount_ba2(p) {
        Ok(cnt) => cnt as c_int,
        Err(_) => -1,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_vfs_mount_directory(
    vfs: *mut Vfs,
    dir_path: *const c_char,
    priority: c_int,
) -> c_int {
    if vfs.is_null() {
        return -1;
    }
    let Some(p) = cstr_to_str(dir_path) else {
        return -1;
    };
    let v = unsafe { &mut *vfs };
    match v.mount_directory(p, priority) {
        Ok(cnt) => cnt as c_int,
        Err(_) => -1,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_vfs_resolve_path(
    vfs: *const Vfs,
    win_path: *const c_char,
    out_buf: *mut c_char,
    out_cap: usize,
) -> c_int {
    if vfs.is_null() || out_buf.is_null() || out_cap == 0 {
        return -1;
    }
    let Some(wp) = cstr_to_str(win_path) else {
        return -1;
    };
    let v = unsafe { &*vfs };
    let Some(resolved) = v.resolve_disk_path(wp) else {
        return -1;
    };
    let Some(s) = resolved.to_str() else {
        return -1;
    };
    let bytes = s.as_bytes();
    if bytes.len() + 1 > out_cap {
        return -2;
    }
    unsafe {
        ptr::copy_nonoverlapping(bytes.as_ptr(), out_buf as *mut u8, bytes.len());
        *out_buf.add(bytes.len()) = 0;
    }
    0
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_vfs_read_file(
    vfs: *const Vfs,
    win_path: *const c_char,
    out_buf: *mut *mut u8,
    out_len: *mut usize,
) -> c_int {
    if vfs.is_null() || out_buf.is_null() || out_len.is_null() {
        return -1;
    }
    let Some(wp) = cstr_to_str(win_path) else {
        return -1;
    };
    let v = unsafe { &*vfs };
    let Some(arc) = v.read_file(wp) else {
        return -1;
    };
    let mut vec = (*arc).clone();
    vec.shrink_to_fit();
    let len = vec.len();
    let p = vec.as_mut_ptr();
    std::mem::forget(vec);
    unsafe {
        *out_buf = p;
        *out_len = len;
    }
    0
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_vfs_cache_hits(vfs: *const Vfs) -> u64 {
    if vfs.is_null() {
        0
    } else {
        unsafe { (&*vfs).cache_hits() }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_vfs_cache_misses(vfs: *const Vfs) -> u64 {
    if vfs.is_null() {
        0
    } else {
        unsafe { (&*vfs).cache_misses() }
    }
}

/* ---- Plugins & DLCs FFI ---- */

#[unsafe(no_mangle)]
pub extern "C" fn f4_plugins_scan_dlcs(
    data_dir: *const c_char,
    out_list: *mut F4DlcStatus,
    max_items: usize,
) -> c_int {
    if out_list.is_null() || max_items == 0 {
        return -1;
    }
    let Some(dir) = cstr_to_str(data_dir) else {
        return -1;
    };
    let scanned = plugins::scan_data_plugins(dir);
    let count = scanned.len().min(max_items);
    for (i, item) in scanned.iter().take(count).enumerate() {
        let mut st = F4DlcStatus {
            filename: [0; 64],
            display_name: [0; 64],
            steam_appid: item.steam_appid,
            present: u32::from(item.present),
            enabled: u32::from(item.enabled),
            is_esl: u32::from(item.is_esl),
            record_count: item.record_count,
        };
        copy_str_to_fixed(&item.filename, &mut st.filename);
        copy_str_to_fixed(&item.display_name, &mut st.display_name);
        unsafe { out_list.add(i).write(st) };
    }
    count as c_int
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_plugins_write_load_order(
    data_dir: *const c_char,
    plugins_txt_path: *const c_char,
    dlclist_txt_path: *const c_char,
) -> c_int {
    let (Some(d), Some(p), Some(dl)) = (
        cstr_to_str(data_dir),
        cstr_to_str(plugins_txt_path),
        cstr_to_str(dlclist_txt_path),
    ) else {
        return -1;
    };
    match plugins::write_load_order_files(d, p, dl) {
        Ok(cnt) => cnt as c_int,
        Err(_) => -1,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_plugins_write_filtered_load_order(
    data_dir: *const c_char,
    plugins_txt_path: *const c_char,
    dlclist_txt_path: *const c_char,
    enabled_csv: *const c_char,
) -> c_int {
    let (Some(d), Some(p), Some(dl)) = (
        cstr_to_str(data_dir),
        cstr_to_str(plugins_txt_path),
        cstr_to_str(dlclist_txt_path),
    ) else {
        return -1;
    };
    let filter_set = cstr_to_str(enabled_csv).map(|csv| {
        csv.split(',')
            .map(|s| s.trim().to_ascii_lowercase())
            .filter(|s| !s.is_empty())
            .collect::<std::collections::HashSet<String>>()
    });
    match plugins::write_filtered_load_order_files(d, p, dl, filter_set.as_ref()) {
        Ok((cnt, _skipped)) => cnt as c_int,
        Err(_) => -1,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_plugins_inspect_header(
    plugin_path: *const c_char,
    out_version: *mut f32,
    out_records: *mut u32,
    out_flags: *mut u32,
    out_master_count: *mut u32,
) -> c_int {
    let Some(p) = cstr_to_str(plugin_path) else {
        return -1;
    };
    match plugins::parse_tes4_header(p) {
        Ok(hdr) => {
            unsafe {
                if !out_version.is_null() {
                    *out_version = hdr.version;
                }
                if !out_records.is_null() {
                    *out_records = hdr.record_count;
                }
                if !out_flags.is_null() {
                    *out_flags = hdr.flags;
                }
                if !out_master_count.is_null() {
                    *out_master_count = hdr.masters.len() as u32;
                }
            }
            0
        }
        Err(_) => -1,
    }
}

/* ---- DXBC -> MSL FFI ---- */

#[unsafe(no_mangle)]
pub extern "C" fn f4_dxbc_inspect_rust(
    bytecode: *const u8,
    len: usize,
    out_info: *mut F4DxbcShaderInfo,
) -> c_int {
    if bytecode.is_null() || out_info.is_null() || len < 32 {
        return -1;
    }
    let slice = unsafe { slice::from_raw_parts(bytecode, len) };
    match dxbc::inspect_dxbc(slice) {
        Ok(info) => {
            unsafe { *out_info = info };
            0
        }
        Err(_) => -1,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_dxbc_translate_to_msl_rust(
    bytecode: *const u8,
    len: usize,
    cache_dir: *const c_char,
    out_msl: *mut *mut c_char,
    out_msl_len: *mut usize,
    out_info: *mut F4DxbcShaderInfo,
) -> c_int {
    if bytecode.is_null() || out_msl.is_null() || out_msl_len.is_null() || len < 32 {
        return -1;
    }
    let slice = unsafe { slice::from_raw_parts(bytecode, len) };
    let cdir = cstr_to_str(cache_dir).map(Path::new);
    match dxbc::translate_dxbc_to_msl(slice, cdir) {
        Ok((msl, info)) => {
            if !out_info.is_null() {
                unsafe { *out_info = info };
            }
            let slen = msl.len();
            let Ok(cs) = CString::new(msl) else {
                return -2;
            };
            unsafe {
                *out_msl = cs.into_raw();
                *out_msl_len = slen;
            }
            0
        }
        Err(_) => -1,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_rust_free_string(s: *mut c_char) {
    if !s.is_null() {
        unsafe { drop(CString::from_raw(s)) };
    }
}

/* ---- DDS FFI ---- */

#[unsafe(no_mangle)]
pub extern "C" fn f4_dds_parse_header(
    data: *const u8,
    len: usize,
    out_info: *mut F4DdsInfo,
) -> c_int {
    if data.is_null() || out_info.is_null() || len < 128 {
        return -1;
    }
    let slice = unsafe { slice::from_raw_parts(data, len) };
    match dds::parse_dds_header(slice) {
        Ok(info) => {
            unsafe { *out_info = info };
            0
        }
        Err(_) => -1,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_dxgi_to_mtl_pixel_format(dxgi_format: u32) -> u32 {
    dds::dxgi_to_mtl_pixel_format(dxgi_format)
}

/* ---- Audio FFI ---- */

#[unsafe(no_mangle)]
pub extern "C" fn f4_audio_inspect_buffer(
    data: *const u8,
    len: usize,
    out_info: *mut F4AudioClipInfo,
) -> c_int {
    if data.is_null() || out_info.is_null() {
        return -1;
    }
    let slice = unsafe { slice::from_raw_parts(data, len) };
    match audio::inspect_audio_buffer(slice) {
        Ok(info) => {
            unsafe { *out_info = info };
            0
        }
        Err(_) => -1,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_audio_mix_3d_stereo(
    mono_in: *const f32,
    frames: usize,
    listener_x: f32,
    listener_y: f32,
    listener_z: f32,
    forward_x: f32,
    forward_y: f32,
    forward_z: f32,
    source_x: f32,
    source_y: f32,
    source_z: f32,
    gain: f32,
    max_distance: f32,
    stereo_accum_out: *mut f32,
) {
    if mono_in.is_null() || stereo_accum_out.is_null() || frames == 0 {
        return;
    }
    let mono = unsafe { slice::from_raw_parts(mono_in, frames) };
    let stereo = unsafe { slice::from_raw_parts_mut(stereo_accum_out, frames * 2) };
    audio::mix_3d_stereo(
        mono,
        [listener_x, listener_y, listener_z],
        [forward_x, forward_y, forward_z],
        [source_x, source_y, source_z],
        gain,
        max_distance,
        stereo,
    );
}

/* ---- Savegame FFI ---- */

#[unsafe(no_mangle)]
pub extern "C" fn f4_save_parse_header(
    fos_path: *const c_char,
    out_header: *mut F4SaveHeaderC,
) -> c_int {
    if out_header.is_null() {
        return -1;
    }
    let Some(p) = cstr_to_str(fos_path) else {
        return -1;
    };
    match savegame::parse_fos_header(p) {
        Ok(hdr) => {
            let mut c = F4SaveHeaderC {
                save_number: hdr.save_number,
                player_level: hdr.player_level,
                plugin_count: hdr.plugin_count,
                player_name: [0; 64],
                location: [0; 128],
                playtime: [0; 32],
            };
            copy_str_to_fixed(&hdr.player_name, &mut c.player_name);
            copy_str_to_fixed(&hdr.location, &mut c.location);
            copy_str_to_fixed(&hdr.playtime, &mut c.playtime);
            unsafe { *out_header = c };
            0
        }
        Err(_) => -1,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn f4_rust_core_version() -> *const c_char {
    c"MacFO4-RustCore/0.7.0".as_ptr()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::sync::Arc;
    use std::thread;

    fn make_synthetic_ba2(version: u32, payload: &[u8], rel_name: &str) -> Vec<u8> {
        let mut out = Vec::new();
        out.extend_from_slice(b"BTDX");
        out.extend_from_slice(&version.to_le_bytes());
        out.extend_from_slice(b"GNRL");
        out.extend_from_slice(&1u32.to_le_bytes());
        let data_offset = 24u64 + 36u64;
        let name_offset = data_offset + payload.len() as u64;
        out.extend_from_slice(&name_offset.to_le_bytes());

        // 36-byte GNRL record
        out.extend_from_slice(&hash::ba2_name_hash(rel_name).to_le_bytes());
        out.extend_from_slice(b"txt\0");
        out.extend_from_slice(&0u32.to_le_bytes());
        out.extend_from_slice(&0x0010_0100u32.to_le_bytes());
        out.extend_from_slice(&data_offset.to_le_bytes());
        out.extend_from_slice(&0u32.to_le_bytes()); // uncompressed
        out.extend_from_slice(&(payload.len() as u32).to_le_bytes());
        out.extend_from_slice(&0xbaad_f00du32.to_le_bytes());

        out.extend_from_slice(payload);
        out.extend_from_slice(&(rel_name.len() as u16).to_le_bytes());
        out.extend_from_slice(rel_name.as_bytes());
        out
    }

    fn make_synthetic_tes4(version: f32, records: u32, flags: u32, masters: &[&str]) -> Vec<u8> {
        let mut sub = Vec::new();
        sub.extend_from_slice(b"HEDR");
        sub.extend_from_slice(&12u16.to_le_bytes());
        sub.extend_from_slice(&version.to_le_bytes());
        sub.extend_from_slice(&records.to_le_bytes());
        sub.extend_from_slice(&0x800u32.to_le_bytes());
        for m in masters {
            sub.extend_from_slice(b"MAST");
            sub.extend_from_slice(&((m.len() + 1) as u16).to_le_bytes());
            sub.extend_from_slice(m.as_bytes());
            sub.push(0);
            sub.extend_from_slice(b"DATA");
            sub.extend_from_slice(&8u16.to_le_bytes());
            sub.extend_from_slice(&0u64.to_le_bytes());
        }
        let mut rec = Vec::new();
        rec.extend_from_slice(b"TES4");
        rec.extend_from_slice(&(sub.len() as u32).to_le_bytes());
        rec.extend_from_slice(&flags.to_le_bytes());
        rec.extend_from_slice(&0u32.to_le_bytes());
        rec.extend_from_slice(&0u32.to_le_bytes());
        rec.extend_from_slice(&0u32.to_le_bytes());
        rec.extend_from_slice(&sub);
        rec
    }

    fn make_synthetic_dxbc_vs() -> Vec<u8> {
        // Minimal valid DXBC VS SM5.0 container with ISGN, OSGN, SHEX (dcl_temps 2; mov o0, v0; ret)
        let mut isgn = Vec::new();
        isgn.extend_from_slice(&1u32.to_le_bytes());
        isgn.extend_from_slice(&8u32.to_le_bytes());
        let name_off = 8u32 + 24u32;
        isgn.extend_from_slice(&name_off.to_le_bytes());
        isgn.extend_from_slice(&0u32.to_le_bytes());
        isgn.extend_from_slice(&0u32.to_le_bytes());
        isgn.extend_from_slice(&3u32.to_le_bytes()); // float
        isgn.extend_from_slice(&0u32.to_le_bytes()); // reg 0
        isgn.extend_from_slice(&[0x0f, 0x0f, 0, 0]);
        isgn.extend_from_slice(b"POSITION\0\0\0\0");

        let mut osgn = Vec::new();
        osgn.extend_from_slice(&1u32.to_le_bytes());
        osgn.extend_from_slice(&8u32.to_le_bytes());
        osgn.extend_from_slice(&name_off.to_le_bytes());
        osgn.extend_from_slice(&0u32.to_le_bytes());
        osgn.extend_from_slice(&1u32.to_le_bytes()); // SV_Position
        osgn.extend_from_slice(&3u32.to_le_bytes());
        osgn.extend_from_slice(&0u32.to_le_bytes());
        osgn.extend_from_slice(&[0x0f, 0x0f, 0, 0]);
        osgn.extend_from_slice(b"SV_Position\0");

        let mut shex_dwords: Vec<u32> = Vec::new();
        shex_dwords.push((1u32 << 16) | (5u32 << 4) | 0u32); // vs_5_0
        shex_dwords.push(0); // placeholder length
        // dcl_temps 2 (opcode 104, len 2)
        shex_dwords.push((2u32 << 24) | 104u32);
        shex_dwords.push(2);
        // mov o0.xyzw, v0.xyzw (opcode 54, len 5)
        shex_dwords.push((5u32 << 24) | 54u32);
        // dst: OUTPUT(2), 4comp(2), mask=0xf, 1D imm index -> o0
        shex_dwords.push(2u32 | (0u32 << 2) | (0xfu32 << 4) | (2u32 << 12) | (1u32 << 20));
        shex_dwords.push(0);
        // src: INPUT(1), 4comp(2), swizzle mode(1), xyzw=0xe4, 1D imm index -> v0
        shex_dwords.push(2u32 | (1u32 << 2) | (0xe4u32 << 4) | (1u32 << 12) | (1u32 << 20));
        shex_dwords.push(0);
        // ret (opcode 62, len 1)
        shex_dwords.push((1u32 << 24) | 62u32);
        shex_dwords[1] = shex_dwords.len() as u32;

        let mut shex = Vec::new();
        for w in shex_dwords {
            shex.extend_from_slice(&w.to_le_bytes());
        }

        let chunks: [(&[u8; 4], &[u8]); 3] = [(b"ISGN", &isgn), (b"OSGN", &osgn), (b"SHEX", &shex)];
        let hdr_len = 32 + chunks.len() * 4;
        let mut off = hdr_len;
        let mut offs = Vec::new();
        for (_, c) in &chunks {
            offs.push(off as u32);
            off += 8 + c.len();
        }
        let mut dxbc = Vec::with_capacity(off);
        dxbc.extend_from_slice(b"DXBC");
        dxbc.extend_from_slice(&[0u8; 16]); // digest
        dxbc.extend_from_slice(&1u32.to_le_bytes());
        dxbc.extend_from_slice(&(off as u32).to_le_bytes());
        dxbc.extend_from_slice(&(chunks.len() as u32).to_le_bytes());
        for o in offs {
            dxbc.extend_from_slice(&o.to_le_bytes());
        }
        for (tag, c) in &chunks {
            dxbc.extend_from_slice(*tag);
            dxbc.extend_from_slice(&(c.len() as u32).to_le_bytes());
            dxbc.extend_from_slice(c);
        }
        dxbc
    }

    #[test]
    fn test_allocator_slabs_and_large_blocks() {
        let p1 = f4_rust_alloc(128);
        assert!(!p1.is_null());
        assert_eq!((p1 as usize) % 16, 0);
        unsafe { ptr::write_bytes(p1, 0xAB, 128) };
        let p2 = f4_rust_realloc(p1, 200);
        assert!(!p2.is_null());
        unsafe { assert_eq!(*p2, 0xAB) };
        f4_rust_free(p2);

        let p3 = f4_rust_alloc(128);
        assert!(!p3.is_null());
        f4_rust_free(p3);

        let big = f4_rust_aligned_alloc(16384, 64);
        assert!(!big.is_null());
        assert_eq!((big as usize) % 64, 0);
        f4_rust_free(big);

        let mut st = F4AllocStats::default();
        f4_rust_alloc_stats(&mut st);
        assert!(st.total_allocs >= 3);
        assert!(st.slab_hits >= 1);
    }

    #[test]
    fn test_shared_cache_single_flight_and_eviction() {
        let cache = Arc::new(cache::SharedCache::<u32, Vec<u8>>::new(256));
        let mut handles = Vec::new();
        for _ in 0..8 {
            let c = Arc::clone(&cache);
            handles.push(thread::spawn(move || {
                c.get_or_load(42, |_| vec![7u8; 64], |v| v.len() as u64)
            }));
        }
        for h in handles {
            assert_eq!(h.join().unwrap().len(), 64);
        }
        assert_eq!(cache.misses(), 1);
        for k in 0..10u32 {
            cache.get_or_load(k, |_| vec![1u8; 64], |v| v.len() as u64);
        }
        assert!(cache.total_weight() <= 256);
    }

    #[test]
    fn test_ba2_v1_v8_and_vfs_overlay() {
        let tmp = std::env::temp_dir().join("macfo4_test_ba2_vfs");
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(tmp.join("Data/Scripts")).unwrap();

        let ba2_v8 = make_synthetic_ba2(8, b"Vault 111 NextGen", "Scripts\\Test.txt");
        let v8_path = tmp.join("Data/DLCNextGen.ba2");
        let v1_path = tmp.join("Data/DLCNextGen_v1.ba2");
        fs::write(&v8_path, &ba2_v8).unwrap();

        let orig = ba2::transcode_ba2_v7_to_v1(&v8_path, &v1_path).unwrap();
        assert_eq!(orig, 8);
        let arc_v1 = Ba2Archive::open(&v1_path).unwrap();
        assert_eq!(arc_v1.version, 1);
        assert_eq!(arc_v1.extract("scripts/test.txt").unwrap(), b"Vault 111 NextGen");

        let mut vfs = Vfs::new(&tmp);
        vfs.mount_ba2(&v8_path).unwrap();
        assert_eq!(
            vfs.read_file("DATA\\SCRIPTS\\TEST.TXT").unwrap().as_slice(),
            b"Vault 111 NextGen"
        );
        // Second read hits SharedCache
        assert_eq!(
            vfs.read_file("scripts/test.txt").unwrap().as_slice(),
            b"Vault 111 NextGen"
        );
        assert!(vfs.cache_hits() >= 1);

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn test_all_six_dlcs_and_load_order() {
        let tmp = std::env::temp_dir().join("macfo4_test_dlcs");
        let _ = fs::remove_dir_all(&tmp);
        let data_dir = tmp.join("Data");
        fs::create_dir_all(&data_dir).unwrap();

        fs::write(
            data_dir.join("Fallout4.esm"),
            make_synthetic_tes4(0.95, 250000, 1, &[]),
        )
        .unwrap();
        for dlc in &plugins::OFFICIAL_DLCS[1..7] {
            fs::write(
                data_dir.join(dlc.filename),
                make_synthetic_tes4(0.95, 5000, 1, &["Fallout4.esm"]),
            )
            .unwrap();
        }
        fs::write(
            data_dir.join("MyMod.esp"),
            make_synthetic_tes4(1.0, 42, 0, &["Fallout4.esm", "DLCNukaWorld.esm"]),
        )
        .unwrap();

        let scanned = plugins::scan_data_plugins(&data_dir);
        let dlc_present_count = scanned
            .iter()
            .filter(|p| p.steam_appid != 0 && p.steam_appid != 377160 && p.present)
            .count();
        assert_eq!(dlc_present_count, 6);

        let ptxt = tmp.join("Plugins.txt");
        let dlctxt = tmp.join("DLCList.txt");
        let written = plugins::write_load_order_files(&data_dir, &ptxt, &dlctxt).unwrap();
        assert_eq!(written, 6);
        let dlcs_out = fs::read_to_string(&dlctxt).unwrap();
        assert!(dlcs_out.contains("DLCRobot.esm"));
        assert!(dlcs_out.contains("DLCCoast.esm"));
        assert!(dlcs_out.contains("DLCNukaWorld.esm"));

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn test_dxbc_to_msl_and_disk_cache() {
        let tmp = std::env::temp_dir().join("macfo4_test_dxbc");
        let _ = fs::remove_dir_all(&tmp);
        let dxbc = make_synthetic_dxbc_vs();
        let (msl, info) = dxbc::translate_dxbc_to_msl(&dxbc, Some(&tmp)).unwrap();
        assert_eq!(info.stage, 1);
        assert_eq!(info.major_ver, 5);
        assert!(msl.contains("vertex VSOut f4_vs_main"));
        assert!(msl.contains("out_o[0] = in_v[0].xyzw;"));
        // Verify cached hit matches identically
        let (msl2, _) = dxbc::translate_dxbc_to_msl(&dxbc, Some(&tmp)).unwrap();
        assert_eq!(msl, msl2);
        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn test_dds_audio_and_savegame() {
        assert_eq!(dds::dxgi_to_mtl_pixel_format(71), 130); // BC1
        assert_eq!(dds::dxgi_to_mtl_pixel_format(98), 152); // BC7

        let mono = [1.0f32; 16];
        let mut stereo = [0.0f32; 32];
        audio::mix_3d_stereo(
            &mono,
            [0.0, 0.0, 0.0],
            [0.0, 1.0, 0.0],
            [5.0, 0.0, 0.0],
            1.0,
            100.0,
            &mut stereo,
        );
        assert!(stereo[1] > stereo[0]); // Sound on right ear is louder in right channel

        let tmp = std::env::temp_dir().join("macfo4_test_save.fos");
        let mut fos = Vec::new();
        fos.extend_from_slice(b"FO4_SAVEGAME");
        fos.extend_from_slice(&64u32.to_le_bytes());
        fos.extend_from_slice(&15u32.to_le_bytes());
        fos.extend_from_slice(&7u32.to_le_bytes());
        fos.extend_from_slice(&4u16.to_le_bytes());
        fos.extend_from_slice(b"Nora");
        fos.extend_from_slice(&28u32.to_le_bytes());
        fos.extend_from_slice(&13u16.to_le_bytes());
        fos.extend_from_slice(b"Diamond City ");
        fos.extend_from_slice(&8u16.to_le_bytes());
        fos.extend_from_slice(b"12.34.56");
        fs::write(&tmp, &fos).unwrap();
        let hdr = savegame::parse_fos_header(&tmp).unwrap();
        assert_eq!(hdr.player_name, "Nora");
        assert_eq!(hdr.player_level, 28);
        assert_eq!(hdr.save_number, 7);
        let _ = fs::remove_file(&tmp);
    }

    #[test]
    fn test_base_game_only_and_partial_dlc_filtering() {
        let tmp = std::env::temp_dir().join("macfo4_test_base_only");
        let _ = fs::remove_dir_all(&tmp);
        let data_dir = tmp.join("Data");
        fs::create_dir_all(&data_dir).unwrap();

        // Install base game + 2 DLCs + 2 mods (one base-only mod, one requiring Far Harbor)
        fs::write(data_dir.join("Fallout4.esm"), make_synthetic_tes4(0.95, 250000, 1, &[])).unwrap();
        fs::write(data_dir.join("DLCRobot.esm"), make_synthetic_tes4(0.95, 4000, 1, &["Fallout4.esm"])).unwrap();
        fs::write(data_dir.join("DLCCoast.esm"), make_synthetic_tes4(0.95, 8000, 1, &["Fallout4.esm"])).unwrap();
        fs::write(data_dir.join("BaseMod.esp"), make_synthetic_tes4(1.0, 10, 0, &["Fallout4.esm"])).unwrap();
        fs::write(
            data_dir.join("FarHarborPatch.esp"),
            make_synthetic_tes4(1.0, 12, 0, &["Fallout4.esm", "DLCCoast.esm"]),
        )
        .unwrap();

        let ptxt = tmp.join("Plugins.txt");
        let dlctxt = tmp.join("DLCList.txt");

        // 1) Base Game Only (empty filter set): 0 DLCs enabled, clean empty DLCList.txt
        let empty = std::collections::HashSet::new();
        let (cnt0, skipped0) =
            plugins::write_filtered_load_order_files(&data_dir, &ptxt, &dlctxt, Some(&empty)).unwrap();
        assert_eq!(cnt0, 0);
        assert!(skipped0.is_empty());
        assert_eq!(fs::read_to_string(&dlctxt).unwrap(), "");

        // 2) Partial DLC + missing-master guard: enable DLCRobot + BaseMod + FarHarborPatch (without DLCCoast!)
        let partial: std::collections::HashSet<String> = [
            "dlcrobot.esm".into(),
            "basemod.esp".into(),
            "farharborpatch.esp".into(),
        ]
        .into_iter()
        .collect();
        let (cnt1, skipped1) =
            plugins::write_filtered_load_order_files(&data_dir, &ptxt, &dlctxt, Some(&partial)).unwrap();
        assert_eq!(cnt1, 2); // DLCRobot + BaseMod enabled; FarHarborPatch auto-skipped!
        assert_eq!(skipped1.len(), 1);
        assert_eq!(skipped1[0].0, "FarHarborPatch.esp");
        assert_eq!(skipped1[0].1, "DLCCoast.esm");
        let p_out = fs::read_to_string(&ptxt).unwrap();
        assert!(p_out.contains("*DLCRobot.esm"));
        assert!(p_out.contains("*BaseMod.esp"));
        assert!(!p_out.contains("FarHarborPatch.esp"));

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn test_dxbc_mrt_pbr_and_compute() {
        // Build a 2-output Deferred PBR MRT Pixel Shader (SV_Target0 Albedo + SV_Target1 Normal)
        let mut isgn = Vec::new();
        isgn.extend_from_slice(&1u32.to_le_bytes());
        isgn.extend_from_slice(&8u32.to_le_bytes());
        isgn.extend_from_slice(&32u32.to_le_bytes());
        isgn.extend_from_slice(&0u32.to_le_bytes());
        isgn.extend_from_slice(&0u32.to_le_bytes());
        isgn.extend_from_slice(&3u32.to_le_bytes());
        isgn.extend_from_slice(&0u32.to_le_bytes());
        isgn.extend_from_slice(&[0x0f, 0x0f, 0, 0]);
        isgn.extend_from_slice(b"COLOR\0\0\0\0\0\0\0");

        let mut osgn = Vec::new();
        osgn.extend_from_slice(&2u32.to_le_bytes());
        osgn.extend_from_slice(&8u32.to_le_bytes());
        let str_off = 8u32 + 48u32;
        for idx in 0..2u32 {
            osgn.extend_from_slice(&str_off.to_le_bytes());
            osgn.extend_from_slice(&idx.to_le_bytes());
            osgn.extend_from_slice(&0u32.to_le_bytes());
            osgn.extend_from_slice(&3u32.to_le_bytes());
            osgn.extend_from_slice(&idx.to_le_bytes());
            osgn.extend_from_slice(&[0x0f, 0x0f, 0, 0]);
        }
        osgn.extend_from_slice(b"SV_Target\0\0\0");

        let shex_w: [u32; 5] = [
            (0u32 << 16) | (5u32 << 4),
            5,
            (2u32 << 24) | 104u32,
            2,
            (1u32 << 24) | 62u32,
        ];
        let mut shex = Vec::new();
        for w in shex_w {
            shex.extend_from_slice(&w.to_le_bytes());
        }

        let chunks: [(&[u8; 4], &[u8]); 3] = [(b"ISGN", &isgn), (b"OSGN", &osgn), (b"SHEX", &shex)];
        let mut off = 32 + 12;
        let mut dxbc = Vec::new();
        dxbc.extend_from_slice(b"DXBC");
        dxbc.extend_from_slice(&[0u8; 16]);
        dxbc.extend_from_slice(&1u32.to_le_bytes());
        dxbc.extend_from_slice(&0u32.to_le_bytes());
        dxbc.extend_from_slice(&3u32.to_le_bytes());
        for (_, c) in &chunks {
            dxbc.extend_from_slice(&(off as u32).to_le_bytes());
            off += 8 + c.len();
        }
        for (tag, c) in &chunks {
            dxbc.extend_from_slice(*tag);
            dxbc.extend_from_slice(&(c.len() as u32).to_le_bytes());
            dxbc.extend_from_slice(c);
        }
        let (msl, info) = dxbc::translate_dxbc_to_msl(&dxbc, None).unwrap();
        assert_eq!(info.stage, 0);
        assert_eq!(info.output_count, 2);
        assert!(msl.contains("struct PSOut"));
        assert!(msl.contains("[[color(0)]]"));
        assert!(msl.contains("[[color(1)]]"));
    }
}
