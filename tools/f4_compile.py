#!/usr/bin/env python3
"""Parallel incremental compiler for `momusdigital/f4_decomp` -> Apple Silicon Mach-O (.o).

Compiles Fallout 4 PC 1.10.163 C++ translation units via:
  1. `clang++ --target=aarch64-pc-windows-msvc -fms-extensions -fms-compatibility
      -fms-compatibility-version=17.00 -nostdinc -nostdinc++ -isystem include/wincompat
      -I <f4_decomp>/include -S -emit-llvm`
  2. `f4_ir_retarget.retarget_ir()` (Windows ARM64 LLVM IR -> Apple Silicon macOS LLVM IR)
  3. `clang -target arm64-apple-macos14.0 -x ir -c` -> native Mach-O `.o`

Uses a SHA-256 content-addressed cache in `--cache-dir` so rebuilds only compile changed units.
"""
from __future__ import annotations
import argparse
import concurrent.futures
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import f4_ir_retarget as retarget

REPO_ROOT = Path(__file__).resolve().parents[1]
WINCOMPAT_DIR = REPO_ROOT / 'include' / 'wincompat'


# Canonical Fallout 4 PC 1.10.163 entry & boot chain addresses for BFS call-graph selection
BOOT_ROOT_ADDRESSES = (
    '0x142937014',  # __tmainCRTStartup
    '0x140d35930',  # WinMain
    '0x140d360a0',  # InitGame
    '0x140d36d50',  # Main::RunGameLoop
    '0x140d36e50',  # Main::Shutdown
    '0x141d17e10',  # BSGraphics::InitWindows
    '0x141d17460',  # BSGraphics D3D11CreateDeviceAndSwapChain / DXGI setup
    '0x141d09da0',  # BSGraphics display mode / DXGI factory
    '0x141b7cf20',  # BSResource::InitSDM
    '0x141b7d230',  # BSResource::RegisterLocation
    '0x141b80520',  # BSResource::GlobalPaths ctor
    '0x141b82500',  # BSResource::LooseFileLocation init
    '0x141b880c0',  # BSResource::Archive2 init
    '0x141b8ee70',  # BSResource::Stream init
    '0x141b42ef0',  # BSStringPool::GetBucketTable
    '0x141b43db0',  # BSStringPool::GetEntry
    '0x141b443c0',  # BSStringPool::GetEntry<wchar_t>
    '0x141b45e10',  # BSResource::FindLastSlash
    '0x141b1a360',  # Allocator::Allocate (BSStringPool / ScrapHeap)
    '0x141b1c640',  # BSSmallBlockAllocator::AllocateFromPool
    '0x141b1e410',  # AllocationContext init
    '0x141b1d380',  # BSThreadEvent::Source
    '0x140025030',  # PinnedArrayAllocatorFunctor / INISettingCollection
    '0x140550400',  # SettingCollection::ReadSettingsFromFile
    '0x140024120',  # INISettingCollection singleton
    '0x14010a0a0',  # INIPrefSettingCollection singleton
    '0x140d28ae0',  # DDQueueCollection ctor
    '0x140d2bc60',  # InitGame helper
    '0x140d2bf70',  # InitGame helper
    '0x140d2bea0',  # InitGame helper
    '0x140d267e0',  # InitGame helper
    '0x140d26570',  # InitGame helper
    '0x140d26480',  # InitGame helper
    '0x140d0c160',  # InitGame helper
    '0x140d0b230',  # InitGame helper
    '0x140d0b160',  # InitGame helper
    '0x141b0f450',  # MemoryManager::Init
    '0x141b0efd0',  # MemoryManager::Allocate
    '0x141b0f2e0',  # MemoryManager::Deallocate
)


# Core Fallout 4 1.10.163 engine subsystems seeded in full (including virtual-method vtable targets)
BOOT_SEED_RANGES = (
    (0x142936000, 0x142938fff),  # CRTStartup (__tmainCRTStartup, _onexit, security cookie, initterm)
    (0x140d20000, 0x140d4ffff),  # WinMain, InitGame, Main::RunGameLoop, Startup
    (0x141b00000, 0x141b9ffff),  # MemoryManager, BSSmallBlockAllocator, ScrapHeap, BSStringPool, BSResource
    (0x141d00000, 0x141d3ffff),  # BSGraphics::InitWindows, DXGI, D3D11CreateDeviceAndSwapChain, Renderer
    (0x140024000, 0x140027fff),  # INISettingCollection
    (0x140550000, 0x140551fff),  # SettingCollection
)


def select_boot_closure_units(all_units: list[dict], max_units: int) -> list[dict]:
    """Selects up to `max_units` translation units by seeding all core boot engine ranges
    (CRTStartup, WinMain/InitGame, MemoryManager/BSResource/BSStringPool, BSGraphics/D3D11, INI)
    so indirect vtable calls resolve natively, then expanding via BFS over the call graph."""
    addr_to_unit_idx: dict[str, int] = {}
    queue: list[int] = []
    visited: set[int] = set()

    for idx, u in enumerate(all_units):
        in_seed_range = False
        for fn in u.get('functions', []):
            a = fn.get('address', '').lower()
            if a and a not in addr_to_unit_idx:
                addr_to_unit_idx[a] = idx
            if not in_seed_range and a:
                try:
                    va = int(a, 16)
                    for lo, hi in BOOT_SEED_RANGES:
                        if lo <= va <= hi:
                            in_seed_range = True
                            break
                except ValueError:
                    pass
        if in_seed_range and idx not in visited:
            visited.add(idx)
            queue.append(idx)

    for root in BOOT_ROOT_ADDRESSES:
        ui = addr_to_unit_idx.get(root.lower())
        if ui is not None and ui not in visited:
            visited.add(ui)
            queue.append(ui)

    head = 0
    while head < len(queue) and (max_units <= 0 or len(queue) < max_units):
        cur = all_units[queue[head]]
        head += 1
        for val in cur.get('symbols', {}).values():
            addrs = val if isinstance(val, list) else [val]
            for a in addrs:
                if not isinstance(a, str):
                    continue
                ui = addr_to_unit_idx.get(a.lower())
                if ui is not None and ui not in visited:
                    visited.add(ui)
                    queue.append(ui)
                    if max_units > 0 and len(queue) >= max_units:
                        break
            if max_units > 0 and len(queue) >= max_units:
                break

    return [all_units[i] for i in queue[:max_units] if max_units > 0] if max_units > 0 else [all_units[i] for i in queue]


def load_units(
    decomp_root: Path,
    only: str | None = None,
    every: int = 1,
    limit: int = 0,
    boot_closure: int = 0,
) -> list[dict]:
    units_dir = decomp_root / 'build' / 'units'
    if not units_dir.is_dir():
        raise SystemExit(f'f4_compile: missing build/units in {decomp_root}')
    all_units: list[dict] = []
    for uf in sorted(units_dir.glob('*.json')):
        data = json.loads(uf.read_text(encoding='utf-8'))
        items = data.get('units', list(data.values())) if isinstance(data, dict) else data
        all_units.extend(items)

    if boot_closure > 0:
        return select_boot_closure_units(all_units, boot_closure)
    if only:
        all_units = [u for u in all_units if only in u.get('source', '')]
    if every > 1:
        all_units = all_units[::every]
    if limit > 0:
        all_units = all_units[:limit]
    return all_units


def unit_cache_key(src_path: Path, unit: dict, opt_level: str) -> str:
    h = hashlib.sha256()
    h.update(b'macfo4-arm64-v13-full27k\0')
    h.update(opt_level.encode())
    h.update(src_path.read_bytes())
    h.update(json.dumps(unit.get('functions', []), sort_keys=True).encode())
    return h.hexdigest()[:24]


def _compile_source_to_obj(
    src_file: Path,
    inc_dir: Path,
    decomp_root: Path,
    unit: dict,
    out_obj: Path,
    opt_level: str,
    deploy_target: str,
    is_c: bool,
):
    compiler = 'clang' if is_c else 'clang++'
    cmd = [
        compiler,
        '--target=aarch64-pc-windows-msvc',
        '-fms-extensions',
        '-fms-compatibility',
        '-fms-compatibility-version=17.00',
        '-D_WIN64', '-D_AMD64_', '-D_M_AMD64', '-D_M_X64',
        '-D_MSC_VER=1700', '-D_CRT_SECURE_NO_WARNINGS',
        '-DWIN32_LEAN_AND_MEAN', '-DNOMINMAX',
        '-D__try=if(1)', '-D__except(x)=else if(0)', '-D__finally=if(1)',
        '-nostdinc',
    ]
    if not is_c:
        cmd.extend(['-nostdinc++', '-std=c++20', '-fdelayed-template-parsing', '-frtti', '-fno-exceptions'])
    cmd.extend([
        '-isystem', str(WINCOMPAT_DIR),
        '-I', str(decomp_root / 'include'),
        '-I', str(decomp_root / 'third_party' / 'zlib'),
        '-I', str(decomp_root / 'third_party' / 'zlib-1.2.7'),
        '-I', str(inc_dir),
        '-Wno-everything',
        opt_level,
        '-S', '-emit-llvm',
        str(src_file),
    ])
    with tempfile.TemporaryDirectory(prefix='f4c_') as td:
        td_path = Path(td)
        win_ll = td_path / 'win.ll'
        mac_ll = td_path / 'mac.ll'
        import re as _re
        compile_src = src_file
        if not is_c:
            raw_txt = src_file.read_text(encoding='utf-8', errors='replace')
            mod_txt = raw_txt
            if any('?A0x' in fn.get('symbol', '') for fn in unit.get('functions', [])):
                # Give anonymous namespaces external linkage so Clang -O2 never dead-code-eliminates
                # exported `?A0x` f4_decomp functions (e.g. DDQueueCollection, FindLastSlash, GetBucketTable)!
                mod_txt = _re.sub(
                    r'(?m)^(\s*)namespace(\s*\{)',
                    r'\1namespace __f4_anon_compat_ {} using namespace __f4_anon_compat_; namespace __f4_anon_compat_\2',
                    mod_txt,
                )
            if 'class BSShadowLight' in mod_txt and 'virtual void SetShadowMapCount(' in mod_txt and 'slot 11' not in mod_txt and 'vpad' not in mod_txt:
                # In Fallout4.exe 1.10.163, BSShadowLight::SetShadowMapCount is PE vtable slot 11 (+0x58).
                # Some f4_decomp staging units omit slots 4..10 (relying on MSVC ctor devirtualization);
                # pad those 7 slots so Clang virtual dispatch hits real slot 11 (0x1428c9460)!
                if 'BSShadowLight::SetShadowMapCount(' not in mod_txt:
                    mod_txt = mod_txt.replace(
                        'virtual void SetShadowMapCount(',
                        'virtual void _f4_vpad4(); virtual void _f4_vpad5(); virtual void _f4_vpad6(); '
                        'virtual void _f4_vpad7(); virtual void _f4_vpad8(); virtual void _f4_vpad9(); '
                        'virtual void _f4_vpad10(); virtual void SetShadowMapCount(',
                        1,
                    )
            if mod_txt != raw_txt:
                compile_src = td_path / ('anon_' + src_file.name)
                compile_src.write_text(mod_txt, encoding='utf-8')
        run_cmd = cmd[:-1] + [str(compile_src), '-o', str(win_ll)]
        res = subprocess.run(run_cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        if res.returncode != 0 and not is_c:
            stderr_txt = res.stderr or ''
            need_anon = 'because its type does not have linkage' in stderr_txt
            conflicting_externs = list(dict.fromkeys(
                _re.findall(r"conflicting types for '([A-Za-z_]\w*)'", stderr_txt)
            ))
            need_global_spec = (
                'must occur at global scope' in stderr_txt
                or "cannot be declared inside a namespace" in stderr_txt
            )
            need_deleted_dtor = (
                'cannot override a non-deleted function' in stderr_txt
                or "no suitable member 'operator delete'" in stderr_txt
            )
            need_enum_fixed = 'enumeration previously declared with fixed underlying type' in stderr_txt
            need_dep_template = 'reference to non-static member function must be called' in stderr_txt
            need_tmpl_spec = "template specialization requires 'template<>'" in stderr_txt
            rvalue_types = list(dict.fromkeys(
                _re.findall(r"non-const lvalue reference to type '([^']+)' cannot bind to a temporary", stderr_txt)
            ))
            temp_param_names = list(dict.fromkeys(
                _re.findall(r"passing argument to parameter '([A-Za-z_]\w*)' here", stderr_txt)
            )) if 'cannot bind to a temporary' in stderr_txt else []
            lvalue_fn_names = list(dict.fromkeys(
                _re.findall(r"no matching member function for call to '([A-Za-z_]\w*)'", stderr_txt)
            )) if 'expects an lvalue for' in stderr_txt else []
            missing_tmpls = list(dict.fromkeys(
                _re.findall(r"no template named '([A-Za-z_][A-Za-z0-9_]*)'", stderr_txt)
            ))
            if need_anon or conflicting_externs or missing_tmpls or need_global_spec or need_deleted_dtor or need_enum_fixed or need_dep_template or need_tmpl_spec or rvalue_types or temp_param_names or lvalue_fn_names:
                orig_src = compile_src.read_text(encoding='utf-8', errors='replace')
                patched_src = orig_src
                if conflicting_externs:
                    # Unify local `f4m_*::struct _RTL_CRITICAL_SECTION` / `_SYSTEM_INFO` copies with global
                    # `<windows.h>` types, and strip duplicate (possibly multi-line) `extern "C"` Win32 decls.
                    patched_src = _re.sub(
                        r'typedef\s+struct\s+_RTL_CRITICAL_SECTION\s*\{[^}]*\}\s*CRITICAL_SECTION\s*;',
                        'using ::_RTL_CRITICAL_SECTION; using ::CRITICAL_SECTION;',
                        patched_src,
                    )
                    patched_src = _re.sub(
                        r'struct\s+_SYSTEM_INFO\s*\{[^}]*\}\s*;',
                        'using ::_SYSTEM_INFO;',
                        patched_src,
                    )
                    for cfn in conflicting_externs:
                        esc_cfn = _re.escape(cfn)
                        if cfn == 'TlsGetValue':
                            patched_src = _re.sub(
                                r'(?m)^[ \t]*(?:extern\s+"C"\s*)?(?:__declspec\(dllimport\)\s*)?(?:uint64_t|int64_t|uintptr_t)\s+(?:__stdcall\s+|_stdcall\s+)?TlsGetValue\s*\([^;=]*\)\s*;',
                                'static inline uint64_t TlsGetValue(uint32_t _f4_tls_idx) { return (uint64_t)(uintptr_t)::TlsGetValue(_f4_tls_idx); }',
                                patched_src,
                            )
                        patched_src = _re.sub(
                            rf'(?m)^[ \t]*(?:extern(?:\s+"C")?\s+|__declspec\(dllimport\)\s+)[^\n;={{}}]*\b{esc_cfn}\s*\([^;=]*\)\s*;',
                            '/* [MacFO4 compat: declared by wincompat] */',
                            patched_src,
                        )
                        patched_src = _re.sub(
                            rf'(?m)^[ \t]*(?:void|int|unsigned|long|short|char|bool|uint\d+_t|int\d+_t|size_t|BOOL|DWORD|LONG|HANDLE|HMODULE|HWND|LPVOID|HRESULT|LSTATUS)\s*\*?\s*(?:__stdcall\s+|_stdcall\s+|__cdecl\s+|WINAPI\s+)?\b{esc_cfn}\s*\([^;=]*\)\s*;',
                            '/* [MacFO4 compat: declared by wincompat] */',
                            patched_src,
                        )
                if need_anon:
                    patched_src = _re.sub(
                        r'(?m)^(\s*)namespace(\s*\{)',
                        r'\1namespace __f4_anon_compat_ {} using namespace __f4_anon_compat_; namespace __f4_anon_compat_\2',
                        patched_src,
                    )
                if missing_tmpls:
                    # Insert forward decl BEFORE the enclosing `template<` declaration (never inside parameter list!)
                    src_lines = patched_src.splitlines()
                    for tmpl in missing_tmpls:
                        for idx, ln in enumerate(src_lines):
                            if _re.search(rf'\b{tmpl}\s*<', ln):
                                ins = idx
                                while ins > 0 and not _re.match(r'^\s*template\s*<', src_lines[ins]):
                                    ins -= 1
                                src_lines.insert(ins, f'template <class...> class {tmpl};')
                                break
                    patched_src = '\n'.join(src_lines) + '\n'
                if need_global_spec and 'namespace f4m_' in patched_src:
                    # Unwrap single-block f4m_<hex> namespace so MSVC nested explicit template
                    # specializations occur at global scope (match real namespace headers, not `} // namespace f4m_` comments).
                    ns_matches = list(_re.finditer(r'(?m)^[ \t]*namespace\s+f4m_[0-9a-fA-F]+\s*\{', patched_src))
                    if len(ns_matches) == 1:
                        m_ns = ns_matches[0]
                        m_close = _re.search(r'(?m)^\}[ \t]*//[ \t]*namespace\s+f4m_[0-9a-fA-F]+', patched_src[m_ns.end():])
                        close_idx = (m_ns.end() + m_close.start()) if m_close else patched_src.rfind('}')
                        if close_idx > m_ns.end():
                            patched_src = (
                                patched_src[:m_ns.start()]
                                + patched_src[m_ns.end():close_idx]
                                + patched_src[close_idx + 1:]
                            )
                if need_deleted_dtor:
                    # Under MSVC 2012, defining placement `operator delete(void*, ...)` did not
                    # delete an inherited virtual destructor; restore 1-arg `operator delete(void*)`.
                    patched_src = _re.sub(
                        r'((?:static\s+)?void\s+operator\s+delete\s*\(\s*void\s*\*\s*[A-Za-z_0-9]*\s*,[^)]*\)\s*(?:\{[^}]*\}|;))',
                        r'\1\n    static void operator delete(void*) {}',
                        patched_src,
                    )
                if need_enum_fixed:
                    patched_src = _re.sub(r'(?m)^(\s*enum\s+[A-Za-z_]\w*)\s*\{', r'\1 : int {', patched_src)
                if need_dep_template:
                    # MSVC 2012 allowed calling dependent member function templates without `.template`.
                    patched_src = _re.sub(
                        r'(\.[A-Za-z_]\w*)\.(?!template\b)([A-Za-z_]\w*<[0-9A-Za-z_:, ]+>\s*\()',
                        r'\1.template \2',
                        patched_src,
                    )
                if need_tmpl_spec:
                    # MSVC 2012 allowed explicit member/ctor specializations without leading `template<>`.
                    patched_src = _re.sub(
                        r'(?m)^([ \t]*)(?!template\b)((?:[\w:<>\*& ,]+\s+)?(?:[A-Za-z_]\w*::)*[A-Za-z_]\w*<[^;\n{}]+>::~?[A-Za-z_]\w*\s*\()',
                        r'\1template<> \2',
                        patched_src,
                    )
                if temp_param_names:
                    # MSVC 2012 allowed binding temporaries to non-const lvalue references even when
                    # the body mutates the parameter; add a sibling `T&&` forwarding overload that
                    # delegates straight to the original `T&` ABI method!
                    for pname in temp_param_names:
                        esc_p = _re.escape(pname)
                        def _add_param_rval_overload(m):
                            indent, ret_t, fname, params = m.group(1), m.group(2).strip(), m.group(3), m.group(4)
                            new_params = _re.sub(rf'(&)(\s*{esc_p}\b)', r'&&\2', params, count=1)
                            if new_params == params:
                                return m.group(0)
                            # Extract parameter names for forwarding call
                            arg_names = []
                            for seg in params.split(','):
                                seg = seg.split('=')[0].strip()
                                nm_m = _re.search(r'([A-Za-z_]\w*)\s*$', seg)
                                if nm_m:
                                    arg_names.append(nm_m.group(1))
                            base_ret = _re.sub(r'\b(static|inline|__forceinline|virtual)\b', '', ret_t).strip()
                            ret_kw = '' if base_ret == 'void' else 'return '
                            fwd = f"{indent}{ret_t} {fname}({new_params}) {{ {ret_kw}{fname}({', '.join(arg_names)}); }}"
                            return fwd + '\n' + m.group(0)
                        patched_src = _re.sub(
                            rf'(?m)^([ \t]*)([\w:<>\*& ]+?)\s+([A-Za-z_]\w*)\s*\(([^()\n]*&\s*{esc_p}\b[^()\n]*)\)\s*(?:const\s*)?\{{',
                            _add_param_rval_overload,
                            patched_src,
                        )
                if lvalue_fn_names:
                    for fn_nm in lvalue_fn_names:
                        esc_fn = _re.escape(fn_nm)
                        patched_src = _re.sub(
                            rf'(?m)^([ \t]*)(template\s*<[^>\n]+>\s*\n[ \t]*)?([\w:<>\*& ]+?)\s+{esc_fn}\s*\(([^()\n]*&[^()\n]*)\)(\s*(?:const)?)\s*\{{',
                            lambda m: (
                                f"{m.group(1)}{m.group(2) or ''}{m.group(3).strip()} {fn_nm}("
                                + _re.sub(r'([A-Za-z_][\w:<>]*\s*)&(\s*[A-Za-z_]\w*)', r'\1&&\2', m.group(4))
                                + f"){m.group(5) or ''} {{ "
                                + ('' if _re.sub(r'\b(static|inline|__forceinline|virtual)\b', '', m.group(3)).strip() == 'void' else 'return ')
                                + f"{fn_nm}("
                                + ', '.join(_re.search(r'([A-Za-z_]\w*)\s*$', s.split('=')[0].strip()).group(1) for s in m.group(4).split(',') if _re.search(r'([A-Za-z_]\w*)\s*$', s.split('=')[0].strip()))
                                + "); }\n" + m.group(0)
                            ),
                            patched_src,
                        )
                if rvalue_types:
                    # Under MSVC 2012 (`/Zc:referenceBinding-`), temporaries bind to non-const lvalue refs.
                    # Add an inline `T&&` forwarding overload that delegates directly to the `T&` ABI method.
                    for rtype in rvalue_types:
                        esc_t = _re.escape(rtype)
                        def _add_rval_overload(m):
                            indent, ret_t, name, arg = m.group(1), m.group(2).strip(), m.group(3), m.group(4)
                            base_ret = _re.sub(r'\b(static|inline|__forceinline|virtual)\b', '', ret_t).strip()
                            call_prefix = '' if base_ret == 'void' else 'return '
                            return f'{m.group(0)}\n{indent}inline {ret_t} {name}({rtype}&& {arg}) {{ {call_prefix}{name}({arg}); }}'
                        patched_src = _re.sub(
                            rf'(?m)^([ \t]*)([\w:<>\*& ]+?)\s+([A-Za-z_]\w*)\s*\(\s*{esc_t}\s*&\s*([A-Za-z_]\w*)\s*\)\s*;',
                            _add_rval_overload,
                            patched_src,
                        )
                if patched_src != orig_src:
                    patched_cpp = td_path / src_file.name
                    patched_cpp.write_text(patched_src, encoding='utf-8')
                    retry_cmd = cmd[:-1] + [str(patched_cpp), '-o', str(win_ll)]
                    res = subprocess.run(retry_cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        if res.returncode != 0:
            err = (res.stderr or res.stdout).strip().splitlines()[:6]
            return ('failed', '\n'.join(err), [])
        ir_text = win_ll.read_text(encoding='utf-8', errors='replace')
        mac_text, exports = retarget.retarget_ir(ir_text, unit)
        mac_ll.write_text(mac_text, encoding='utf-8')
        res2 = retarget.compile_ir_to_macho(mac_ll, out_obj, opt_level=opt_level, deploy_target=deploy_target)
        if res2.returncode != 0:
            err = (res2.stderr or res2.stdout).strip().splitlines()[:6]
            out_obj.unlink(missing_ok=True)
            return ('ir_failed', '\n'.join(err), [])
        return ('ok', '', exports)


def _split_staging_blocks(text: str) -> tuple[str, list[str]]:
    import re as _re
    parts = _re.split(r'(?m)^(?=// @f4 0x[0-9a-fA-F]+)', text)
    if len(parts) <= 2:
        return ('', [])
    return (parts[0], [p for p in parts[1:] if p.strip()])


def compile_one_unit(args_tuple):
    unit, decomp_root, cache_dir, opt_level, deploy_target = args_tuple
    rel = unit.get('source', '')
    src_path = decomp_root / rel
    if not src_path.is_file():
        return (rel, 'missing', f'source not found: {src_path}', None, [])

    key = unit_cache_key(src_path, unit, opt_level)
    obj_path = cache_dir / 'obj' / f'{key}.o'
    meta_path = cache_dir / 'obj' / f'{key}.json'
    if obj_path.is_file() and meta_path.is_file():
        meta = json.loads(meta_path.read_text(encoding='utf-8'))
        return (rel, 'cached', '', str(obj_path), meta.get('exports', []))

    obj_path.parent.mkdir(parents=True, exist_ok=True)
    is_c = src_path.suffix.lower() == '.c'
    st, err, exports = _compile_source_to_obj(
        src_path, src_path.parent, decomp_root, unit, obj_path, opt_level, deploy_target, is_c
    )
    if st == 'ok':
        meta_path.write_text(json.dumps({'source': rel, 'exports': exports}), encoding='utf-8')
        return (rel, 'built', '', str(obj_path), exports)

    # Staging files (f4blk_*.cpp) group multiple independent f4m_<addr> namespaces in one file;
    # if cross-namespace extern "C" signatures differ under Clang, compile each block cleanly
    # and combine them with `ld -r` into one Mach-O relocatable object.
    if not is_c and 'f4staging' in rel:
        preamble, blocks = _split_staging_blocks(src_path.read_text(encoding='utf-8', errors='replace'))
        if blocks:
            with tempfile.TemporaryDirectory(prefix='f4split_') as sd:
                sd_path = Path(sd)
                sub_objs: list[str] = []
                all_exports: list[tuple[str, str]] = []
                for idx, blk in enumerate(blocks):
                    b_cpp = sd_path / f'blk_{idx}.cpp'
                    b_obj = sd_path / f'blk_{idx}.o'
                    b_cpp.write_text(preamble + '\n' + blk, encoding='utf-8')
                    bst, _, bexp = _compile_source_to_obj(
                        b_cpp, src_path.parent, decomp_root, unit, b_obj, opt_level, deploy_target, False
                    )
                    if bst == 'ok' and b_obj.is_file():
                        sub_objs.append(str(b_obj))
                        all_exports.extend(bexp)
                if sub_objs:
                    if len(sub_objs) == 1:
                        Path(sub_objs[0]).replace(obj_path)
                    else:
                        ld = subprocess.run(
                            ['ld', '-r', '-arch', 'arm64', '-o', str(obj_path)] + sub_objs,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                        )
                        if ld.returncode != 0:
                            obj_path.unlink(missing_ok=True)
                            return (rel, 'ld_failed', ld.stderr.strip()[:300], None, [])
                    # Deduplicate exports by address
                    dedup = list(dict(all_exports).items())
                    meta_path.write_text(json.dumps({'source': rel, 'exports': dedup}), encoding='utf-8')
                    return (rel, 'built', '', str(obj_path), dedup)

    return (rel, st, err, None, [])


def main():
    ap = argparse.ArgumentParser(description='Compile f4_decomp C++ units natively to Apple Silicon Mach-O')
    ap.add_argument('--decomp', type=Path, required=True, help='Path to momusdigital/f4_decomp checkout')
    ap.add_argument('--cache-dir', type=Path, required=True, help='Incremental object cache directory')
    ap.add_argument('--manifest-out', type=Path, help='Output JSON manifest of compiled objects and exports')
    ap.add_argument('--only', default=None, help='Substring filter on source paths')
    ap.add_argument('--every', type=int, default=1, help='Compile every Kth unit')
    ap.add_argument('--limit', type=int, default=0, help='Maximum number of units to compile')
    ap.add_argument('--boot-closure', type=int, default=0,
                    help='Select up to N units via BFS call-graph closure from __tmainCRTStartup/WinMain/InitGame/InitWindows')
    ap.add_argument('--jobs', type=int, default=max(1, (os.cpu_count() or 4)), help='Parallel compiler jobs')
    ap.add_argument('--opt', default='-O2')
    ap.add_argument('--deploy-target', default='14.0')
    args = ap.parse_args()

    units = load_units(
        args.decomp,
        only=args.only,
        every=args.every,
        limit=args.limit,
        boot_closure=args.boot_closure,
    )
    if not units:
        raise SystemExit('f4_compile: no matching units selected')

    args.cache_dir.mkdir(parents=True, exist_ok=True)
    gui_mode = os.environ.get('MACFO4_GUI') == '1'
    t0 = time.monotonic()

    tasks = [(u, args.decomp, args.cache_dir, args.opt, args.deploy_target) for u in units]
    built = cached = failed = 0
    objects: list[str] = []
    exports: dict[str, str] = {}
    failures: list[dict] = []

    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as ex:
        futs = [ex.submit(compile_one_unit, t) for t in tasks]
        total = len(futs)
        done = 0
        last_pct = -1
        for fut in concurrent.futures.as_completed(futs):
            rel, status, err, obj, exps = fut.result()
            done += 1
            if status == 'built':
                built += 1
                objects.append(obj)
                for addr, sym in exps:
                    exports[addr] = sym
            elif status == 'cached':
                cached += 1
                objects.append(obj)
                for addr, sym in exps:
                    exports[addr] = sym
            else:
                failed += 1
                failures.append({'source': rel, 'status': status, 'error': err})
            pct = (done * 100) // total
            if gui_mode and pct != last_pct:
                last_pct = pct
                print(f'@@PROGRESS {pct}', flush=True)
            elif not gui_mode and total >= 500 and (done % 1000 == 0 or done == total):
                dt = max(0.01, time.monotonic() - t0)
                rate_u = done / dt
                eta = (total - done) / max(0.1, rate_u)
                print(
                    f'  [{done}/{total}] {built+cached} ok ({failed} fail), '
                    f'{len(exports)} ARM64 fns | {rate_u:.1f} units/s | ETA {eta:.0f}s',
                    flush=True,
                )

    elapsed = time.monotonic() - t0
    ok = built + cached
    rate = (ok * 100.0 / len(units)) if units else 0.0
    summary = {
        'total_units': len(units),
        'compiled': built,
        'cached': cached,
        'failed': failed,
        'success_rate_pct': round(rate, 2),
        'exported_functions': len(exports),
        'elapsed_sec': round(elapsed, 2),
        'objects': sorted(objects),
        'exports': exports,
        'sample_failures': failures[:20],
    }
    if args.manifest_out:
        args.manifest_out.parent.mkdir(parents=True, exist_ok=True)
        args.manifest_out.write_text(json.dumps(summary, indent=2), encoding='utf-8')

    print(
        f'f4_compile: {ok}/{len(units)} units succeeded ({rate:.1f}% — '
        f'{built} built, {cached} cached, {failed} failed), '
        f'{len(exports)} ARM64 functions exported in {elapsed:.2f}s'
    )
    if failures and ok == 0:
        for f in failures[:5]:
            sys.stderr.write(f"  FAIL {f['source']} ({f['status']}): {f['error']}\n")
        sys.exit(1)


if __name__ == '__main__':
    main()
