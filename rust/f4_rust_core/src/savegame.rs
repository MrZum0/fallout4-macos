//! Fallout 4 `.fos` (`FO4_SAVEGAME`) binary save header parser for Steam Auto-Cloud
//! integrity verification and launcher save-game metadata display.

use std::fs::File;
use std::io::Read;
use std::path::Path;

#[derive(Debug, Clone)]
pub struct SaveHeader {
    pub save_number: u32,
    pub player_name: String,
    pub player_level: u32,
    pub location: String,
    pub playtime: String,
    pub plugin_count: u32,
}

fn read_u16(buf: &[u8], off: &mut usize) -> Option<u16> {
    let s = buf.get(*off..*off + 2)?;
    *off += 2;
    Some(u16::from_le_bytes([s[0], s[1]]))
}

fn read_u32(buf: &[u8], off: &mut usize) -> Option<u32> {
    let s = buf.get(*off..*off + 4)?;
    *off += 4;
    Some(u32::from_le_bytes([s[0], s[1], s[2], s[3]]))
}

fn read_wstring_u16len(buf: &[u8], off: &mut usize) -> Option<String> {
    let len = read_u16(buf, off)? as usize;
    let bytes = buf.get(*off..*off + len)?;
    *off += len;
    Some(String::from_utf8_lossy(bytes).into_owned())
}

pub fn parse_fos_header<P: AsRef<Path>>(path: P) -> Result<SaveHeader, String> {
    let mut f = File::open(path.as_ref()).map_err(|e| format!("open savegame: {e}"))?;
    let mut buf = vec![0u8; 4096];
    let n = f.read(&mut buf).map_err(|e| format!("read savegame: {e}"))?;
    buf.truncate(n);

    if buf.len() < 24 || &buf[0..12] != b"FO4_SAVEGAME" {
        return Err("not a valid FO4_SAVEGAME (.fos) file".into());
    }

    let mut off = 12usize;
    let _header_size = read_u32(&buf, &mut off).ok_or("missing header_size")?;
    let _version = read_u32(&buf, &mut off).ok_or("missing save version")?;
    let save_number = read_u32(&buf, &mut off).ok_or("missing save_number")?;
    let player_name = read_wstring_u16len(&buf, &mut off).ok_or("missing player_name")?;
    let player_level = read_u32(&buf, &mut off).ok_or("missing player_level")?;
    let location = read_wstring_u16len(&buf, &mut off).ok_or("missing location")?;
    let playtime = read_wstring_u16len(&buf, &mut off).ok_or("missing playtime")?;
    let _race = read_wstring_u16len(&buf, &mut off).unwrap_or_default();
    let _sex = read_u16(&buf, &mut off).unwrap_or(0);
    // Skip curExp(4) + reqExp(4) + FILETIME(8) + shotW(4) + shotH(4) if present
    let plugin_count = 0u32;

    Ok(SaveHeader {
        save_number,
        player_name,
        player_level,
        location,
        playtime,
        plugin_count,
    })
}
