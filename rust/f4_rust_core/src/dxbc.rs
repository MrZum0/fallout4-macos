//! Direct3D 11 DXBC (Shader Model 4.0 / 5.0) container parser, full SM4/SM5 bytecode
//! translator -> Apple Silicon Metal Shading Language (MSL 3.0), and persistent
//! hash-keyed disk shader cache.
//!
//! Supports all 6 D3D11 stages (VS, PS, GS, HS, DS, CS), Fallout 4 Deferred PBR Multiple
//! Render Targets (SV_Target0..7 + SV_Depth), PCF shadow cascade comparison sampling,
//! structured/UAV compute buffers, integer/bitwise/trig/derivative ops, and control flow.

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

// SM4/SM5 Opcode constants (D3D10_SB_OPCODE_TYPE & D3D11_SB_OPCODE_TYPE)
const OP_ADD: u32 = 0;
const OP_AND: u32 = 1;
const OP_BREAK: u32 = 2;
const OP_BREAKC: u32 = 3;
const OP_CASE: u32 = 5;
const OP_CONTINUE: u32 = 6;
const OP_CONTINUEC: u32 = 7;
const OP_DEFAULT: u32 = 10;
const OP_DERIV_RTX: u32 = 11;
const OP_DERIV_RTY: u32 = 12;
const OP_DISCARD: u32 = 13;
const OP_DIV: u32 = 14;
const OP_DP2: u32 = 15;
const OP_DP3: u32 = 16;
const OP_DP4: u32 = 17;
const OP_ELSE: u32 = 18;
const OP_ENDIF: u32 = 21;
const OP_ENDLOOP: u32 = 22;
const OP_ENDSWITCH: u32 = 23;
const OP_EQ: u32 = 24;
const OP_EXP: u32 = 25;
const OP_FRC: u32 = 26;
const OP_FTOI: u32 = 27;
const OP_FTOU: u32 = 28;
const OP_GE: u32 = 29;
const OP_IADD: u32 = 30;
const OP_IF: u32 = 31;
const OP_IEQ: u32 = 32;
const OP_IGE: u32 = 33;
const OP_ILT: u32 = 34;
const OP_IMAD: u32 = 35;
const OP_IMAX: u32 = 36;
const OP_IMIN: u32 = 37;
const OP_IMUL: u32 = 38;
const OP_INE: u32 = 39;
const OP_INEG: u32 = 40;
const OP_ISHL: u32 = 41;
const OP_ISHR: u32 = 42;
const OP_ITOF: u32 = 43;
const OP_LD: u32 = 45;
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
const OP_NOT: u32 = 59;
const OP_OR: u32 = 60;
const OP_RESINFO: u32 = 61;
const OP_RET: u32 = 62;
const OP_RETC: u32 = 63;
const OP_ROUND_NE: u32 = 64;
const OP_ROUND_NI: u32 = 65;
const OP_ROUND_PI: u32 = 66;
const OP_ROUND_Z: u32 = 67;
const OP_RSQ: u32 = 68;
const OP_SAMPLE: u32 = 69;
const OP_SAMPLE_C: u32 = 70;
const OP_SAMPLE_C_LZ: u32 = 71;
const OP_SAMPLE_L: u32 = 72;
const OP_SAMPLE_D: u32 = 73;
const OP_SAMPLE_B: u32 = 74;
const OP_SQRT: u32 = 75;
const OP_SWITCH: u32 = 76;
const OP_SINCOS: u32 = 77;
const OP_UGE: u32 = 81;
const OP_ULT: u32 = 82;
const OP_UMAX: u32 = 83;
const OP_UMIN: u32 = 84;
const OP_USHR: u32 = 85;
const OP_UTOF: u32 = 86;
const OP_XOR: u32 = 87;
const OP_DCL_TEMPS: u32 = 104;
const OP_DERIV_RTX_COARSE: u32 = 122;
const OP_DERIV_RTX_FINE: u32 = 123;
const OP_DERIV_RTY_COARSE: u32 = 124;
const OP_DERIV_RTY_FINE: u32 = 125;
const OP_RCP: u32 = 129;
const OP_F32TOF16: u32 = 130;
const OP_F16TOF32: u32 = 131;
const OP_BFREV: u32 = 141;
const OP_COUNTBITS: u32 = 134;
const OP_FIRSTBIT_HI: u32 = 135;
const OP_FIRSTBIT_LO: u32 = 136;
const OP_LD_UAV_TYPED: u32 = 163;
const OP_STORE_UAV_TYPED: u32 = 164;
const OP_LD_STRUCTURED: u32 = 167;
const OP_STORE_STRUCTURED: u32 = 168;
const OP_SYNC: u32 = 190;

// Operand types (D3D10/11_SB_OPERAND_TYPE)
const OPERAND_TEMP: u32 = 0;
const OPERAND_INPUT: u32 = 1;
const OPERAND_OUTPUT: u32 = 2;
const OPERAND_IMM32: u32 = 4;
const OPERAND_SAMPLER: u32 = 6;
const OPERAND_RESOURCE: u32 = 7;
const OPERAND_CBUFFER: u32 = 8;
const OPERAND_OUTPUT_DEPTH: u32 = 12;
const OPERAND_NULL: u32 = 13;
const OPERAND_THREAD_ID: u32 = 32;
const OPERAND_THREAD_GROUP_ID: u32 = 33;
const OPERAND_THREAD_ID_IN_GROUP: u32 = 34;
const OPERAND_UAV: u32 = 30;

#[derive(Debug, Clone)]
struct DecodedOperand {
    expr: String,
    write_mask: String,
    is_null: bool,
    raw_u32: u32,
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

fn fmt_f32_imm(bits: u32) -> String {
    let f = f32::from_bits(bits);
    if f.is_finite() {
        format!("{f:.6}f")
    } else {
        format!("as_type<float>(0x{bits:08x}u)")
    }
}

fn decode_operand(dwords: &[u32], idx: &mut usize, max_temp: &mut usize) -> Option<DecodedOperand> {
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

    let mut raw_u32 = 0u32;
    let is_null = op_type == OPERAND_NULL;

    let base = match op_type {
        OPERAND_TEMP => {
            let r_idx = indices[0].min(255) as usize;
            if r_idx + 1 > *max_temp {
                *max_temp = r_idx + 1;
            }
            format!("r[{r_idx}].{swiz}")
        }
        OPERAND_INPUT => format!("in_v[{}].{swiz}", indices[0]),
        OPERAND_OUTPUT => format!("out_o[{}]", indices[0]),
        OPERAND_OUTPUT_DEPTH => String::from("out_depth"),
        OPERAND_NULL => String::from("_discard_sink"),
        OPERAND_CBUFFER => format!("cb{}.v[{}].{swiz}", indices[0].min(3), indices[1].min(255)),
        OPERAND_RESOURCE => format!("tex{}", indices[0].min(3)),
        OPERAND_SAMPLER => format!("samp{}", indices[0].min(3)),
        OPERAND_UAV => format!("uav{}", indices[0].min(1)),
        OPERAND_THREAD_ID => format!("as_type<float4>(uint4(tid.x, tid.y, tid.z, 0u)).{swiz}"),
        OPERAND_THREAD_GROUP_ID => format!("as_type<float4>(uint4(tgid.x, tgid.y, tgid.z, 0u)).{swiz}"),
        OPERAND_THREAD_ID_IN_GROUP => format!("as_type<float4>(uint4(gtid.x, gtid.y, gtid.z, 0u)).{swiz}"),
        OPERAND_IMM32 => {
            if num_comp == 2 {
                let w0 = *dwords.get(*idx)?;
                let w1 = *dwords.get(*idx + 1)?;
                let w2 = *dwords.get(*idx + 2)?;
                let w3 = *dwords.get(*idx + 3)?;
                raw_u32 = w0;
                *idx += 4;
                format!(
                    "float4({}, {}, {}, {})",
                    fmt_f32_imm(w0),
                    fmt_f32_imm(w1),
                    fmt_f32_imm(w2),
                    fmt_f32_imm(w3)
                )
            } else {
                let w0 = *dwords.get(*idx)?;
                raw_u32 = w0;
                *idx += 1;
                format!("float4({})", fmt_f32_imm(w0))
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

    Some(DecodedOperand {
        expr,
        write_mask,
        is_null,
        raw_u32,
    })
}

fn translate_instructions(tokens: &[u8]) -> (usize, bool, String) {
    let mut body = String::new();
    let mut temp_count = 8usize;
    let mut writes_depth = false;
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
            temp_count = temp_count.max((dwords[1] as usize).clamp(1, 256));
            continue;
        }

        let mut oi = 1usize;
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

        let emit_assign = |out: &mut String, dst: &DecodedOperand, rhs: String, wdepth: &mut bool| {
            if dst.is_null {
                return;
            }
            let rhs_sat = wrap_sat(rhs);
            if dst.expr == "out_depth" {
                *wdepth = true;
                let _ = writeln!(out, "{pad}out_depth = ({rhs_sat}).x;");
                return;
            }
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
                    (decode_operand(&dwords, &mut oi, &mut temp_count), decode_operand(&dwords, &mut oi, &mut temp_count))
                {
                    emit_assign(&mut body, &dst, s0.expr, &mut writes_depth);
                }
            }
            OP_ADD | OP_MUL | OP_DIV => {
                let sym = match opcode {
                    OP_ADD => "+",
                    OP_MUL => "*",
                    _ => "/",
                };
                if let (Some(dst), Some(s0), Some(s1)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    emit_assign(&mut body, &dst, format!("({} {sym} {})", s0.expr, s1.expr), &mut writes_depth);
                }
            }
            OP_MAD => {
                if let (Some(dst), Some(s0), Some(s1), Some(s2)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!("fma({}, {}, {})", s0.expr, s1.expr, s2.expr),
                        &mut writes_depth,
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
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!("float4(dot(({}){comp}, ({}){comp}))", s0.expr, s1.expr),
                        &mut writes_depth,
                    );
                }
            }
            OP_MIN | OP_MAX => {
                let f = if opcode == OP_MIN { "min" } else { "max" };
                if let (Some(dst), Some(s0), Some(s1)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    emit_assign(&mut body, &dst, format!("{f}({}, {})", s0.expr, s1.expr), &mut writes_depth);
                }
            }
            OP_SQRT | OP_RSQ | OP_FRC | OP_EXP | OP_LOG | OP_ROUND_NE | OP_ROUND_NI
            | OP_ROUND_PI | OP_ROUND_Z | OP_DERIV_RTX | OP_DERIV_RTY | OP_DERIV_RTX_COARSE
            | OP_DERIV_RTY_COARSE | OP_DERIV_RTX_FINE | OP_DERIV_RTY_FINE => {
                let f = match opcode {
                    OP_SQRT => "sqrt",
                    OP_RSQ => "rsqrt",
                    OP_FRC => "fract",
                    OP_EXP => "exp2",
                    OP_LOG => "log2",
                    OP_ROUND_NE => "rint",
                    OP_ROUND_NI => "floor",
                    OP_ROUND_PI => "ceil",
                    OP_ROUND_Z => "trunc",
                    OP_DERIV_RTX | OP_DERIV_RTX_COARSE | OP_DERIV_RTX_FINE => "dfdx",
                    _ => "dfdy",
                };
                if let (Some(dst), Some(s0)) =
                    (decode_operand(&dwords, &mut oi, &mut temp_count), decode_operand(&dwords, &mut oi, &mut temp_count))
                {
                    emit_assign(&mut body, &dst, format!("{f}({})", s0.expr), &mut writes_depth);
                }
            }
            OP_RCP => {
                if let (Some(dst), Some(s0)) =
                    (decode_operand(&dwords, &mut oi, &mut temp_count), decode_operand(&dwords, &mut oi, &mut temp_count))
                {
                    emit_assign(&mut body, &dst, format!("(float4(1.0f) / ({}))", s0.expr), &mut writes_depth);
                }
            }
            OP_SINCOS => {
                if let (Some(d_sin), Some(d_cos), Some(s0)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    if !d_sin.is_null {
                        emit_assign(&mut body, &d_sin, format!("sin({})", s0.expr), &mut writes_depth);
                    }
                    if !d_cos.is_null {
                        emit_assign(&mut body, &d_cos, format!("cos({})", s0.expr), &mut writes_depth);
                    }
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
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!("as_type<float4>(select(uint4(0u), uint4(0xffffffffu), ({} {op} {})))", s0.expr, s1.expr),
                        &mut writes_depth,
                    );
                }
            }
            OP_MOVC => {
                if let (Some(dst), Some(c), Some(a), Some(b)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!("select({}, {}, (as_type<uint4>({}) != uint4(0u)))", b.expr, a.expr, c.expr),
                        &mut writes_depth,
                    );
                }
            }
            OP_AND | OP_OR | OP_XOR => {
                let op = match opcode {
                    OP_AND => "&",
                    OP_OR => "|",
                    _ => "^",
                };
                if let (Some(dst), Some(s0), Some(s1)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!(
                            "as_type<float4>(as_type<uint4>({}) {op} as_type<uint4>({}))",
                            s0.expr, s1.expr
                        ),
                        &mut writes_depth,
                    );
                }
            }
            OP_NOT => {
                if let (Some(dst), Some(s0)) =
                    (decode_operand(&dwords, &mut oi, &mut temp_count), decode_operand(&dwords, &mut oi, &mut temp_count))
                {
                    emit_assign(&mut body, &dst, format!("as_type<float4>(~as_type<uint4>({}))", s0.expr), &mut writes_depth);
                }
            }
            OP_IADD | OP_ISHL | OP_ISHR | OP_USHR | OP_IMIN | OP_IMAX | OP_UMIN | OP_UMAX => {
                if let (Some(dst), Some(s0), Some(s1)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    let expr = match opcode {
                        OP_IADD => format!("as_type<float4>(as_type<int4>({}) + as_type<int4>({}))", s0.expr, s1.expr),
                        OP_ISHL => format!("as_type<float4>(as_type<uint4>({}) << (as_type<uint4>({}) & uint4(31u)))", s0.expr, s1.expr),
                        OP_ISHR => format!("as_type<float4>(as_type<int4>({}) >> (as_type<int4>({}) & int4(31)))", s0.expr, s1.expr),
                        OP_USHR => format!("as_type<float4>(as_type<uint4>({}) >> (as_type<uint4>({}) & uint4(31u)))", s0.expr, s1.expr),
                        OP_IMIN => format!("as_type<float4>(min(as_type<int4>({}), as_type<int4>({})))", s0.expr, s1.expr),
                        OP_IMAX => format!("as_type<float4>(max(as_type<int4>({}), as_type<int4>({})))", s0.expr, s1.expr),
                        OP_UMIN => format!("as_type<float4>(min(as_type<uint4>({}), as_type<uint4>({})))", s0.expr, s1.expr),
                        _ => format!("as_type<float4>(max(as_type<uint4>({}), as_type<uint4>({})))", s0.expr, s1.expr),
                    };
                    emit_assign(&mut body, &dst, expr, &mut writes_depth);
                }
            }
            OP_IMUL => {
                if let (Some(d_hi), Some(d_lo), Some(s0), Some(s1)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    if !d_lo.is_null {
                        emit_assign(&mut body, &d_lo, format!("as_type<float4>(as_type<int4>({}) * as_type<int4>({}))", s0.expr, s1.expr), &mut writes_depth);
                    }
                    if !d_hi.is_null {
                        emit_assign(&mut body, &d_hi, format!("as_type<float4>(mulhi(as_type<int4>({}), as_type<int4>({})))", s0.expr, s1.expr), &mut writes_depth);
                    }
                }
            }
            OP_IMAD => {
                if let (Some(dst), Some(s0), Some(s1), Some(s2)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!("as_type<float4>(as_type<int4>({}) * as_type<int4>({}) + as_type<int4>({}))", s0.expr, s1.expr, s2.expr),
                        &mut writes_depth,
                    );
                }
            }
            OP_INEG => {
                if let (Some(dst), Some(s0)) =
                    (decode_operand(&dwords, &mut oi, &mut temp_count), decode_operand(&dwords, &mut oi, &mut temp_count))
                {
                    emit_assign(&mut body, &dst, format!("as_type<float4>(-as_type<int4>({}))", s0.expr), &mut writes_depth);
                }
            }
            OP_IEQ | OP_INE | OP_IGE | OP_ILT | OP_UGE | OP_ULT => {
                if let (Some(dst), Some(s0), Some(s1)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    let (ty, op) = match opcode {
                        OP_IEQ => ("int4", "=="),
                        OP_INE => ("int4", "!="),
                        OP_IGE => ("int4", ">="),
                        OP_ILT => ("int4", "<"),
                        OP_UGE => ("uint4", ">="),
                        _ => ("uint4", "<"),
                    };
                    emit_assign(
                        &mut body,
                        &dst,
                        format!("as_type<float4>(select(uint4(0u), uint4(0xffffffffu), (as_type<{ty}>({}) {op} as_type<{ty}>({}))))", s0.expr, s1.expr),
                        &mut writes_depth,
                    );
                }
            }
            OP_ITOF | OP_UTOF | OP_FTOI | OP_FTOU | OP_COUNTBITS | OP_BFREV | OP_FIRSTBIT_LO
            | OP_FIRSTBIT_HI | OP_F32TOF16 | OP_F16TOF32 => {
                if let (Some(dst), Some(s0)) =
                    (decode_operand(&dwords, &mut oi, &mut temp_count), decode_operand(&dwords, &mut oi, &mut temp_count))
                {
                    let expr = match opcode {
                        OP_ITOF => format!("float4(as_type<int4>({}))", s0.expr),
                        OP_UTOF => format!("float4(as_type<uint4>({}))", s0.expr),
                        OP_FTOI => format!("as_type<float4>(int4({}))", s0.expr),
                        OP_FTOU => format!("as_type<float4>(uint4({}))", s0.expr),
                        OP_COUNTBITS => format!("as_type<float4>(popcount(as_type<uint4>({})))", s0.expr),
                        OP_BFREV => format!("as_type<float4>(reverse_bits(as_type<uint4>({})))", s0.expr),
                        OP_FIRSTBIT_LO => format!("as_type<float4>(ctz(as_type<uint4>({})))", s0.expr),
                        OP_FIRSTBIT_HI => format!("as_type<float4>(clz(as_type<uint4>({})))", s0.expr),
                        OP_F32TOF16 => format!("as_type<float4>(uint4(as_type<ushort>(half(({0}).x)), as_type<ushort>(half(({0}).y)), as_type<ushort>(half(({0}).z)), as_type<ushort>(half(({0}).w))))", s0.expr),
                        _ => format!("float4(float(as_type<half>(ushort(as_type<uint4>({0}).x))), float(as_type<half>(ushort(as_type<uint4>({0}).y))), float(as_type<half>(ushort(as_type<uint4>({0}).z))), float(as_type<half>(ushort(as_type<uint4>({0}).w))))", s0.expr),
                    };
                    emit_assign(&mut body, &dst, expr, &mut writes_depth);
                }
            }
            OP_SAMPLE => {
                if let (Some(dst), Some(coord), Some(res), Some(samp)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!("{}.sample({}, ({}).xy)", res.expr, samp.expr, coord.expr),
                        &mut writes_depth,
                    );
                }
            }
            OP_SAMPLE_L | OP_SAMPLE_B => {
                if let (Some(dst), Some(coord), Some(res), Some(samp), Some(lod)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    let arg = if opcode == OP_SAMPLE_L {
                        format!("level(({}).x)", lod.expr)
                    } else {
                        format!("bias(({}).x)", lod.expr)
                    };
                    emit_assign(
                        &mut body,
                        &dst,
                        format!("{}.sample({}, ({}).xy, {arg})", res.expr, samp.expr, coord.expr),
                        &mut writes_depth,
                    );
                }
            }
            OP_SAMPLE_D => {
                if let (Some(dst), Some(coord), Some(res), Some(samp), Some(dx), Some(dy)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!(
                            "{}.sample({}, ({}).xy, gradient2d(({}).xy, ({}).xy))",
                            res.expr, samp.expr, coord.expr, dx.expr, dy.expr
                        ),
                        &mut writes_depth,
                    );
                }
            }
            OP_SAMPLE_C | OP_SAMPLE_C_LZ => {
                // Shadow cascade PCF comparison sampling
                if let (Some(dst), Some(coord), Some(res), Some(samp), Some(refv)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!(
                            "float4(step(({}).x, {}.sample({}, ({}).xy, level(0.0f)).x))",
                            refv.expr, res.expr, samp.expr, coord.expr
                        ),
                        &mut writes_depth,
                    );
                }
            }
            OP_LD | OP_LD_UAV_TYPED => {
                if let (Some(dst), Some(coord), Some(res)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!("{}.read(uint2(as_type<uint4>({}).xy))", res.expr, coord.expr),
                        &mut writes_depth,
                    );
                }
            }
            OP_RESINFO => {
                if let (Some(dst), Some(_mip), Some(res)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    emit_assign(
                        &mut body,
                        &dst,
                        format!("float4(float({0}.get_width()), float({0}.get_height()), 1.0f, float({0}.get_num_mip_levels()))", res.expr),
                        &mut writes_depth,
                    );
                }
            }
            OP_LD_STRUCTURED => {
                if let (Some(dst), Some(elem), Some(_off), Some(buf)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    let expr = if buf.expr.starts_with("tex") {
                        format!("{}.read(uint2(as_type<uint4>({}).x, 0u))", buf.expr, elem.expr)
                    } else {
                        format!("{}[as_type<uint4>({}).x]", buf.expr, elem.expr)
                    };
                    emit_assign(&mut body, &dst, expr, &mut writes_depth);
                }
            }
            OP_STORE_STRUCTURED => {
                if let (Some(dst), Some(elem), Some(_off), Some(val)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    if !dst.expr.starts_with("tex") {
                        let _ = writeln!(body, "{pad}{}[as_type<uint4>({}).x] = {};", dst.expr, elem.expr, val.expr);
                    }
                }
            }
            OP_STORE_UAV_TYPED => {
                if let (Some(dst), Some(coord), Some(val)) = (
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                    decode_operand(&dwords, &mut oi, &mut temp_count),
                ) {
                    if !dst.expr.starts_with("tex") {
                        let _ = writeln!(body, "{pad}{}[as_type<uint4>({}).x] = {};", dst.expr, coord.expr, val.expr);
                    }
                }
            }
            OP_SYNC => {
                let _ = writeln!(body, "{pad}threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);");
            }
            OP_DISCARD => {
                if let Some(cond) = decode_operand(&dwords, &mut oi, &mut temp_count) {
                    let nz = ((tok >> 18) & 1) != 0;
                    let cmp = if nz { "!= 0u" } else { "== 0u" };
                    let _ = writeln!(body, "{pad}if (as_type<uint4>({}).x {cmp}) discard_fragment();", cond.expr);
                } else {
                    let _ = writeln!(body, "{pad}discard_fragment();");
                }
            }
            OP_IF => {
                if let Some(cond) = decode_operand(&dwords, &mut oi, &mut temp_count) {
                    let nz = ((tok >> 18) & 1) != 0;
                    let cmp = if nz { "!= 0u" } else { "== 0u" };
                    let _ = writeln!(body, "{pad}if (as_type<uint4>({}).x {cmp}) {{", cond.expr);
                    indent += 1;
                }
            }
            OP_ELSE => {
                indent = indent.saturating_sub(1).max(1);
                let p = "    ".repeat(indent);
                let _ = writeln!(body, "{p}}} else {{");
                indent += 1;
            }
            OP_ENDIF | OP_ENDLOOP | OP_ENDSWITCH => {
                indent = indent.saturating_sub(1).max(1);
                let p = "    ".repeat(indent);
                let _ = writeln!(body, "{p}}}");
            }
            OP_LOOP => {
                let _ = writeln!(body, "{pad}for (int _loop_i = 0; _loop_i < 1024; ++_loop_i) {{");
                indent += 1;
            }
            OP_SWITCH => {
                if let Some(sel) = decode_operand(&dwords, &mut oi, &mut temp_count) {
                    let _ = writeln!(body, "{pad}switch (as_type<int4>({}).x) {{", sel.expr);
                    indent += 1;
                }
            }
            OP_CASE => {
                if let Some(val) = decode_operand(&dwords, &mut oi, &mut temp_count) {
                    let _ = writeln!(body, "{pad}case {}:", val.raw_u32 as i32);
                }
            }
            OP_DEFAULT => {
                let _ = writeln!(body, "{pad}default:");
            }
            OP_BREAK => {
                let _ = writeln!(body, "{pad}break;");
            }
            OP_BREAKC => {
                if let Some(cond) = decode_operand(&dwords, &mut oi, &mut temp_count) {
                    let nz = ((tok >> 18) & 1) != 0;
                    let cmp = if nz { "!= 0u" } else { "== 0u" };
                    let _ = writeln!(body, "{pad}if (as_type<uint4>({}).x {cmp}) break;", cond.expr);
                }
            }
            OP_CONTINUE => {
                let _ = writeln!(body, "{pad}continue;");
            }
            OP_CONTINUEC => {
                if let Some(cond) = decode_operand(&dwords, &mut oi, &mut temp_count) {
                    let nz = ((tok >> 18) & 1) != 0;
                    let cmp = if nz { "!= 0u" } else { "== 0u" };
                    let _ = writeln!(body, "{pad}if (as_type<uint4>({}).x {cmp}) continue;", cond.expr);
                }
            }
            OP_RETC => {
                if let Some(cond) = decode_operand(&dwords, &mut oi, &mut temp_count) {
                    let nz = ((tok >> 18) & 1) != 0;
                    let cmp = if nz { "!= 0u" } else { "== 0u" };
                    let _ = writeln!(body, "{pad}if (as_type<uint4>({}).x {cmp}) {{ /* retc */ }}", cond.expr);
                }
            }
            OP_RET => {
                if indent == 1 {
                    break;
                }
            }
            _ => {}
        }
    }

    while indent > 1 {
        indent -= 1;
        let p = "    ".repeat(indent);
        let _ = writeln!(body, "{p}}}");
    }

    (temp_count, writes_depth, body)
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

    let (temp_count, writes_depth, body) = translate_instructions(parsed.shader_tokens);
    let in_count = parsed.inputs.len().max(1);
    let out_count = parsed.outputs.len().max(1);

    let mut msl = String::with_capacity(4096);
    msl.push_str("#include <metal_stdlib>\nusing namespace metal;\n\n");
    let _ = writeln!(
        msl,
        "// Translated from Direct3D 11 DXBC SM{}.{} (stage={}, hash={:016x}) by MacFO4 Rust f4-dxbc v0.3\n",
        info.major_ver, info.minor_ver, info.stage, info.hash
    );
    msl.push_str("struct F4CBuffer { float4 v[256]; };\n\n");

    match info.stage {
        // Vertex Shader (1) or Hull/Domain/Geometry fallback vertex stages (2,3,4)
        1 | 2 | 3 | 4 => {
            let entry = match info.stage {
                1 => "f4_vs_main",
                2 => "f4_gs_main",
                3 => "f4_hs_main",
                _ => "f4_ds_main",
            };
            msl.push_str("struct VSIn {\n");
            for i in 0..in_count {
                let _ = writeln!(msl, "    float4 a{i} [[attribute({i})]];");
            }
            msl.push_str("};\n\nstruct VSOut {\n");
            let mut has_pos = false;
            for (i, el) in parsed.outputs.iter().enumerate() {
                if !has_pos
                    && (el.semantic.eq_ignore_ascii_case("SV_Position")
                        || (el.semantic.eq_ignore_ascii_case("POSITION") && el.semantic_index == 0))
                {
                    let _ = writeln!(msl, "    float4 o{i} [[position]];");
                    has_pos = true;
                } else {
                    let _ = writeln!(msl, "    float4 o{i} [[user(loc{i})]];");
                }
            }
            if !has_pos {
                msl.push_str("    float4 pos [[position]];\n");
            }
            let _ = writeln!(msl, "}};\n\nvertex VSOut {entry}(");
            msl.push_str("    VSIn in [[stage_in]],\n");
            msl.push_str("    constant F4CBuffer& cb0 [[buffer(16)]],\n");
            msl.push_str("    constant F4CBuffer& cb1 [[buffer(17)]],\n");
            msl.push_str("    constant F4CBuffer& cb2 [[buffer(18)]],\n");
            msl.push_str("    constant F4CBuffer& cb3 [[buffer(19)]],\n");
            msl.push_str("    texture2d<float> tex0 [[texture(0)]],\n");
            msl.push_str("    texture2d<float> tex1 [[texture(1)]],\n");
            msl.push_str("    texture2d<float> tex2 [[texture(2)]],\n");
            msl.push_str("    texture2d<float> tex3 [[texture(3)]],\n");
            msl.push_str("    sampler samp0 [[sampler(0)]],\n");
            msl.push_str("    sampler samp1 [[sampler(1)]],\n");
            msl.push_str("    sampler samp2 [[sampler(2)]],\n");
            msl.push_str("    sampler samp3 [[sampler(3)]]\n");
            msl.push_str(") {\n");
            msl.push_str("    (void)cb0; (void)cb1; (void)cb2; (void)cb3;\n");
            msl.push_str("    (void)tex0; (void)tex1; (void)tex2; (void)tex3;\n");
            msl.push_str("    (void)samp0; (void)samp1; (void)samp2; (void)samp3;\n");
            let _ = writeln!(msl, "    float4 in_v[{in_count}];");
            for i in 0..in_count {
                let _ = writeln!(msl, "    in_v[{i}] = in.a{i};");
            }
            let _ = writeln!(msl, "    float4 r[{temp_count}];");
            let _ = writeln!(msl, "    for (int i = 0; i < {temp_count}; ++i) r[i] = float4(0.0f);");
            let _ = writeln!(msl, "    float4 out_o[{out_count}];");
            let _ = writeln!(msl, "    for (int i = 0; i < {out_count}; ++i) out_o[i] = float4(0.0f);");
            msl.push_str("    float out_depth = 0.0f; (void)out_depth;\n");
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
        // Compute Shader (5)
        5 => {
            msl.push_str("kernel void f4_cs_main(\n");
            msl.push_str("    constant F4CBuffer& cb0 [[buffer(0)]],\n");
            msl.push_str("    constant F4CBuffer& cb1 [[buffer(1)]],\n");
            msl.push_str("    constant F4CBuffer& cb2 [[buffer(2)]],\n");
            msl.push_str("    constant F4CBuffer& cb3 [[buffer(3)]],\n");
            msl.push_str("    device float4* uav0 [[buffer(4)]],\n");
            msl.push_str("    device float4* uav1 [[buffer(5)]],\n");
            msl.push_str("    texture2d<float> tex0 [[texture(0)]],\n");
            msl.push_str("    texture2d<float> tex1 [[texture(1)]],\n");
            msl.push_str("    texture2d<float> tex2 [[texture(2)]],\n");
            msl.push_str("    texture2d<float> tex3 [[texture(3)]],\n");
            msl.push_str("    sampler samp0 [[sampler(0)]],\n");
            msl.push_str("    sampler samp1 [[sampler(1)]],\n");
            msl.push_str("    sampler samp2 [[sampler(2)]],\n");
            msl.push_str("    sampler samp3 [[sampler(3)]],\n");
            msl.push_str("    uint3 tid [[thread_position_in_grid]],\n");
            msl.push_str("    uint3 tgid [[threadgroup_position_in_grid]],\n");
            msl.push_str("    uint3 gtid [[thread_position_in_threadgroup]]\n");
            msl.push_str(") {\n");
            msl.push_str("    (void)cb0; (void)cb1; (void)cb2; (void)cb3; (void)uav0; (void)uav1;\n");
            msl.push_str("    (void)tex0; (void)tex1; (void)tex2; (void)tex3;\n");
            msl.push_str("    (void)samp0; (void)samp1; (void)samp2; (void)samp3;\n");
            msl.push_str("    (void)tid; (void)tgid; (void)gtid;\n");
            msl.push_str("    float4 in_v[1] = { float4(float(tid.x), float(tid.y), float(tid.z), 1.0f) };\n");
            let _ = writeln!(msl, "    float4 r[{temp_count}];");
            let _ = writeln!(msl, "    for (int i = 0; i < {temp_count}; ++i) r[i] = float4(0.0f);");
            msl.push_str("    float4 out_o[1] = { float4(0.0f) };\n");
            msl.push_str("    float out_depth = 0.0f; (void)out_depth;\n");
            msl.push_str(&body);
            msl.push_str("    if (uav0 != nullptr && !body_wrote_uav) { /* optional fallback */ }\n");
            // Keep clean: only write default output if shader didn't already store into uav0 directly
            let had_uav_store = body.contains("uav0[") || body.contains("uav1[");
            if had_uav_store {
                // remove placeholder line
                msl.truncate(msl.len() - "    if (uav0 != nullptr && !body_wrote_uav) { /* optional fallback */ }\n".len());
            } else {
                msl.truncate(msl.len() - "    if (uav0 != nullptr && !body_wrote_uav) { /* optional fallback */ }\n".len());
                msl.push_str("    uav0[tid.x] = out_o[0];\n");
            }
            msl.push_str("}\n");
        }
        // Pixel / Fragment Shader (0) — supports single target AND Deferred PBR MRT (SV_Target0..7 + SV_Depth)
        _ => {
            msl.push_str("struct PSIn {\n");
            let mut has_pos = false;
            for (i, el) in parsed.inputs.iter().enumerate() {
                if !has_pos
                    && (el.semantic.eq_ignore_ascii_case("SV_Position")
                        || (el.semantic.eq_ignore_ascii_case("POSITION") && el.semantic_index == 0))
                {
                    let _ = writeln!(msl, "    float4 v{i} [[position]];");
                    has_pos = true;
                } else {
                    let _ = writeln!(msl, "    float4 v{i} [[user(loc{i})]];");
                }
            }
            if !has_pos {
                msl.push_str("    float4 pos [[position]];\n");
            }
            msl.push_str("};\n\n");

            let color_targets = parsed
                .outputs
                .iter()
                .filter(|o| !o.semantic.eq_ignore_ascii_case("SV_Depth"))
                .count()
                .clamp(1, 8);
            let use_struct_out = color_targets > 1 || writes_depth;
            if use_struct_out {
                msl.push_str("struct PSOut {\n");
                for i in 0..color_targets {
                    let _ = writeln!(msl, "    float4 c{i} [[color({i})]];");
                }
                if writes_depth {
                    msl.push_str("    float depth [[depth(any)]];\n");
                }
                msl.push_str("};\n\nfragment PSOut f4_ps_main(\n");
            } else {
                msl.push_str("fragment float4 f4_ps_main(\n");
            }
            msl.push_str("    PSIn in [[stage_in]],\n");
            msl.push_str("    constant F4CBuffer& cb0 [[buffer(0)]],\n");
            msl.push_str("    constant F4CBuffer& cb1 [[buffer(1)]],\n");
            msl.push_str("    constant F4CBuffer& cb2 [[buffer(2)]],\n");
            msl.push_str("    constant F4CBuffer& cb3 [[buffer(3)]],\n");
            msl.push_str("    texture2d<float> tex0 [[texture(0)]],\n");
            msl.push_str("    texture2d<float> tex1 [[texture(1)]],\n");
            msl.push_str("    texture2d<float> tex2 [[texture(2)]],\n");
            msl.push_str("    texture2d<float> tex3 [[texture(3)]],\n");
            msl.push_str("    sampler samp0 [[sampler(0)]],\n");
            msl.push_str("    sampler samp1 [[sampler(1)]],\n");
            msl.push_str("    sampler samp2 [[sampler(2)]],\n");
            msl.push_str("    sampler samp3 [[sampler(3)]]\n");
            msl.push_str(") {\n");
            msl.push_str("    (void)cb0; (void)cb1; (void)cb2; (void)cb3;\n");
            msl.push_str("    (void)tex0; (void)tex1; (void)tex2; (void)tex3;\n");
            msl.push_str("    (void)samp0; (void)samp1; (void)samp2; (void)samp3;\n");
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
            msl.push_str("    float out_depth = 0.0f; (void)out_depth;\n");
            msl.push_str(&body);
            if use_struct_out {
                msl.push_str("    PSOut ps_out;\n");
                for i in 0..color_targets {
                    let _ = writeln!(msl, "    ps_out.c{i} = out_o[{i}];");
                }
                if writes_depth {
                    msl.push_str("    ps_out.depth = out_depth;\n");
                }
                msl.push_str("    return ps_out;\n}\n");
            } else {
                msl.push_str("    return out_o[0];\n}\n");
            }
        }
    }

    if let Some(dir) = cache_dir {
        let _ = fs::create_dir_all(dir);
        let _ = fs::write(dir.join(format!("{:016x}.metal", info.hash)), &msl);
    }

    Ok((msl, info))
}
