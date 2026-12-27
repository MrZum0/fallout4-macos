#!/usr/bin/env python3
"""LLVM IR retargeter: converts Clang `aarch64-pc-windows-msvc` LLVM IR (.ll)
compiled from `momusdigital/f4_decomp` into Apple Silicon `arm64-apple-macos14.0`
Mach-O object files (.o) while preserving exact MSVC LLP64 struct layout and vtable ABI.

Key transformations:
1. Rewrites module `target triple` and `target datalayout` to `arm64-apple-macos14.0`.
2. Strips Windows COFF-only IR attributes (`dllimport`, `dllexport`, `comdat(...)`,
   `dso_local` on extern declarations, `win64cc` / `x86_stdcallcc`, SEH personality).
3. Maps MSVC decorated function definitions & data/import symbols to canonical
   address-bound Mach-O link names (`f4fn_<addr>`, `f4dat_<addr>`, `f4_shim_<name>`)
   using the exact address tables from `f4_decomp/build/units/*.json`.
4. Invokes Apple Clang (`clang -target arm64-apple-macos14.0 -x ir -c`) to emit
   native Apple Silicon ARM64 Mach-O machine code.
"""
from __future__ import annotations
import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

MACOS_TRIPLE = 'arm64-apple-macos14.0'
MACOS_DATALAYOUT = 'e-m:o-i64:64-i128:128-n32:64-S128'

RE_TRIPLE = re.compile(r'^target triple = "[^"]*"', re.M)
RE_DATALAYOUT = re.compile(r'^target datalayout = "[^"]*"', re.M)
RE_COMDAT_DEF = re.compile(r'^\$[^\s=]+\s*=\s*comdat\s+\w+.*$', re.M)
RE_COMDAT_USE = re.compile(r'(?:,\s*|\s+)comdat(?:\([^)]*\))?')
RE_DLLSTORAGE = re.compile(r'\b(?:dllimport|dllexport)\s+')
RE_DSO_LOCAL_DECL = re.compile(r'^((?:declare|@[^\s=]+\s*=\s*external(?:\s+thread_local)?)\s+)dso_local\s+', re.M)
RE_PERSONALITY = re.compile(r'\s+personality\s+ptr\s+@__CxxFrameHandler3')
RE_INVOKE_CLEANUP = re.compile(r'\b(?:x86_stdcallcc|x86_fastcallcc|x86_thiscallcc|win64cc)\s+')
RE_WIN_FLAGS = re.compile(r'^!llvm\.linker\.options\s*=.*$', re.M)
RE_DEFINED_FN = re.compile(r'^define\b[^@]*@("[^"]+"|[^\s(]+)\s*\(', re.M)
RE_SYM_OR_CSTR = re.compile(r'c"(?:[^"\\]|\\.)*"|@("[^"]+"|[A-Za-z0-9_$.?@]+)')

# Windows CRT/Win32 imports routed to our native macOS shim layer
SHIM_PREFIX_FUNCS = {
    'Sleep', 'GetLastError', 'SetLastError', 'GetCurrentThreadId', 'GetCurrentThread',
    'GetCurrentProcess', 'GetCurrentProcessId', 'GetTickCount', 'GetTickCount64',
    'QueryPerformanceCounter', 'QueryPerformanceFrequency',
    'InitializeCriticalSection', 'InitializeCriticalSectionAndSpinCount',
    'EnterCriticalSection', 'TryEnterCriticalSection', 'LeaveCriticalSection',
    'DeleteCriticalSection', 'TlsAlloc', 'TlsGetValue', 'TlsSetValue', 'TlsFree',
    'CreateEventA', 'SetEvent', 'ResetEvent', 'CreateSemaphoreA', 'ReleaseSemaphore',
    'CreateMutexA', 'ReleaseMutex', 'WaitForSingleObject', 'WaitForSingleObjectEx',
    'WaitForMultipleObjects', 'CloseHandle', 'VirtualAlloc', 'VirtualFree', 'VirtualProtect',
    'CreateFileA', 'CreateFileW', 'ReadFile', 'WriteFile', 'DeleteFileA', 'CreateDirectoryA',
    'FindFirstFileA', 'FindNextFileA', 'FindClose', 'LoadLibraryA', 'GetProcAddress',
    'FreeLibrary', 'OutputDebugStringA', 'MultiByteToWideChar', 'WideCharToMultiByte',
    'GetSystemInfo', 'GlobalMemoryStatusEx', 'CreateThread', 'SetThreadPriority',
    'TerminateThread', 'LocalAlloc', 'LocalFree', 'lstrlenA',
    'PeekMessageA', 'TranslateMessage', 'DispatchMessageA', 'ShowCursor',
    'GetCursorPos', 'SetCursorPos', 'ClipCursor', 'GetClipCursor', 'SetFocus',
    'GetCurrentDirectoryA', 'GetCurrentDirectoryW',
    'CoInitializeEx', 'CoUninitialize', 'CoCreateInstance',
    'D3D11CreateDevice', 'D3D11CreateDeviceAndSwapChain',
    'CreateDXGIFactory', 'CreateDXGIFactory1',
    'SteamAPI_Init', 'SteamAPI_Shutdown', 'SteamAPI_RunCallbacks',
    'SteamAPI_RegisterCallback', 'SteamAPI_UnregisterCallback',
    'SteamAPI_RegisterCallResult', 'SteamAPI_UnregisterCallResult',
    'SteamUser', 'SteamFriends', 'SteamUserStats', 'SteamApps', 'SteamUtils',
    'BinkOpen', 'BinkClose', 'BinkDoFrame', 'BinkNextFrame', 'BinkWait',
    'BinkCopyToBufferRect', 'BinkPause', 'BinkShouldSkip', 'BinkSetSoundTrack',
    'BinkSetVolume', 'BinkOpenDirectSound', 'BinkSetSoundSystem',
    'X3DAudioInitialize', 'X3DAudioCalculate',
    'GFSDK_SSAO_CreateContext_D3D11',
    'memcpy_s', 'memmove_s', 'strcpy_s', 'strncpy_s', 'strcat_s', 'strtok_s',
    '_stricmp', '_strnicmp', '_strlwr_s', '_strupr_s', '_wassert', '_errno',
    '_finite', '_isnan', '_aligned_malloc', '_aligned_free', '_splitpath_s',
    '_Xtime_get_ticks', '_access',
    'RaiseException', '_CxxThrowException', '__CxxFrameHandler3', '__C_specific_handler',
    'RtlLookupFunctionEntry', 'RtlVirtualUnwind', 'RtlUnwindEx', 'SetUnhandledExceptionFilter',
    '_Xbad_function_call', '_Xlength_error', '_Xout_of_range',
    '_Xinvalid_argument', '_Xoverflow_error', '_Xruntime_error',
}

MANGLED_SHIM_MAP = {
    '?_Xbad_function_call@std@@YAXXZ': 'f4_shim__Xbad_function_call',
    '?_Xlength_error@std@@YAXPEBD@Z': 'f4_shim__Xlength_error',
    '?_Xout_of_range@std@@YAXPEBD@Z': 'f4_shim__Xout_of_range',
    '?_Xinvalid_argument@std@@YAXPEBD@Z': 'f4_shim__Xinvalid_argument',
    '?_Xoverflow_error@std@@YAXPEBD@Z': 'f4_shim__Xoverflow_error',
    '?_Xruntime_error@std@@YAXPEBD@Z': 'f4_shim__Xruntime_error',
}


def strip_quotes(sym: str) -> str:
    if len(sym) >= 2 and sym[0] == '"' and sym[-1] == '"':
        return sym[1:-1]
    return sym


def sanitize_macho_ident(name: str) -> str:
    return re.sub(r'[^A-Za-z0-9_]', '_', name)


def build_symbol_rewrite_map(unit: dict) -> tuple[dict[str, str], list[tuple[str, str]]]:
    """Maps MSVC mangled names in a unit to address-bound Mach-O symbols.

    Returns (rewrite_map, exported_funcs[(hex_addr, macho_sym)]).
    """
    rewrite: dict[str, str] = {}
    exported: list[tuple[str, str]] = []

    for fn in unit.get('functions', []):
        addr = fn['address'].lower().removeprefix('0x')
        sym = fn['symbol']
        target = f'f4fn_{addr}'
        rewrite[sym] = target
        exported.append((f'0x{addr}', target))

    for sym, addr_val in unit.get('symbols', {}).items():
        if sym in rewrite:
            continue
        if isinstance(addr_val, list):
            addr_val = addr_val[0] if addr_val else ''
        if not isinstance(addr_val, str) or not addr_val:
            continue
        addr = addr_val.lower().removeprefix('0x')
        if sym.startswith('__imp_'):
            base = sym[6:]
            if base in SHIM_PREFIX_FUNCS:
                rewrite[sym] = f'f4_shim_{base}'
                rewrite[base] = f'f4_shim_{base}'
            else:
                rewrite[sym] = f'f4imp_{addr}'
        elif sym.startswith('?DAT_') or sym.startswith('DAT_'):
            rewrite[sym] = f'f4dat_{addr}'
        elif sym.startswith('?FUN_') or sym.startswith('FUN_'):
            rewrite[sym] = f'f4fn_{addr}'
        else:
            # Cross-unit C++ symbol or vtable/data reference bound by original address
            rewrite[sym] = f'f4sym_{addr}'

    return rewrite, exported


def retarget_ir(ll_text: str, unit: dict | None = None) -> tuple[str, list[tuple[str, str]]]:
    """Transforms Windows ARM64 MSVC LLVM IR text into Apple Silicon macOS LLVM IR."""
    text = RE_TRIPLE.sub(f'target triple = "{MACOS_TRIPLE}"', ll_text)
    text = RE_DATALAYOUT.sub(f'target datalayout = "{MACOS_DATALAYOUT}"', text)
    text = RE_COMDAT_DEF.sub('', text)
    text = RE_COMDAT_USE.sub('', text)
    text = RE_DLLSTORAGE.sub('', text)
    text = RE_DSO_LOCAL_DECL.sub(r'\1', text)
    text = RE_PERSONALITY.sub('', text)
    text = RE_INVOKE_CLEANUP.sub('', text)
    text = RE_WIN_FLAGS.sub('', text)

    # Also ensure every unmapped direct Win32/CRT shim call routes to f4_shim_<name>
    rewrite: dict[str, str] = {}
    exported: list[tuple[str, str]] = []
    if unit is not None:
        rewrite, exported = build_symbol_rewrite_map(unit)

    # Collect actually-defined functions in this IR module so we know which exported ones exist
    defined_raw = {strip_quotes(m.group(1)) for m in RE_DEFINED_FN.finditer(text)}

    # Rewrite quoted/unquoted MSVC symbols while preserving c"..." string literals verbatim
    def repl_sym(match: re.Match) -> str:
        raw_tok = match.group(1)
        if raw_tok is None:
            return match.group(0)
        clean = strip_quotes(raw_tok)
        if clean.startswith('llvm.') or clean.startswith('f4_'):
            return match.group(0)
        if clean in rewrite:
            return '@' + rewrite[clean]
        if clean in MANGLED_SHIM_MAP:
            return '@' + MANGLED_SHIM_MAP[clean]
        if clean in SHIM_PREFIX_FUNCS:
            return '@f4_shim_' + clean
        # Strip leading MSVC C++ mangling '?' if not in rewrite map so Mach-O assembler accepts it
        if clean.startswith('?') or '@' in clean:
            m_fun = re.search(r'(?:^|\?)FUN_(1[0-9a-fA-F]{8})@', clean)
            if m_fun:
                return '@f4fn_' + m_fun.group(1).lower()
            m_dat = re.search(r'(?:^|\?)DAT_(1[0-9a-fA-F]{8})@', clean)
            if m_dat:
                return '@f4dat_' + m_dat.group(1).lower()
            return '@f4mangled_' + sanitize_macho_ident(clean)[:120]
        return match.group(0)

    text = RE_SYM_OR_CSTR.sub(repl_sym, text)

    # Deduplicate external global & function declarations created when multiple f4m_<addr>
    # namespaces inside one staging TU reference the same address-bound f4dat_*/f4fn_* symbol.
    defined_syms: set[str] = set()
    for line in text.splitlines():
        m_fn = re.match(r'^define\b[^@]*@([A-Za-z0-9_$.]+)\s*\(', line)
        if m_fn:
            defined_syms.add(m_fn.group(1))
            continue
        m_g = re.match(r'^@([A-Za-z0-9_$.]+)\s*=\s*(.+)$', line)
        if m_g and not m_g.group(2).lstrip().startswith('external'):
            defined_syms.add(m_g.group(1))

    seen_ext_globals: set[str] = set()
    seen_def_globals: set[str] = set()
    seen_declares: set[str] = set()
    out_lines: list[str] = []
    for line in text.splitlines():
        m_glob = re.match(r'^@([A-Za-z0-9_$.]+)\s*=\s*external\b', line)
        if m_glob:
            name = m_glob.group(1)
            if name in defined_syms or name in seen_ext_globals:
                continue
            seen_ext_globals.add(name)
        else:
            m_defg = re.match(r'^@([A-Za-z0-9_$.]+)\s*=\s*(.+)$', line)
            if m_defg:
                name = m_defg.group(1)
                rhs = m_defg.group(2)
                if name in seen_def_globals:
                    continue
                seen_def_globals.add(name)
                # Ensure non-exported vtable/RTTI/helper globals & aliases emitted per-block
                # never collide as duplicate strong symbols across split blocks or TUs.
                if not name.startswith('f4fn_') and not rhs.lstrip().startswith(('internal ', 'private ', 'linkonce_odr ', 'weak_odr ', 'weak ', 'common ')):
                    if ' alias ' in rhs:
                        line = f'@{name} = internal {rhs}'
                    elif rhs.lstrip().startswith(('dso_local ', 'unnamed_addr ', 'local_unnamed_addr ', 'constant ', 'global ')):
                        line = f'@{name} = linkonce_odr {rhs}'
            else:
                m_decl = re.match(r'^declare\b[^@]*@([A-Za-z0-9_$.]+)\s*\(', line)
                if m_decl:
                    name = m_decl.group(1)
                    if name in defined_syms or name in seen_declares:
                        continue
                    seen_declares.add(name)
                else:
                    m_deffn = re.match(r'^define\s+(?!internal\b|private\b|linkonce_odr\b|weak_odr\b)(.+?)@([A-Za-z0-9_$.]+)\s*\(', line)
                    if m_deffn and not m_deffn.group(2).startswith('f4fn_'):
                        line = 'define linkonce_odr ' + line[len('define '):]
        out_lines.append(line)

    # Ensure @__ImageBase and any referenced f4dat_*/f4imp_*/f4sym_* globals are declared
    text = '\n'.join(out_lines) + '\n'
    missing_ext: list[str] = []
    if '@__ImageBase' in text and '__ImageBase' not in defined_syms and '__ImageBase' not in seen_ext_globals:
        missing_ext.append('@__ImageBase = external global i8')
    for m_ref in re.finditer(r'@(f4dat_[0-9a-fA-F]+|f4imp_[0-9a-fA-F]+|f4sym_[0-9a-fA-F]+)\b', text):
        sym = m_ref.group(1)
        if sym not in defined_syms and sym not in seen_ext_globals and sym not in seen_declares:
            seen_ext_globals.add(sym)
            missing_ext.append(f'@{sym} = external global i8')
    if missing_ext:
        decls_block = '\n'.join(missing_ext) + '\n'
        m_triple = RE_TRIPLE.search(text)
        if m_triple:
            eol = text.find('\n', m_triple.end())
            if eol != -1:
                text = text[:eol + 1] + decls_block + text[eol + 1:]
            else:
                text = text + '\n' + decls_block
        else:
            text = decls_block + text

    # Filter exported list to functions actually materialized in this IR unit
    present_exports: list[tuple[str, str]] = []
    for addr, macho_sym in exported:
        if macho_sym in defined_syms:
            present_exports.append((addr, macho_sym))

    return text, present_exports


def compile_ir_to_macho(
    mac_ll_path: Path,
    obj_path: Path,
    opt_level: str = '-O2',
    deploy_target: str = '14.0',
) -> subprocess.CompletedProcess:
    cmd = [
        'clang',
        '-target', f'arm64-apple-macos{deploy_target}',
        opt_level,
        '-Wno-override-module',
        '-c', '-x', 'ir',
        str(mac_ll_path),
        '-o', str(obj_path),
    ]
    return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)


def main():
    ap = argparse.ArgumentParser(description='Retarget MSVC ARM64 LLVM IR to Apple Silicon Mach-O')
    ap.add_argument('input_ll', type=Path)
    ap.add_argument('-o', '--output', type=Path, required=True, help='Output .o (or .ll if --emit-ir)')
    ap.add_argument('--unit-json', type=Path, help='Optional JSON file with a single unit descriptor')
    ap.add_argument('--emit-ir', action='store_true')
    ap.add_argument('--opt', default='-O2')
    args = ap.parse_args()

    unit = json.loads(args.unit_json.read_text()) if args.unit_json else None
    mac_ll, exports = retarget_ir(args.input_ll.read_text(encoding='utf-8'), unit)
    if args.emit_ir:
        args.output.write_text(mac_ll, encoding='utf-8')
        return

    tmp_ll = args.output.with_suffix('.mac.ll')
    tmp_ll.write_text(mac_ll, encoding='utf-8')
    res = compile_ir_to_macho(tmp_ll, args.output, opt_level=args.opt)
    if res.returncode != 0:
        sys.stderr.write(res.stderr)
        sys.exit(res.returncode)
    tmp_ll.unlink(missing_ok=True)
    print(f'Retargeted {args.input_ll.name} -> {args.output.name} ({len(exports)} exported functions)')


if __name__ == '__main__':
    main()
