//! Lock-free / cached case-insensitive Virtual Filesystem (VFS) + Mod & DLC Overlay.
//!
//! Resolves Windows backslash/case-insensitive Fallout 4 paths (`Data\Meshes\...`,
//! `STRINGS\DLCRobot_en.STRINGS`, etc.) against:
//! 1. High-priority mod overlay directories (MacFO4 Mod Manager loose overrides)
//! 2. The user's `GameData` / `Data/` loose files on macOS APFS (case-folded O(1) lookup)
//! 3. Mounted BA2 archives (base game + all 6 DLCs + Next-Gen v7/v8 archives)
//! Backed by `SharedCache` so repeated asset lookups hit memory with single-flight dedup.

use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use crate::ba2::Ba2Archive;
use crate::cache::SharedCache;
use crate::hash::normalize_rel_path;

struct MountedDir {
    priority: i32,
    _root: PathBuf,
    // lowercase relative path -> actual case-preserved path on APFS
    files: HashMap<String, PathBuf>,
}

pub struct Vfs {
    game_root: PathBuf,
    dirs: Vec<MountedDir>,
    archives: Vec<Arc<Ba2Archive>>,
    cache: SharedCache<String, Option<Arc<Vec<u8>>>>,
}

fn scan_dir_recursive(base: &Path, cur: &Path, out: &mut HashMap<String, PathBuf>) {
    let Ok(rd) = fs::read_dir(cur) else {
        return;
    };
    for entry in rd.flatten() {
        let path = entry.path();
        if path.is_dir() {
            scan_dir_recursive(base, &path, out);
        } else if let Ok(rel) = path.strip_prefix(base) {
            if let Some(s) = rel.to_str() {
                let norm = normalize_rel_path(s, false);
                out.insert(norm.clone(), path.clone());
                let stripped = normalize_rel_path(s, true);
                if stripped != norm {
                    out.entry(stripped).or_insert(path);
                }
            }
        }
    }
}

impl Vfs {
    pub fn new<P: AsRef<Path>>(game_root: P) -> Self {
        let root = game_root.as_ref().to_path_buf();
        let mut vfs = Self {
            game_root: root.clone(),
            dirs: Vec::new(),
            archives: Vec::new(),
            // 256 MiB bounded asset cache
            cache: SharedCache::new(256 * 1024 * 1024),
        };
        if root.is_dir() {
            let _ = vfs.mount_directory(&root, 0);
            let data_dir = root.join("Data");
            if data_dir.is_dir() {
                let _ = vfs.mount_directory(&data_dir, 10);
            }
        }
        vfs
    }

    pub fn mount_directory<P: AsRef<Path>>(&mut self, dir: P, priority: i32) -> Result<usize, String> {
        let root = dir.as_ref().to_path_buf();
        if !root.is_dir() {
            return Err(format!("directory does not exist: {}", root.display()));
        }
        let mut files = HashMap::new();
        scan_dir_recursive(&root, &root, &mut files);
        let count = files.len();
        self.dirs.push(MountedDir {
            priority,
            _root: root,
            files,
        });
        self.dirs.sort_by(|a, b| b.priority.cmp(&a.priority));
        Ok(count)
    }

    pub fn mount_ba2<P: AsRef<Path>>(&mut self, ba2_path: P) -> Result<u32, String> {
        let arc = Arc::new(Ba2Archive::open(ba2_path)?);
        let count = arc.file_count;
        self.archives.push(arc);
        Ok(count)
    }

    /// Resolves a Windows-style path (relative or absolute drive-prefixed `C:\...`) to
    /// an actual case-preserved host filesystem path if present on disk.
    pub fn resolve_disk_path(&self, win_path: &str) -> Option<PathBuf> {
        let cleaned = strip_windows_drive(win_path);
        let norm_full = normalize_rel_path(&cleaned, false);
        let norm_no_data = normalize_rel_path(&cleaned, true);

        for layer in &self.dirs {
            if let Some(p) = layer.files.get(&norm_full) {
                return Some(p.clone());
            }
            if let Some(p) = layer.files.get(&norm_no_data) {
                return Some(p.clone());
            }
        }

        // Case-insensitive walk fallback inside game_root for newly created files (saves/INIs)
        if let Some(found) = walk_case_insensitive(&self.game_root, &norm_full) {
            return Some(found);
        }
        None
    }

    /// Reads an asset from loose mod/Data files first, then mounted BA2 archives (last-mounted
    /// wins, matching Bethesda's DLC/mod archive override order), cached in `SharedCache`.
    pub fn read_file(&self, win_path: &str) -> Option<Arc<Vec<u8>>> {
        let key = normalize_rel_path(&strip_windows_drive(win_path), true);
        self.cache.get_or_load(
            key,
            |k| {
                if let Some(disk_path) = self.resolve_disk_path(k) {
                    if let Ok(bytes) = fs::read(disk_path) {
                        return Some(Arc::new(bytes));
                    }
                }
                for arc in self.archives.iter().rev() {
                    if arc.contains(k) {
                        if let Ok(bytes) = arc.extract(k) {
                            return Some(Arc::new(bytes));
                        }
                    }
                }
                None
            },
            |v| v.as_ref().map(|b| b.len() as u64).unwrap_or(64),
        )
    }

    pub fn cache_hits(&self) -> u64 {
        self.cache.hits()
    }

    pub fn cache_misses(&self) -> u64 {
        self.cache.misses()
    }
}

fn strip_windows_drive(p: &str) -> String {
    let bytes = p.as_bytes();
    if bytes.len() >= 2 && bytes[0].is_ascii_alphabetic() && bytes[1] == b':' {
        p[2..].to_string()
    } else {
        p.to_string()
    }
}

fn walk_case_insensitive(root: &Path, rel: &str) -> Option<PathBuf> {
    let mut cur = root.to_path_buf();
    for seg in rel.split('/').filter(|s| !s.is_empty()) {
        let direct = cur.join(seg);
        if direct.exists() {
            cur = direct;
            continue;
        }
        let target = seg.to_ascii_lowercase();
        let mut matched = None;
        if let Ok(rd) = fs::read_dir(&cur) {
            for ent in rd.flatten() {
                if let Some(name) = ent.file_name().to_str() {
                    if name.to_ascii_lowercase() == target {
                        matched = Some(ent.path());
                        break;
                    }
                }
            }
        }
        cur = matched?;
    }
    if cur.is_file() {
        Some(cur)
    } else {
        None
    }
}
