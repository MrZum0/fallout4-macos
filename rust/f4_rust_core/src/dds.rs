//! DDS / DX10 texture header inspector and exact DXGI_FORMAT -> Apple Silicon
//! `MTLPixelFormat` lookup table (Apple Silicon macOS supports BC1-BC7 hardware decoding
//! natively in Metal with zero CPU decompression overhead).

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct F4DdsInfo {
    pub width: u32,
    pub height: u32,
    pub mip_count: u32,
    pub array_size: u32,
    pub dxgi_format: u32,
    pub mtl_pixel_format: u32,
    pub block_bytes: u32,
    pub data_offset: u32,
}

/// Maps Windows `DXGI_FORMAT` enum values to macOS Metal `MTLPixelFormat` numeric values.
pub fn dxgi_to_mtl_pixel_format(dxgi: u32) -> u32 {
    match dxgi {
        2 => 125,  // R32G32B32A32_FLOAT -> MTLPixelFormatRGBA32Float
        10 => 115, // R16G16B16A16_FLOAT -> MTLPixelFormatRGBA16Float
        11 => 110, // R16G16B16A16_UNORM -> MTLPixelFormatRGBA16Unorm
        24 => 90,  // R10G10B10A2_UNORM -> MTLPixelFormatRGB10A2Unorm
        26 => 92,  // R11G11B10_FLOAT -> MTLPixelFormatRG11B10Float
        28 => 70,  // R8G8B8A8_UNORM -> MTLPixelFormatRGBA8Unorm
        29 => 71,  // R8G8B8A8_UNORM_SRGB -> MTLPixelFormatRGBA8Unorm_sRGB
        34 => 65,  // R16G16_FLOAT -> MTLPixelFormatRG16Float
        40 => 252, // D32_FLOAT -> MTLPixelFormatDepth32Float
        41 => 55,  // R32_FLOAT -> MTLPixelFormatR32Float
        45 => 255, // D24_UNORM_S8_UINT -> MTLPixelFormatDepth24Unorm_Stencil8
        49 => 30,  // R8G8_UNORM -> MTLPixelFormatRG8Unorm
        54 => 25,  // R16_FLOAT -> MTLPixelFormatR16Float
        61 => 10,  // R8_UNORM -> MTLPixelFormatR8Unorm
        71 => 130, // BC1_UNORM -> MTLPixelFormatBC1_RGBA
        72 => 131, // BC1_UNORM_SRGB -> MTLPixelFormatBC1_RGBA_sRGB
        74 => 132, // BC2_UNORM -> MTLPixelFormatBC2_RGBA
        75 => 133, // BC2_UNORM_SRGB -> MTLPixelFormatBC2_RGBA_sRGB
        77 => 134, // BC3_UNORM -> MTLPixelFormatBC3_RGBA
        78 => 135, // BC3_UNORM_SRGB -> MTLPixelFormatBC3_RGBA_sRGB
        80 => 140, // BC4_UNORM -> MTLPixelFormatBC4_RUnorm
        81 => 141, // BC4_SNORM -> MTLPixelFormatBC4_RSnorm
        83 => 142, // BC5_UNORM -> MTLPixelFormatBC5_RGUnorm
        84 => 143, // BC5_SNORM -> MTLPixelFormatBC5_RGSnorm
        87 => 80,  // B8G8R8A8_UNORM -> MTLPixelFormatBGRA8Unorm
        91 => 81,  // B8G8R8A8_UNORM_SRGB -> MTLPixelFormatBGRA8Unorm_sRGB
        95 => 150, // BC6H_UF16 -> MTLPixelFormatBC6H_RGBUfloat
        96 => 151, // BC6H_SF16 -> MTLPixelFormatBC6H_RGBFloat
        98 => 152, // BC7_UNORM -> MTLPixelFormatBC7_RGBAUnorm
        99 => 153, // BC7_UNORM_SRGB -> MTLPixelFormatBC7_RGBAUnorm_sRGB
        _ => 70,   // Default RGBA8Unorm
    }
}

fn block_bytes_for_dxgi(dxgi: u32) -> u32 {
    match dxgi {
        71 | 72 | 80 | 81 => 8,                        // BC1 / BC4 (8 bytes per 4x4 block)
        74 | 75 | 77 | 78 | 83 | 84 | 95 | 96 | 98 | 99 => 16, // BC2 / BC3 / BC5 / BC6H / BC7
        2 => 16,                                       // RGBA32F
        10 | 11 => 8,                                  // RGBA16
        61 => 1,                                       // R8
        49 | 54 => 2,                                  // RG8 / R16F
        _ => 4,                                        // RGBA8 / BGRA8 / R32F / D24S8
    }
}

pub fn parse_dds_header(data: &[u8]) -> Result<F4DdsInfo, String> {
    if data.len() < 128 || &data[0..4] != b"DDS " {
        return Err("invalid DDS magic or truncated header".into());
    }
    let u32_at = |o: usize| u32::from_le_bytes([data[o], data[o + 1], data[o + 2], data[o + 3]]);
    let height = u32_at(12);
    let width = u32_at(16);
    let mip_count = u32_at(28).max(1);
    let pf_flags = u32_at(80);
    let fourcc = &data[84..88];

    let (dxgi_format, array_size, data_offset) = if (pf_flags & 0x4) != 0 && fourcc == b"DX10" {
        if data.len() < 148 {
            return Err("truncated DX10 extended DDS header".into());
        }
        (u32_at(128), u32_at(140).max(1), 148u32)
    } else if (pf_flags & 0x4) != 0 {
        let fmt = match fourcc {
            b"DXT1" => 71,
            b"DXT3" => 74,
            b"DXT5" => 77,
            b"ATI1" | b"BC4U" => 80,
            b"ATI2" | b"BC5U" => 83,
            _ => 28,
        };
        (fmt, 1u32, 128u32)
    } else {
        (28u32, 1u32, 128u32)
    };

    Ok(F4DdsInfo {
        width,
        height,
        mip_count,
        array_size,
        dxgi_format,
        mtl_pixel_format: dxgi_to_mtl_pixel_format(dxgi_format),
        block_bytes: block_bytes_for_dxgi(dxgi_format),
        data_offset,
    })
}
