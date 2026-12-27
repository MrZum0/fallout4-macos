//! Zero-copy Bethesda BA2 (`BTDX`) archive engine supporting BOTH:
//! - Version 1 (Fallout 4 PC 1.10.163 — `f4_decomp` target & GOG GOTY)
//! - Version 7 and Version 8 (Fallout 4 Next-Gen / Anniversary Update 1.10.980+)
//!
//! Handles both `GNRL` (General assets: meshes, scripts, audio, materials, interface)
//! and `DX10` (Chunked DDS/BC1-BC7 texture streams) archives, with zlib (`libz`) and
//! pure-Rust LZ4 block decompression plus lossless v7/v8 -> v1 header transcoding so
//! Next-Gen Steam installs and DLC/Creation Club archives run natively on 1.10.163.

use std::collections::HashMap;
use std::fs::File;
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};

use crate::hash::normalize_rel_path;

unsafe extern "C" {
    fn uncompress(
        dest: *mut u8,
        dest_len: *mut libc_ulong,
        source: *const u8,
        source_len: libc_ulong,
    ) -> i32;
}

#[allow(non_camel_case_types)]
type libc_ulong = usize;

const BA2_MAGIC: &[u8; 4] = b"BTDX";
const TYPE_GNRL: &[u8; 4] = b"GNRL";
const TYPE_DX10: &[u8; 4] = b"DX10";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Ba2Kind {
    Gnrl,
    Dx10,
}

#[derive(Debug, Clone)]
pub struct Ba2GnrlEntry {
    pub name_hash: u32,
    pub ext: [u8; 4],
    pub dir_hash: u32,
    pub flags: u32,
    pub offset: u64,
    pub packed_size: u32,
    pub unpacked_size: u32,
    pub align: u32,
}

#[derive(Debug, Clone)]
pub struct Ba2Dx10Chunk {
    pub offset: u64,
    pub packed_size: u32,
    pub unpacked_size: u32,
    pub start_mip: u16,
    pub end_mip: u16,
    pub align: u32,
}

#[derive(Debug, Clone)]
pub struct Ba2Dx10Entry {
    pub name_hash: u32,
    pub ext: [u8; 4],
    pub dir_hash: u32,
    pub chunk_hdr_len: u16,
    pub height: u16,
    pub width: u16,
    pub num_mips: u8,
    pub dxgi_format: u8,
    pub is_cubemap: u16,
    pub chunks: Vec<Ba2Dx10Chunk>,
}

#[derive(Debug, Clone)]
pub enum Ba2Entry {
    Gnrl(Ba2GnrlEntry),
    Dx10(Ba2Dx10Entry),
}

pub struct Ba2Archive {
    pub path: PathBuf,
    pub version: u32,
    pub kind: Ba2Kind,
    pub file_count: u32,
    pub name_table_offset: u64,
    pub entries: Vec<(String, Ba2Entry)>,
    index: HashMap<String, usize>,
}

fn read_u16_le(buf: &[u8], off: usize) -> Result<u16, String> {
    buf.get(off..off + 2)
        .ok_or_else(|| "unexpected EOF reading u16".to_string())
        .map(|s| u16::from_le_bytes([s[0], s[1]]))
}

fn read_u32_le(buf: &[u8], off: usize) -> Result<u32, String> {
    buf.get(off..off + 4)
        .ok_or_else(|| "unexpected EOF reading u32".to_string())
        .map(|s| u32::from_le_bytes([s[0], s[1], s[2], s[3]]))
}

fn read_u64_le(buf: &[u8], off: usize) -> Result<u64, String> {
    buf.get(off..off + 8)
        .ok_or_else(|| "unexpected EOF reading u64".to_string())
        .map(|s| u64::from_le_bytes([s[0], s[1], s[2], s[3], s[4], s[5], s[6], s[7]]))
}

pub fn zlib_decompress(input: &[u8], expected_len: usize) -> Result<Vec<u8>, String> {
    let mut out = vec![0u8; expected_len];
    let mut out_len: libc_ulong = expected_len;
    let rc = unsafe { uncompress(out.as_mut_ptr(), &mut out_len, input.as_ptr(), input.len()) };
    if rc != 0 {
        return Err(format!("zlib uncompress failed with code {rc}"));
    }
    out.truncate(out_len);
    Ok(out)
}

/// Pure-Rust LZ4 raw block decompressor (used by BA2 v7/v8 and Starfield/Next-Gen streams).
pub fn lz4_decompress_block(input: &[u8], expected_len: usize) -> Result<Vec<u8>, String> {
    let mut out = Vec::with_capacity(expected_len);
    let mut i = 0usize;
    while i < input.len() {
        let token = input[i];
        i += 1;

        let mut lit_len = (token >> 4) as usize;
        if lit_len == 15 {
            loop {
                let b = *input.get(i).ok_or("LZ4 truncated literal length")? as usize;
                i += 1;
                lit_len += b;
                if b != 255 {
                    break;
                }
            }
        }
        if i + lit_len > input.len() {
            return Err("LZ4 literal slice out of bounds".into());
        }
        out.extend_from_slice(&input[i..i + lit_len]);
        i += lit_len;

        if i >= input.len() {
            break;
        }
        if i + 2 > input.len() {
            return Err("LZ4 truncated match offset".into());
        }
        let offset = u16::from_le_bytes([input[i], input[i + 1]]) as usize;
        i += 2;
        if offset == 0 || offset > out.len() {
            return Err(format!("LZ4 invalid match offset {offset} (out={})", out.len()));
        }

        let mut match_len = ((token & 0x0f) as usize) + 4;
        if (token & 0x0f) == 15 {
            loop {
                let b = *input.get(i).ok_or("LZ4 truncated match length")? as usize;
                i += 1;
                match_len += b;
                if b != 255 {
                    break;
                }
            }
        }

        let start = out.len() - offset;
        for j in 0..match_len {
            let b = out[start + (j % offset)];
            out.push(b);
        }
    }
    Ok(out)
}

fn decompress_payload(packed: &[u8], unpacked_size: usize) -> Result<Vec<u8>, String> {
    // Try standard zlib first (0x78 magic: 78 01 / 78 5E / 78 9C / 78 DA)
    if packed.len() >= 2 && packed[0] == 0x78 {
        if let Ok(buf) = zlib_decompress(packed, unpacked_size) {
            return Ok(buf);
        }
    }
    if let Ok(buf) = zlib_decompress(packed, unpacked_size) {
        return Ok(buf);
    }
    lz4_decompress_block(packed, unpacked_size)
}

impl Ba2Archive {
    pub fn open<P: AsRef<Path>>(path: P) -> Result<Self, String> {
        let path_buf = path.as_ref().to_path_buf();
        let mut f = File::open(&path_buf).map_err(|e| format!("open BA2 failed: {e}"))?;
        let mut hdr = [0u8; 24];
        f.read_exact(&mut hdr)
            .map_err(|e| format!("read BA2 header failed: {e}"))?;

        if &hdr[0..4] != BA2_MAGIC {
            return Err("not a valid BTDX BA2 archive".into());
        }
        let version = read_u32_le(&hdr, 4)?;
        if !matches!(version, 1 | 7 | 8) {
            return Err(format!("unsupported BA2 version {version}"));
        }
        let kind = match &hdr[8..12] {
            t if t == TYPE_GNRL => Ba2Kind::Gnrl,
            t if t == TYPE_DX10 => Ba2Kind::Dx10,
            other => return Err(format!("unsupported BA2 type {:?}", other)),
        };
        let file_count = read_u32_le(&hdr, 12)?;
        let name_table_offset = read_u64_le(&hdr, 16)?;

        let mut raw_entries: Vec<Ba2Entry> = Vec::with_capacity(file_count as usize);
        match kind {
            Ba2Kind::Gnrl => {
                let mut rec = [0u8; 36];
                for _ in 0..file_count {
                    f.read_exact(&mut rec)
                        .map_err(|e| format!("read GNRL record failed: {e}"))?;
                    raw_entries.push(Ba2Entry::Gnrl(Ba2GnrlEntry {
                        name_hash: read_u32_le(&rec, 0)?,
                        ext: [rec[4], rec[5], rec[6], rec[7]],
                        dir_hash: read_u32_le(&rec, 8)?,
                        flags: read_u32_le(&rec, 12)?,
                        offset: read_u64_le(&rec, 16)?,
                        packed_size: read_u32_le(&rec, 24)?,
                        unpacked_size: read_u32_le(&rec, 28)?,
                        align: read_u32_le(&rec, 32)?,
                    }));
                }
            }
            Ba2Kind::Dx10 => {
                let mut thdr = [0u8; 24];
                let mut chdr = [0u8; 24];
                for _ in 0..file_count {
                    f.read_exact(&mut thdr)
                        .map_err(|e| format!("read DX10 texture header failed: {e}"))?;
                    let num_chunks = thdr[13] as usize;
                    let mut chunks = Vec::with_capacity(num_chunks);
                    for _ in 0..num_chunks {
                        f.read_exact(&mut chdr)
                            .map_err(|e| format!("read DX10 chunk failed: {e}"))?;
                        chunks.push(Ba2Dx10Chunk {
                            offset: read_u64_le(&chdr, 0)?,
                            packed_size: read_u32_le(&chdr, 8)?,
                            unpacked_size: read_u32_le(&chdr, 12)?,
                            start_mip: read_u16_le(&chdr, 16)?,
                            end_mip: read_u16_le(&chdr, 18)?,
                            align: read_u32_le(&chdr, 20)?,
                        });
                    }
                    raw_entries.push(Ba2Entry::Dx10(Ba2Dx10Entry {
                        name_hash: read_u32_le(&thdr, 0)?,
                        ext: [thdr[4], thdr[5], thdr[6], thdr[7]],
                        dir_hash: read_u32_le(&thdr, 8)?,
                        chunk_hdr_len: read_u16_le(&thdr, 14)?,
                        height: read_u16_le(&thdr, 16)?,
                        width: read_u16_le(&thdr, 18)?,
                        num_mips: thdr[20],
                        dxgi_format: thdr[21],
                        is_cubemap: read_u16_le(&thdr, 22)?,
                        chunks,
                    }));
                }
            }
        }

        let mut names = Vec::with_capacity(file_count as usize);
        if name_table_offset > 0 {
            f.seek(SeekFrom::Start(name_table_offset))
                .map_err(|e| format!("seek BA2 name table failed: {e}"))?;
            for idx in 0..file_count {
                let mut len_buf = [0u8; 2];
                if f.read_exact(&mut len_buf).is_err() {
                    names.push(format!("unnamed_{idx}"));
                    continue;
                }
                let slen = u16::from_le_bytes(len_buf) as usize;
                let mut sbuf = vec![0u8; slen];
                f.read_exact(&mut sbuf)
                    .map_err(|e| format!("read BA2 name string failed: {e}"))?;
                names.push(String::from_utf8_lossy(&sbuf).into_owned());
            }
        } else {
            for idx in 0..file_count {
                names.push(format!("entry_{idx}"));
            }
        }

        let mut index = HashMap::with_capacity(file_count as usize);
        let mut entries = Vec::with_capacity(file_count as usize);
        for (i, (name, entry)) in names.into_iter().zip(raw_entries).enumerate() {
            let norm = normalize_rel_path(&name, true);
            index.insert(norm.clone(), i);
            entries.push((norm, entry));
        }

        Ok(Self {
            path: path_buf,
            version,
            kind,
            file_count,
            name_table_offset,
            entries,
            index,
        })
    }

    pub fn contains(&self, rel_path: &str) -> bool {
        let key = normalize_rel_path(rel_path, true);
        self.index.contains_key(&key)
    }

    pub fn extract(&self, rel_path: &str) -> Result<Vec<u8>, String> {
        let key = normalize_rel_path(rel_path, true);
        let &idx = self
            .index
            .get(&key)
            .ok_or_else(|| format!("entry not found in BA2: {key}"))?;
        let mut f = File::open(&self.path).map_err(|e| format!("reopen BA2 failed: {e}"))?;

        match &self.entries[idx].1 {
            Ba2Entry::Gnrl(e) => {
                f.seek(SeekFrom::Start(e.offset))
                    .map_err(|err| format!("seek GNRL payload failed: {err}"))?;
                if e.packed_size == 0 {
                    let mut raw = vec![0u8; e.unpacked_size as usize];
                    f.read_exact(&mut raw)
                        .map_err(|err| format!("read uncompressed GNRL failed: {err}"))?;
                    Ok(raw)
                } else {
                    let mut packed = vec![0u8; e.packed_size as usize];
                    f.read_exact(&mut packed)
                        .map_err(|err| format!("read compressed GNRL failed: {err}"))?;
                    decompress_payload(&packed, e.unpacked_size as usize)
                }
            }
            Ba2Entry::Dx10(t) => {
                // Reconstruct a complete standard DDS + DX10 file in memory!
                let mut out = build_dds_dx10_header(t);
                for ch in &t.chunks {
                    f.seek(SeekFrom::Start(ch.offset))
                        .map_err(|err| format!("seek DX10 chunk failed: {err}"))?;
                    if ch.packed_size == 0 {
                        let start = out.len();
                        out.resize(start + ch.unpacked_size as usize, 0);
                        f.read_exact(&mut out[start..])
                            .map_err(|err| format!("read raw DX10 chunk failed: {err}"))?;
                    } else {
                        let mut packed = vec![0u8; ch.packed_size as usize];
                        f.read_exact(&mut packed)
                            .map_err(|err| format!("read compressed DX10 chunk failed: {err}"))?;
                        let dec = decompress_payload(&packed, ch.unpacked_size as usize)?;
                        out.extend_from_slice(&dec);
                    }
                }
                Ok(out)
            }
        }
    }
}

fn build_dds_dx10_header(t: &Ba2Dx10Entry) -> Vec<u8> {
    let mut hdr = Vec::with_capacity(148);
    hdr.extend_from_slice(b"DDS ");
    hdr.extend_from_slice(&124u32.to_le_bytes()); // dwSize
    // DDSD_CAPS | DDSD_HEIGHT | DDSD_WIDTH | DDSD_PIXELFORMAT | DDSD_MIPMAPCOUNT
    hdr.extend_from_slice(&0x0002_1007u32.to_le_bytes());
    hdr.extend_from_slice(&u32::from(t.height).to_le_bytes());
    hdr.extend_from_slice(&u32::from(t.width).to_le_bytes());
    hdr.extend_from_slice(&0u32.to_le_bytes()); // pitch
    hdr.extend_from_slice(&1u32.to_le_bytes()); // depth
    hdr.extend_from_slice(&u32::from(t.num_mips.max(1)).to_le_bytes());
    hdr.resize(hdr.len() + 44, 0); // dwReserved1[11]
    // DDS_PIXELFORMAT (32 bytes) with FourCC = "DX10"
    hdr.extend_from_slice(&32u32.to_le_bytes());
    hdr.extend_from_slice(&0x4u32.to_le_bytes()); // DDPF_FOURCC
    hdr.extend_from_slice(b"DX10");
    hdr.resize(hdr.len() + 20, 0);
    // Caps
    hdr.extend_from_slice(&0x0040_1008u32.to_le_bytes()); // TEXTURE | COMPLEX | MIPMAP
    let caps2 = if t.is_cubemap != 0 { 0xfe00u32 } else { 0u32 };
    hdr.extend_from_slice(&caps2.to_le_bytes());
    hdr.resize(hdr.len() + 12, 0);
    // DDS_HEADER_DXT10 (20 bytes)
    hdr.extend_from_slice(&u32::from(t.dxgi_format).to_le_bytes());
    hdr.extend_from_slice(&3u32.to_le_bytes()); // D3D10_RESOURCE_DIMENSION_TEXTURE2D
    let misc_flag = if t.is_cubemap != 0 { 0x4u32 } else { 0u32 };
    hdr.extend_from_slice(&misc_flag.to_le_bytes());
    hdr.extend_from_slice(&1u32.to_le_bytes()); // arraySize
    hdr.extend_from_slice(&0u32.to_le_bytes()); // miscFlags2
    hdr
}

/// Losslessly downgrades a Next-Gen BA2 v7/v8 header to BA2 v1 for 1.10.163 engine compatibility.
/// In Fallout 4 Next-Gen (1.10.980+), BA2 v7/v8 GNRL and DX10 files share the identical binary
/// directory layout as v1 (only the 4-byte version header field changed from 1 -> 7 or 8),
/// so patching the version stamp in a copy makes Next-Gen DLC/CC archives load natively!
pub fn transcode_ba2_v7_to_v1<P: AsRef<Path>, Q: AsRef<Path>>(
    src_path: P,
    dst_path: Q,
) -> Result<u32, String> {
    let mut src = File::open(src_path.as_ref()).map_err(|e| format!("open src BA2: {e}"))?;
    let mut hdr = [0u8; 24];
    src.read_exact(&mut hdr)
        .map_err(|e| format!("read src BA2 header: {e}"))?;
    if &hdr[0..4] != BA2_MAGIC {
        return Err("source is not a BTDX BA2 archive".into());
    }
    let orig_ver = read_u32_le(&hdr, 4)?;
    if !matches!(orig_ver, 1 | 7 | 8) {
        return Err(format!("unsupported BA2 version {orig_ver}"));
    }
    hdr[4..8].copy_from_slice(&1u32.to_le_bytes());
    let mut dst = File::create(dst_path.as_ref()).map_err(|e| format!("create dst BA2: {e}"))?;
    dst.write_all(&hdr)
        .map_err(|e| format!("write dst BA2 header: {e}"))?;
    std::io::copy(&mut src, &mut dst).map_err(|e| format!("copy BA2 payload: {e}"))?;
    Ok(orig_ver)
}
