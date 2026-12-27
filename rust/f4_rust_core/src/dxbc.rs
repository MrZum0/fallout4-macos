//! Direct3D 11 DXBC (Shader Model 4.0 / 5.0) container parser, SM4/SM5 bytecode
//! translator -> Apple Silicon Metal Shading Language (MSL 3.0), and persistent
//! hash-keyed disk shader cache.
//!
//! Translates Creation Engine's compiled DXBC shaders (`DXBC`, `RDEF`, `ISGN`, `OSGN`,
//! `SHDR`, `SHEX` chunks) directly into clean, valid MSL compilable by Metal's
//! `newLibraryWithSource:` on Apple Silicon GPUs, caching results by 64-bit hash to
//! eliminate shader-compilation stutter during gameplay.

use std::fmt::Write as _;
use std::fs;
use std::path::Path;

use crate::hash::hash64;

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct F4DxbcShaderInfo {
    pub stage: u32, // 0=PS, 1=VS, 2=GS, 3=HS, 4=DS, 5=CS
    pub major_ver: u32,
    pub minor_ver: u32,
    pub instruction_count: u32,
    pub input_count: u32,
    pub output_count: u32,
    pub cbuffer_count: u32,
    pub hash: u64,
}

#[derive(Debug, Clone)]
pub struct SigElement {
    pub semantic: String,
    pub semantic_index: u32,
    pub register: u32,
    pub mask: u8,
    pub sys_value: u32,
}

#[derive(Debug, Clone)]
struct ParsedDxbc<'a> {
    info: F4DxbcShaderInfo,
    inputs: Vec<SigElement>,
    outputs: Vec<SigElement>,
    shader_tokens: &'a [u8],
}

fn u32_le(b: &[u8], off: usize) -> Option<u32> {
    b.get(off..off + 4)
        .map(|s| u32::from_le_bytes([s[0], s[1], s[2], s[3]]))
}

fn read_cstr(chunk: &[u8], off: usize) -> String {
    if off >= chunk.len() {
        return String::from("ATTR");
    }
    let slice = &chunk[off..];
    let end = slice.iter().position(|&c| c == 0).unwrap_or(slice.len());
    String::from_utf8_lossy(&slice[..end]).into_owned()
}

fn parse_sig_chunk(chunk: &[u8]) -> Vec<SigElement> {
    let Some(count) = u32_le(chunk, 0) else {
        return Vec::new();
    };
    let mut out = Vec::with_capacity(count as usize);
    for i in 0..count as usize {
        let base = 8 + i * 24;
        if base + 24 > chunk.len() {
            break;
        }
        let name_off = u32_le(chunk, base).unwrap_or(0) as usize;
        let semantic_index = u32_le(chunk, base + 4).unwrap_or(0);
        let sys_value = u32_le(chunk, base + 8).unwrap_or(0);
        let register = u32_le(chunk, base + 16).unwrap_or(i as u32);
        let mask = chunk[base + 20];
        out.push(SigElement {
            semantic: read_cstr(chunk, name_off),
            semantic_index,
            register,
            mask,
            sys_value,
        });
    }
    out
}

fn parse_dxbc(bytecode: &[u8]) -> Result<ParsedDxbc<'_>, String> {
    if bytecode.len() < 32 || &bytecode[0..4] != b"DXBC" {
        return Err("missing DXBC magic header".into());
    }
    let chunk_count = u32_le(bytecode, 28).ok_or("missing DXBC chunk count")? as usize;
    if 32 + chunk_count * 4 > bytecode.len() {
        return Err("truncated DXBC chunk offset table".into());
    }

    let mut info = F4DxbcShaderInfo {
        hash: hash64(bytecode),
        ..Default::default()
    };
    let mut inputs = Vec::new();
    let mut outputs = Vec::new();
    let mut shader_tokens: &[u8] = &[];

    for i in 0..chunk_count {
        let off = u32_le(bytecode, 32 + i * 4).unwrap_or(0) as usize;
        if off + 8 > bytecode.len() {
            continue;
        }
        let tag = &bytecode[off..off + 4];
        let clen = u32_le(bytecode, off + 4).unwrap_or(0) as usize;
        if off + 8 + clen > bytecode.len() {
            continue;
        }
        let chunk = &bytecode[off + 8..off + 8 + clen];
        match tag {
            b"ISGN" => {
                inputs = parse_sig_chunk(chunk);
                info.input_count = inputs.len() as u32;
            }
            b"OSGN" => {
                outputs = parse_sig_chunk(chunk);
                info.output_count = outputs.len() as u32;
            }
            b"RDEF" => {
                if let Some(cb_cnt) = u32_le(chunk, 0) {
                    info.cbuffer_count = cb_cnt;
                }
            }
            b"SHDR" | b"SHEX" => {
                if chunk.len() >= 8 {
                    let ver_tok = u32_le(chunk, 0).unwrap_or(0);
                    info.stage = (ver_tok >> 16) & 0xffff;
                    info.major_ver = (ver_tok >> 4) & 0xf;
                    info.minor_ver = ver_tok & 0xf;
                    shader_tokens = chunk;
                }
            }
            _ => {}
        }
    }

    if shader_tokens.len() >= 8 {
        info.instruction_count = count_sm5_instructions(shader_tokens);
    }

    Ok(ParsedDxbc {
        info,
        inputs,
        outputs,
        shader_tokens,
    })
}

fn count_sm5_instructions(tokens: &[u8]) -> u32 {
    let mut pos = 8usize;
    let mut count = 0u32;
    while pos + 4 <= tokens.len() {
        let tok = u32_le(tokens, pos).unwrap_or(0);
        let len_dwords = ((tok >> 24) & 0x7f) as usize;
        if len_dwords == 0 {
            break;
        }
        pos += len_dwords * 4;
        count += 1;
    }
    count
}

// SM4/SM5 Opcode constants (D3D10_SB_OPCODE_TYPE)
const OP_ADD: u32 = 0;
const OP_AND: u32 = 1;
const OP_BREAK: u32 = 2;
const OP_DIV: u32 = 14;
const OP_DP2: u32 = 15;
const OP_DP3: u32 = 16;
const OP_DP4: u32 = 17;
const OP_ELSE: u32 = 18;
const OP_ENDIF: u32 = 21;
const OP_ENDLOOP: u32 = 22;
const OP_EQ: u32 = 24;
const OP_EXP: u32 = 25;
const OP_FRC: u32 = 26;
const OP_GE: u32 = 29;
const OP_IF: u32 = 31;
const OP_DISCARD: u32 = 13;
const OP_LOG: u32 = 47;
const OP_LOOP: u32 = 48;
const OP_LT: u32 = 49;
const OP_MAD: u32 = 50;
const OP_MIN: u32 = 51;
const OP_MAX: u32 = 52;
const OP_MOV: u32 = 54;
const OP_MOVC: u32 = 55;
const OP_MUL: u32 = 56;
const OP_NE: u32 = 57;
const OP_RET: u32 = 62;
const OP_RSQ: u32 = 68;
const OP_SAMPLE: u32 = 69;
const OP_SQRT: u32 = 75;
const OP_DCL_TEMPS: u32 = 104;

// Operand types (D3D10_SB_OPERAND_TYPE)
const OPERAND_TEMP: u32 = 0;
const OPERAND_INPUT: u32 = 1;
const OPERAND_OUTPUT: u32 = 2;
const OPERAND_IMM32: u32 = 4;
const OPERAND_SAMPLER: u32 = 6;
const OPERAND_RESOURCE: u32 = 7;
const OPERAND_CBUFFER: u32 = 8;

#[derive(Debug, Clone)]
struct DecodedOperand {
    expr: String,
    write_mask: String,
}

fn swizzle_str(swiz: u8) -> String {
    const CH: [char; 4] = ['x', 'y', 'z', 'w'];
    let mut s = String::with_capacity(4);
    s.push(CH[(swiz & 3) as usize]);
    s.push(CH[((swiz >> 2) & 3) as usize]);
    s.push(CH[((swiz >> 4) & 3) as usize]);
    s.push(CH[((swiz >> 6) & 3) as usize]);
    s
}

fn mask_str(mask: u8) -> String {
    const CH: [char; 4] = ['x', 'y', 'z', 'w'];
    let mut s = String::with_capacity(4);
    for i in 0..4 {
        if (mask & (1 << i)) != 0 {
            s.push(CH[i]);
        }
    }
    if s.is_empty() {
        s.push_str("xyzw");
    }
    s
}

fn decode_operand(dwords: &[u32], idx: &mut usize) -> Option<DecodedOperand> {
    let tok = *dwords.get(*idx)?;
    *idx += 1;

    let num_comp = tok & 0x3;
    let sel_mode = (tok >> 2) & 0x3;
    let op_type = (tok >> 12) & 0xff;
    let index_dim = (tok >> 20) & 0x3;
    let extended = ((tok >> 31) & 1) != 0;

    let mut negate = false;
    let mut abs = false;
    if extended {
        let ext = *dwords.get(*idx)?;
        *idx += 1;
        if (ext & 0x3f) == 1 {
            let mods = (ext >> 6) & 0xff;
            negate = (mods & 1) != 0;
            abs = (mods & 2) != 0;
        }
    }

    let mut indices = [0u32; 3];
    for d in 0..index_dim as usize {
        let rep = (tok >> (22 + d * 3)) & 0x7;
        if rep == 0 || rep == 3 {
            indices[d] = *dwords.get(*idx)?;
            *idx += 1;
        }
    }

    let (write_mask, swiz) = if num_comp == 2 {
        match sel_mode {
            0 => (mask_str(((tok >> 4) & 0xf) as u8), String::from("xyzw")),
            1 => (
                String::from("xyzw"),
                swizzle_str(((tok >> 4) & 0xff) as u8),
            ),
            2 => {
                let c = ['x', 'y', 'z', 'w'][((tok >> 4) & 3) as usize];
                let s = format!("{c}{c}{c}{c}");
                (String::from("xyzw"), s)
            }
            _ => (String::from("xyzw"), String::from("xyzw")),
        }
    } else {
        (String::from("xyzw"), String::from("xyzw"))
    };

    let base = match op_type {
        OPERAND_TEMP => format!("r[{}].{swiz}", indices[0]),
        OPERAND_INPUT => format!("in_v[{}].{swiz}", indices[0]),
        OPERAND_OUTPUT => format!("out_o[{}]", indices[0]),
        OPERAND_CBUFFER => format!("cb{}.v[{}].{swiz}", indices[0], indices[1]),
        OPERAND_RESOURCE => format!("tex{}", indices[0]),
        OPERAND_SAMPLER => format!("samp{}", indices[0]),
        OPERAND_IMM32 => {
            if num_comp == 2 {
                let a = f32::from_bits(*dwords.get(*idx)?);
                let b = f32::from_bits(*dwords.get(*idx + 1)?);
                let c = f32::from_bits(*dwords.get(*idx + 2)?);
                let d = f32::from_bits(*dwords.get(*idx + 3)?);
                *idx += 4;
                format!("float4({a:.6}f, {b:.6}f, {c:.6}f, {d:.6}f)")
            } else {
                let a = f32::from_bits(*dwords.get(*idx)?);
                *idx += 1;
                format!("float4({a:.6}f)")
            }
        }
        _ => String::from("float4(0.0f)"),
    };

    let mut expr = base;
    if abs {
        expr = format!("abs({expr})");
    }
    if negate {
        expr = format!("(-({expr}))");
    }

    Some(DecodedOperand { expr, write_mask })
}

fn translate_instructions(tokens: &[u8]) -> (usize, String) {
    let mut body = String::new();
    let mut temp_count = 8usize;
    let mut pos = 8usize;
    let mut indent = 1usize;

    while pos + 4 <= tokens.len() {
        let tok = u32_le(tokens, pos).unwrap_or(0);
        let opcode = tok & 0x7ff;
        let len_dwords = ((tok >> 24) & 0x7f) as usize;
        if len_dwords == 0 || pos + len_dwords * 4 > tokens.len() {
            break;
        }
        let mut dwords = Vec::with_capacity(len_dwords);
        for i in 0..len_dwords {
            dwords.push(u32_le(tokens, pos + i * 4).unwrap_or(0));
        }
        pos += len_dwords * 4;

        let saturate = ((tok >> 13) & 1) != 0;
        let pad = "    ".repeat(indent);

        if opcode == OP_DCL_TEMPS && dwords.len() >= 2 {
            temp_count = (dwords[1] as usize).clamp(1, 64);
            continue;
        }

        let mut oi = 1usize;
        // Skip extended opcode tokens
        let mut ext_flag = (tok >> 31) & 1;
        while ext_flag != 0 && oi < dwords.len() {
            ext_flag = (dwords[oi] >> 31) & 1;
            oi += 1;
        }

        let wrap_sat = |expr: String| -> String {
            if saturate {
                format!("saturate({expr})")
            } else {
                expr
            }
        };

        let emit_assign = |out: &mut String, dst: &DecodedOperand, rhs: String| {
            let rhs_sat = wrap_sat(rhs);
            let m = &dst.write_mask;
            let dst_base = dst.expr.split('.').next().unwrap_or(&dst.expr);
            if m.len() == 4 {
                let _ = writeln!(out, "{pad}{dst_base} = {rhs_sat};");
            } else {
                let _ = writeln!(out, "{pad}{dst_base}.{m} = ({rhs_sat}).{m};");
            }
        };

        match opcode {
            OP_MOV => {
                if let (Some(dst), Some(s0)) =
                    (decode_operand(&dwords, &mut oi), decode_operand(&dwords, &mut oi))
                {
                    emit_assign(&mut body, &dst, s0.expr);
                }
            }
            OP_ADD | OP_MUL | OP_DIV => {
                let sym = match opcode {
                    OP_ADD => "+",
                    OP_MUL => "*",
                    _ => "/",
                };
                if let (Some(dst), Some(s0), Some(s1)) = (
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                ) {
                    emit_assign(&mut body, &dst, format!("({} {sym} {})", s0.expr, s1.expr));
                }
            }
            OP_MAD => {
                if let (Some(dst), Some(s0), Some(s1), Some(s2)) = (
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!("fma({}, {}, {})", s0.expr, s1.expr, s2.expr),
                    );
                }
            }
            OP_DP2 | OP_DP3 | OP_DP4 => {
                let comp = match opcode {
                    OP_DP2 => ".xy",
                    OP_DP3 => ".xyz",
                    _ => "",
                };
                if let (Some(dst), Some(s0), Some(s1)) = (
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!("float4(dot(({}){comp}, ({}){comp}))", s0.expr, s1.expr),
                    );
                }
            }
            OP_MIN | OP_MAX => {
                let f = if opcode == OP_MIN { "min" } else { "max" };
                if let (Some(dst), Some(s0), Some(s1)) = (
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                ) {
                    emit_assign(&mut body, &dst, format!("{f}({}, {})", s0.expr, s1.expr));
                }
            }
            OP_SQRT | OP_RSQ | OP_FRC | OP_EXP | OP_LOG => {
                let f = match opcode {
                    OP_SQRT => "sqrt",
                    OP_RSQ => "rsqrt",
                    OP_FRC => "fract",
                    OP_EXP => "exp2",
                    _ => "log2",
                };
                if let (Some(dst), Some(s0)) =
                    (decode_operand(&dwords, &mut oi), decode_operand(&dwords, &mut oi))
                {
                    emit_assign(&mut body, &dst, format!("{f}({})", s0.expr));
                }
            }
            OP_LT | OP_GE | OP_EQ | OP_NE => {
                let op = match opcode {
                    OP_LT => "<",
                    OP_GE => ">=",
                    OP_EQ => "==",
                    _ => "!=",
                };
                if let (Some(dst), Some(s0), Some(s1)) = (
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!("select(float4(0.0f), float4(1.0f), ({} {op} {}))", s0.expr, s1.expr),
                    );
                }
            }
            OP_MOVC => {
                if let (Some(dst), Some(c), Some(a), Some(b)) = (
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!("select({}, {}, ({} != float4(0.0f)))", b.expr, a.expr, c.expr),
                    );
                }
            }
            OP_AND => {
                if let (Some(dst), Some(s0), Some(s1)) = (
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!(
                            "as_type<float4>(as_type<uint4>({}) & as_type<uint4>({}))",
                            s0.expr, s1.expr
                        ),
                    );
                }
            }
            OP_SAMPLE => {
                if let (Some(dst), Some(coord), Some(res), Some(samp)) = (
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                    decode_operand(&dwords, &mut oi),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!("{}.sample({}, ({}).xy)", res.expr, samp.expr, coord.expr),
                    );
                }
            }
            OP_DISCARD => {
                let _ = writeln!(body, "{pad}discard_fragment();");
            }
            OP_IF => {
                if let Some(cond) = decode_operand(&dwords, &mut oi) {
                    let nz = ((tok >> 18) & 1) != 0;
                    let cmp = if nz { "!= 0.0f" } else { "== 0.0f" };
                    let _ = writeln!(body, "{pad}if (({}).x {cmp}) {{", cond.expr);
                    indent += 1;
                }
            }
            OP_ELSE => {
                indent = indent.saturating_sub(1).max(1);
                let p = "    ".repeat(indent);
                let _ = writeln!(body, "{p}}} else {{");
                indent += 1;
            }
            OP_ENDIF | OP_ENDLOOP => {
                indent = indent.saturating_sub(1).max(1);
                let p = "    ".repeat(indent);
                let _ = writeln!(body, "{p}}}");
            }
            OP_LOOP => {
                let _ = writeln!(body, "{pad}for (int _loop_i = 0; _loop_i < 1024; ++_loop_i) {{");
                indent += 1;
            }
            OP_BREAK => {
                let _ = writeln!(body, "{pad}break;");
            }
            OP_RET => {
                break;
            }
            _ => {}
        }
    }

    (temp_count, body)
}

pub fn inspect_dxbc(bytecode: &[u8]) -> Result<F4DxbcShaderInfo, String> {
    Ok(parse_dxbc(bytecode)?.info)
}

pub fn translate_dxbc_to_msl(
    bytecode: &[u8],
    cache_dir: Option<&Path>,
) -> Result<(String, F4DxbcShaderInfo), String> {
    let parsed = parse_dxbc(bytecode)?;
    let info = parsed.info;

    if let Some(dir) = cache_dir {
        let cached = dir.join(format!("{:016x}.metal", info.hash));
        if let Ok(msl) = fs::read_to_string(&cached) {
            return Ok((msl, info));
        }
    }

    let (temp_count, body) = translate_instructions(parsed.shader_tokens);
    let in_count = parsed.inputs.len().max(1);
    let out_count = parsed.outputs.len().max(1);

    let mut msl = String::with_capacity(2048);
    msl.push_str("#include <metal_stdlib>\nusing namespace metal;\n\n");
    let _ = writeln!(
        msl,
        "// Translated from Direct3D 11 DXBC SM{}.{} (stage={}, hash={:016x}) by MacFO4 Rust f4-dxbc\n",
        info.major_ver, info.minor_ver, info.stage, info.hash
    );

    msl.push_str("struct F4CBuffer { float4 v[256]; };\n\n");

    match info.stage {
        // Vertex Shader
        1 => {
            msl.push_str("struct VSIn {\n");
            for i in 0..in_count {
                let _ = writeln!(msl, "    float4 a{i} [[attribute({i})]];");
            }
            msl.push_str("};\n\nstruct VSOut {\n");
            let mut has_pos = false;
            for (i, el) in parsed.outputs.iter().enumerate() {
                if el.semantic.eq_ignore_ascii_case("SV_Position")
                    || el.semantic.eq_ignore_ascii_case("POSITION")
                {
                    let _ = writeln!(msl, "    float4 o{i} [[position]];");
                    has_pos = true;
                } else {
                    let _ = writeln!(msl, "    float4 o{i};");
                }
            }
            if !has_pos {
                msl.push_str("    float4 pos [[position]];\n");
            }
            msl.push_str("};\n\nvertex VSOut f4_vs_main(\n");
            msl.push_str("    VSIn in [[stage_in]],\n");
            msl.push_str("    constant F4CBuffer& cb0 [[buffer(0)]],\n");
            msl.push_str("    constant F4CBuffer& cb1 [[buffer(1)]],\n");
            msl.push_str("    texture2d<float> tex0 [[texture(0)]],\n");
            msl.push_str("    sampler samp0 [[sampler(0)]]\n");
            msl.push_str(") {\n");
            let _ = writeln!(msl, "    (void)cb0; (void)cb1; (void)tex0; (void)samp0;");
            let _ = writeln!(msl, "    float4 in_v[{in_count}];");
            for i in 0..in_count {
                let _ = writeln!(msl, "    in_v[{i}] = in.a{i};");
            }
            let _ = writeln!(msl, "    float4 r[{temp_count}];");
            let _ = writeln!(msl, "    for (int i = 0; i < {temp_count}; ++i) r[i] = float4(0.0f);");
            let _ = writeln!(msl, "    float4 out_o[{out_count}];");
            let _ = writeln!(msl, "    for (int i = 0; i < {out_count}; ++i) out_o[i] = float4(0.0f);");
            msl.push_str(&body);
            msl.push_str("    VSOut res;\n");
            for i in 0..parsed.outputs.len() {
                let _ = writeln!(msl, "    res.o{i} = out_o[{i}];");
            }
            if !has_pos {
                msl.push_str("    res.pos = out_o[0];\n");
            }
            msl.push_str("    return res;\n}\n");
        }
        // Compute Shader
        5 => {
            msl.push_str("kernel void f4_cs_main(\n");
            msl.push_str("    constant F4CBuffer& cb0 [[buffer(0)]],\n");
            msl.push_str("    device float4* out_buf [[buffer(1)]],\n");
            msl.push_str("    texture2d<float> tex0 [[texture(0)]],\n");
            msl.push_str("    sampler samp0 [[sampler(0)]],\n");
            msl.push_str("    uint3 tid [[thread_position_in_grid]]\n");
            msl.push_str(") {\n");
            msl.push_str("    (void)cb0; (void)tex0; (void)samp0;\n");
            let _ = writeln!(msl, "    float4 in_v[1] = {{ float4(tid.x, tid.y, tid.z, 1.0f) }};");
            let _ = writeln!(msl, "    float4 r[{temp_count}];");
            let _ = writeln!(msl, "    for (int i = 0; i < {temp_count}; ++i) r[i] = float4(0.0f);");
            msl.push_str("    float4 out_o[1] = { float4(0.0f) };\n");
            msl.push_str(&body);
            msl.push_str("    out_buf[tid.x] = out_o[0];\n}\n");
        }
        // Pixel / Fragment Shader (stage == 0) and fallback stages
        _ => {
            msl.push_str("struct PSIn {\n");
            let mut has_pos = false;
            for (i, el) in parsed.inputs.iter().enumerate() {
                if el.semantic.eq_ignore_ascii_case("SV_Position")
                    || el.semantic.eq_ignore_ascii_case("POSITION")
                {
                    let _ = writeln!(msl, "    float4 v{i} [[position]];");
                    has_pos = true;
                } else {
                    let _ = writeln!(msl, "    float4 v{i};");
                }
            }
            if !has_pos {
                msl.push_str("    float4 pos [[position]];\n");
            }
            msl.push_str("};\n\nfragment float4 f4_ps_main(\n");
            msl.push_str("    PSIn in [[stage_in]],\n");
            msl.push_str("    constant F4CBuffer& cb0 [[buffer(0)]],\n");
            msl.push_str("    constant F4CBuffer& cb1 [[buffer(1)]],\n");
            msl.push_str("    texture2d<float> tex0 [[texture(0)]],\n");
            msl.push_str("    texture2d<float> tex1 [[texture(1)]],\n");
            msl.push_str("    sampler samp0 [[sampler(0)]],\n");
            msl.push_str("    sampler samp1 [[sampler(1)]]\n");
            msl.push_str(") {\n");
            msl.push_str("    (void)cb0; (void)cb1; (void)tex0; (void)tex1; (void)samp0; (void)samp1;\n");
            let _ = writeln!(msl, "    float4 in_v[{in_count}];");
            for i in 0..parsed.inputs.len() {
                let _ = writeln!(msl, "    in_v[{i}] = in.v{i};");
            }
            if parsed.inputs.is_empty() {
                msl.push_str("    in_v[0] = in.pos;\n");
            }
            let _ = writeln!(msl, "    float4 r[{temp_count}];");
            let _ = writeln!(msl, "    for (int i = 0; i < {temp_count}; ++i) r[i] = float4(0.0f);");
            let _ = writeln!(msl, "    float4 out_o[{out_count}];");
            let _ = writeln!(msl, "    for (int i = 0; i < {out_count}; ++i) out_o[i] = float4(1.0f);");
            msl.push_str(&body);
            msl.push_str("    return out_o[0];\n}\n");
        }
    }

    if let Some(dir) = cache_dir {
        let _ = fs::create_dir_all(dir);
        let _ = fs::write(dir.join(format!("{:016x}.metal", info.hash)), &msl);
    }

    Ok((msl, info))
}
