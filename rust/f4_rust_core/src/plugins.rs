//! Bethesda TES4 binary plugin header parser & All-6-DLC dependency resolver.
//!
//! Parses Fallout 4 `.esm`, `.esp`, and `.esl` headers (TES4 record, HEDR version/record
//! count, MAST master dependencies) and manages the canonical load order for the base
//! game plus all 6 official Fallout 4 DLCs, optional High-Res Texture Pack, and Next-Gen
//! Creation Club plugins.

use std::collections::{HashMap, HashSet};
use std::fs::{self, File};
use std::io::Read;
use std::path::Path;

#[derive(Debug, Clone, Copy)]
pub struct OfficialDlcSpec {
    pub filename: &'static str,
    pub display_name: &'static str,
    pub steam_appid: u32,
    pub steam_depot: u32,
    pub is_esl: bool,
}

/// Canonical Fallout 4 base + all 6 official DLCs + High Resolution Texture Pack.
pub const OFFICIAL_DLCS: &[OfficialDlcSpec] = &[
    OfficialDlcSpec {
        filename: "Fallout4.esm",
        display_name: "Fallout 4 (Base Game)",
        steam_appid: 377160,
        steam_depot: 377161,
        is_esl: false,
    },
    OfficialDlcSpec {
        filename: "DLCRobot.esm",
        display_name: "Automatron",
        steam_appid: 435870,
        steam_depot: 435870,
        is_esl: false,
    },
    OfficialDlcSpec {
        filename: "DLCworkshop01.esm",
        display_name: "Wasteland Workshop",
        steam_appid: 435880,
        steam_depot: 435880,
        is_esl: false,
    },
    OfficialDlcSpec {
        filename: "DLCCoast.esm",
        display_name: "Far Harbor",
        steam_appid: 435881,
        steam_depot: 435881,
        is_esl: false,
    },
    OfficialDlcSpec {
        filename: "DLCworkshop02.esm",
        display_name: "Contraptions Workshop",
        steam_appid: 480630,
        steam_depot: 480630,
        is_esl: false,
    },
    OfficialDlcSpec {
        filename: "DLCworkshop03.esm",
        display_name: "Vault-Tec Workshop",
        steam_appid: 480631,
        steam_depot: 480631,
        is_esl: false,
    },
    OfficialDlcSpec {
        filename: "DLCNukaWorld.esm",
        display_name: "Nuka-World",
        steam_appid: 490650,
        steam_depot: 490650,
        is_esl: false,
    },
    OfficialDlcSpec {
        filename: "DLCUltraHighResolution.esm",
        display_name: "High Resolution Texture Pack",
        steam_appid: 540810,
        steam_depot: 540810,
        is_esl: false,
    },
];

pub const NEXTGEN_CC_PLUGINS: &[&str] = &[
    "ccBGSFO4044-HellfirePowerArmor.esl",
    "ccBGSFO4046-TesCan.esl",
    "ccBGSFO4096-AS_Enclave.esl",
    "ccBGSFO4110-WS_Enclave.esl",
    "ccBGSFO4115-X02.esl",
    "ccBGSFO4116-HeavyIncinerator.esl",
    "ccFSVFO4007-Halloween.esl",
    "ccOTMFO4001-Remnants.esl",
    "ccSBJFO4003-Grenade.esl",
];

#[derive(Debug, Clone)]
pub struct PluginHeaderInfo {
    pub version: f32,
    pub record_count: u32,
    pub flags: u32,
    pub is_esm: bool,
    pub is_esl: bool,
    pub masters: Vec<String>,
}

/// Parses a Bethesda Fallout 4 TES4 record header (24-byte header + subrecords).
pub fn parse_tes4_header<P: AsRef<Path>>(path: P) -> Result<PluginHeaderInfo, String> {
    let mut f = File::open(path.as_ref()).map_err(|e| format!("open plugin: {e}"))?;
    let mut rec_hdr = [0u8; 24];
    f.read_exact(&mut rec_hdr)
        .map_err(|e| format!("read TES4 header: {e}"))?;
    if &rec_hdr[0..4] != b"TES4" {
        return Err("not a valid TES4 plugin file".into());
    }
    let data_size = u32::from_le_bytes([rec_hdr[4], rec_hdr[5], rec_hdr[6], rec_hdr[7]]) as usize;
    let flags = u32::from_le_bytes([rec_hdr[8], rec_hdr[9], rec_hdr[10], rec_hdr[11]]);
    let is_esm = (flags & 0x0000_0001) != 0;
    let is_esl = (flags & 0x0000_0200) != 0;

    let read_len = data_size.min(256 * 1024);
    let mut body = vec![0u8; read_len];
    f.read_exact(&mut body)
        .map_err(|e| format!("read TES4 subrecords: {e}"))?;

    let mut version = 0.95f32;
    let mut record_count = 0u32;
    let mut masters = Vec::new();
    let mut off = 0usize;

    while off + 6 <= body.len() {
        let tag = &body[off..off + 4];
        let sub_len = u16::from_le_bytes([body[off + 4], body[off + 5]]) as usize;
        off += 6;
        if off + sub_len > body.len() {
            break;
        }
        let payload = &body[off..off + sub_len];
        if tag == b"HEDR" && sub_len >= 12 {
            version = f32::from_le_bytes([payload[0], payload[1], payload[2], payload[3]]);
            record_count = u32::from_le_bytes([payload[4], payload[5], payload[6], payload[7]]);
        } else if tag == b"MAST" {
            let trimmed = payload
                .split(|&b| b == 0)
                .next()
                .unwrap_or(payload);
            if !trimmed.is_empty() {
                masters.push(String::from_utf8_lossy(trimmed).into_owned());
            }
        }
        off += sub_len;
    }

    Ok(PluginHeaderInfo {
        version,
        record_count,
        flags,
        is_esm,
        is_esl,
        masters,
    })
}

fn find_case_insensitive_file(dir: &Path, target: &str) -> Option<std::path::PathBuf> {
    let direct = dir.join(target);
    if direct.is_file() {
        return Some(direct);
    }
    let want = target.to_ascii_lowercase();
    let rd = fs::read_dir(dir).ok()?;
    for ent in rd.flatten() {
        if let Some(name) = ent.file_name().to_str() {
            if name.to_ascii_lowercase() == want && ent.path().is_file() {
                return Some(ent.path());
            }
        }
    }
    None
}

#[derive(Debug, Clone)]
pub struct ScannedPlugin {
    pub filename: String,
    pub display_name: String,
    pub steam_appid: u32,
    pub present: bool,
    pub enabled: bool,
    pub is_esl: bool,
    pub record_count: u32,
    pub masters: Vec<String>,
}

/// Scans `Data/` for the base game, all 6 official DLCs, High-Res, Creation Club ESLs,
/// and any third-party user `.esm`/`.esl`/`.esp` mods.
pub fn scan_data_plugins<P: AsRef<Path>>(data_dir: P) -> Vec<ScannedPlugin> {
    let dir = data_dir.as_ref();
    let mut results = Vec::new();
    let mut seen = HashSet::new();

    for spec in OFFICIAL_DLCS {
        let lower = spec.filename.to_ascii_lowercase();
        seen.insert(lower);
        let found = find_case_insensitive_file(dir, spec.filename);
        let (present, record_count, is_esl, masters) = if let Some(p) = found {
            match parse_tes4_header(&p) {
                Ok(hdr) => (true, hdr.record_count, hdr.is_esl || spec.is_esl, hdr.masters),
                Err(_) => (true, 0, spec.is_esl, Vec::new()),
            }
        } else {
            (false, 0, spec.is_esl, Vec::new())
        };
        results.push(ScannedPlugin {
            filename: spec.filename.to_string(),
            display_name: spec.display_name.to_string(),
            steam_appid: spec.steam_appid,
            present,
            enabled: present,
            is_esl,
            record_count,
            masters,
        });
    }

    if let Ok(rd) = fs::read_dir(dir) {
        let mut extras: Vec<ScannedPlugin> = Vec::new();
        for ent in rd.flatten() {
            let path = ent.path();
            if !path.is_file() {
                continue;
            }
            let Some(fname) = ent.file_name().to_str().map(|s| s.to_string()) else {
                continue;
            };
            let lower = fname.to_ascii_lowercase();
            if !(lower.ends_with(".esm") || lower.ends_with(".esl") || lower.ends_with(".esp")) {
                continue;
            }
            if seen.contains(&lower) {
                continue;
            }
            seen.insert(lower.clone());
            let is_cc = NEXTGEN_CC_PLUGINS
                .iter()
                .any(|c| c.eq_ignore_ascii_case(&fname));
            let (record_count, is_esl, masters) = match parse_tes4_header(&path) {
                Ok(hdr) => (
                    hdr.record_count,
                    hdr.is_esl || lower.ends_with(".esl"),
                    hdr.masters,
                ),
                Err(_) => (0, lower.ends_with(".esl"), Vec::new()),
            };
            extras.push(ScannedPlugin {
                display_name: if is_cc {
                    format!("Creation Club: {fname}")
                } else {
                    fname.clone()
                },
                filename: fname,
                steam_appid: 0,
                present: true,
                enabled: is_cc,
                is_esl,
                record_count,
                masters,
            });
        }
        // Sort masters (.esm) before light (.esl) before plugins (.esp), then alphabetically
        extras.sort_by(|a, b| {
            let rank = |s: &ScannedPlugin| {
                let l = s.filename.to_ascii_lowercase();
                if l.ends_with(".esm") {
                    0
                } else if s.is_esl || l.ends_with(".esl") {
                    1
                } else {
                    2
                }
            };
            rank(a)
                .cmp(&rank(b))
                .then_with(|| a.filename.to_ascii_lowercase().cmp(&b.filename.to_ascii_lowercase()))
        });
        results.extend(extras);
    }

    results
}

/// Topologically sorts enabled plugins so every master listed in `MAST` precedes its dependents,
/// skipping any plugin whose required `MAST` dependency is missing or disabled (so Base-Game-Only
/// or partial-DLC installs never crash Creation Engine on missing DLC masters).
pub fn sort_load_order_checked(plugins: &[ScannedPlugin]) -> (Vec<String>, Vec<(String, String)>) {
    let mut enabled_map: HashMap<String, &ScannedPlugin> = plugins
        .iter()
        .filter(|p| p.present && p.enabled)
        .map(|p| (p.filename.to_ascii_lowercase(), p))
        .collect();

    let mut skipped: Vec<(String, String)> = Vec::new();
    loop {
        let mut removed = Vec::new();
        for (lower, p) in &enabled_map {
            if lower == "fallout4.esm" {
                continue;
            }
            for m in &p.masters {
                let ml = m.to_ascii_lowercase();
                if !enabled_map.contains_key(&ml) {
                    removed.push((lower.clone(), p.filename.clone(), m.clone()));
                    break;
                }
            }
        }
        if removed.is_empty() {
            break;
        }
        for (lower, fname, missing_master) in removed {
            enabled_map.remove(&lower);
            skipped.push((fname, missing_master));
        }
    }

    let present: Vec<&ScannedPlugin> = plugins
        .iter()
        .filter(|p| enabled_map.contains_key(&p.filename.to_ascii_lowercase()))
        .collect();
    let by_lower: HashMap<String, usize> = present
        .iter()
        .enumerate()
        .map(|(i, p)| (p.filename.to_ascii_lowercase(), i))
        .collect();

    let mut visited = vec![false; present.len()];
    let mut temp = vec![false; present.len()];
    let mut out = Vec::with_capacity(present.len());

    fn visit(
        idx: usize,
        present: &[&ScannedPlugin],
        by_lower: &HashMap<String, usize>,
        visited: &mut [bool],
        temp: &mut [bool],
        out: &mut Vec<String>,
    ) {
        if visited[idx] || temp[idx] {
            return;
        }
        temp[idx] = true;
        for m in &present[idx].masters {
            if let Some(&mi) = by_lower.get(&m.to_ascii_lowercase()) {
                visit(mi, present, by_lower, visited, temp, out);
            }
        }
        temp[idx] = false;
        visited[idx] = true;
        out.push(present[idx].filename.clone());
    }

    for i in 0..present.len() {
        visit(i, &present, &by_lower, &mut visited, &mut temp, &mut out);
    }
    (out, skipped)
}

/// Topologically sorts enabled plugins so every master listed in `MAST` precedes its dependents.
pub fn sort_load_order(plugins: &[ScannedPlugin]) -> Vec<String> {
    sort_load_order_checked(plugins).0
}

/// Writes Fallout 4 `Plugins.txt` (`*Plugin.esp` format) and `DLCList.txt`, optionally restricted
/// to a user-selected subset of plugins/DLCs (`Some(empty_set)` = Base Game Only, zero DLCs).
pub fn write_filtered_load_order_files<P: AsRef<Path>, Q: AsRef<Path>, R: AsRef<Path>>(
    data_dir: P,
    plugins_txt: Q,
    dlclist_txt: R,
    enabled_filter: Option<&HashSet<String>>,
) -> Result<(usize, Vec<(String, String)>), String> {
    let mut scanned = scan_data_plugins(data_dir);
    if let Some(allowed) = enabled_filter {
        for p in &mut scanned {
            let lower = p.filename.to_ascii_lowercase();
            if lower == "fallout4.esm" {
                p.enabled = p.present;
            } else {
                p.enabled = p.present && allowed.contains(&lower);
            }
        }
    }
    let (ordered, skipped) = sort_load_order_checked(&scanned);

    let mut plugins_buf = String::from("# Generated by MacFO4 Rust Plugin Resolver\n");
    let mut dlc_buf = String::new();
    let mut count = 0usize;

    for name in &ordered {
        if name.eq_ignore_ascii_case("Fallout4.esm") {
            continue;
        }
        plugins_buf.push('*');
        plugins_buf.push_str(name);
        plugins_buf.push('\n');
        count += 1;
        if OFFICIAL_DLCS
            .iter()
            .skip(1)
            .any(|d| d.filename.eq_ignore_ascii_case(name))
        {
            dlc_buf.push_str(name);
            dlc_buf.push('\n');
        }
    }

    if let Some(parent) = plugins_txt.as_ref().parent() {
        let _ = fs::create_dir_all(parent);
    }
    fs::write(plugins_txt.as_ref(), plugins_buf)
        .map_err(|e| format!("write Plugins.txt: {e}"))?;

    if let Some(parent) = dlclist_txt.as_ref().parent() {
        let _ = fs::create_dir_all(parent);
    }
    fs::write(dlclist_txt.as_ref(), dlc_buf).map_err(|e| format!("write DLCList.txt: {e}"))?;
    Ok((count, skipped))
}

/// Writes Fallout 4 `Plugins.txt` (`*Plugin.esp` format) and `DLCList.txt`.
pub fn write_load_order_files<P: AsRef<Path>, Q: AsRef<Path>, R: AsRef<Path>>(
    data_dir: P,
    plugins_txt: Q,
    dlclist_txt: R,
) -> Result<usize, String> {
    Ok(write_filtered_load_order_files(data_dir, plugins_txt, dlclist_txt, None)?.0)
}
