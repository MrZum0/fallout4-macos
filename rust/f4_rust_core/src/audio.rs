//! Bethesda audio container inspector (`.fuz` lip-sync + XWM, `.wav` RIFF/PCM, `.xwm`)
//! and 3D spatial stereo mixer used by the native CoreAudio / XAudio2 backend.

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct F4AudioClipInfo {
    pub sample_rate: u32,
    pub channels: u32,
    pub bits_per_sample: u32,
    pub data_offset: u32,
    pub data_size: u32,
    pub lip_size: u32,
    pub is_xwm: u32,
}

fn u16_le(b: &[u8], o: usize) -> Option<u16> {
    b.get(o..o + 2).map(|s| u16::from_le_bytes([s[0], s[1]]))
}

fn u32_le(b: &[u8], o: usize) -> Option<u32> {
    b.get(o..o + 4)
        .map(|s| u32::from_le_bytes([s[0], s[1], s[2], s[3]]))
}

pub fn inspect_audio_buffer(data: &[u8]) -> Result<F4AudioClipInfo, String> {
    if data.len() < 12 {
        return Err("audio buffer too short".into());
    }

    // Bethesda FUZ container ("FUZE" + version u32 + lip_size u32 + [lip bytes] + [XWM/WAV])
    if &data[0..4] == b"FUZE" {
        let lip_size = u32_le(data, 8).ok_or("truncated FUZ header")? as usize;
        let audio_start = 12usize.saturating_add(lip_size);
        if audio_start + 12 > data.len() {
            return Err("truncated FUZ embedded audio".into());
        }
        let mut inner = inspect_riff(&data[audio_start..])?;
        inner.data_offset = inner.data_offset.saturating_add(audio_start as u32);
        inner.lip_size = lip_size as u32;
        return Ok(inner);
    }

    inspect_riff(data)
}

fn inspect_riff(data: &[u8]) -> Result<F4AudioClipInfo, String> {
    if data.len() < 12 || &data[0..4] != b"RIFF" {
        return Err("expected RIFF/WAVE/XWMA header".into());
    }
    let is_xwm = u32::from(&data[8..12] == b"XWMA");
    if &data[8..12] != b"WAVE" && is_xwm == 0 {
        return Err("unsupported RIFF audio subtype".into());
    }

    let mut info = F4AudioClipInfo {
        sample_rate: 44100,
        channels: 1,
        bits_per_sample: 16,
        is_xwm,
        ..Default::default()
    };

    let mut off = 12usize;
    while off + 8 <= data.len() {
        let tag = &data[off..off + 4];
        let clen = u32_le(data, off + 4).unwrap_or(0) as usize;
        let payload_off = off + 8;
        if payload_off + clen > data.len() {
            break;
        }
        if tag == b"fmt " && clen >= 16 {
            info.channels = u32::from(u16_le(data, payload_off + 2).unwrap_or(1));
            info.sample_rate = u32_le(data, payload_off + 4).unwrap_or(44100);
            info.bits_per_sample = u32::from(u16_le(data, payload_off + 14).unwrap_or(16));
        } else if tag == b"data" {
            info.data_offset = payload_off as u32;
            info.data_size = clen as u32;
            break;
        }
        off = payload_off + clen + (clen & 1);
    }

    Ok(info)
}

/// Mixes a mono f32 audio voice into an interleaved stereo accumulation buffer with
/// inverse-clamped distance attenuation and equal-power horizontal panning (Z-up Bethesda space).
#[allow(clippy::too_many_arguments)]
pub fn mix_3d_stereo(
    mono_in: &[f32],
    listener: [f32; 3],
    forward: [f32; 3],
    source: [f32; 3],
    gain: f32,
    max_distance: f32,
    stereo_accum: &mut [f32],
) {
    let dx = source[0] - listener[0];
    let dy = source[1] - listener[1];
    let dz = source[2] - listener[2];
    let dist = (dx * dx + dy * dy + dz * dz).sqrt();
    let max_d = max_distance.max(1.0);
    if dist >= max_d {
        return;
    }

    let atten = (1.0 - (dist / max_d)).clamp(0.0, 1.0);
    // Right vector in Bethesda Z-up coordinate system: forward x (0, 0, 1)
    let f_len = (forward[0] * forward[0] + forward[1] * forward[1]).sqrt().max(1e-5);
    let fx = forward[0] / f_len;
    let fy = forward[1] / f_len;
    let rx = fy;
    let ry = -fx;

    let pan = if dist > 1e-4 {
        ((dx * rx + dy * ry) / dist).clamp(-1.0, 1.0)
    } else {
        0.0
    };

    // Equal-power stereo law
    let angle = (pan + 1.0) * 0.25 * std::f32::consts::PI;
    let l_gain = gain * atten * angle.cos();
    let r_gain = gain * atten * angle.sin();

    let frames = mono_in.len().min(stereo_accum.len() / 2);
    for i in 0..frames {
        let s = mono_in[i];
        stereo_accum[i * 2] += s * l_gain;
        stereo_accum[i * 2 + 1] += s * r_gain;
    }
}
