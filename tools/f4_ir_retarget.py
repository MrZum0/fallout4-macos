#!/usr/bin/env python3
"""LLVM IR retargeter: converts Clang `aarch64-pc-windows-msvc` LLVM IR (.ll)
compiled from `momusdigital/f4_decomp` into Apple Silicon `arm64-apple-macos14.0`
Mach-O object files (.o) while preserving exact MSVC LLP64 struct layout, vtable ABI,
and a single shared contiguous PE `.rdata`/`.data`/`.bss` address space.

Key transformations:
1. Rewrites module `target triple` and `target datalayout` to `arm64-apple-macos14.0`.
2. Strips Windows COFF-only IR attributes (`dllimport`, `dllexport`, `comdat(...)`,
   `dso_local` on extern declarations, `win64cc` / `x86_stdcallcc`, SEH personality).
3. Maps EVERY code symbol (`0x140001000..0x142c16fff`) — both `FUN_*` and named C++
   symbols like `WinMain`, `BSGraphics::InitWindows`, `_initterm` — to canonical
   `@f4fn_<addr>` so cross-unit calls link directly across all 27,045 units!
4. Maps EVERY PE `.rdata`/`.data`/`.bss` symbol (`>= 0x142c17000`, `DAT_*`) and
   `@__ImageBase` inside function bodies directly to live PE memory via:
       %__f4_pe_base = load ptr, ptr @g_f4_pe_base, align 8
       %__f4dat_<addr> = getelementptr inbounds i8, ptr %__f4_pe_base, i64 <rva>
   (hoisting any wrapping LLVM ConstantExprs into the entry block) so all 27,045 units
   share the exact contiguous `Fallout4.exe` PE memory image with zero truncation!
5. Routes Win32/D3D11/Steam/Bink2/XAudio2/CRT imports to `@f4_shim_<name>`, macOS
   `libSystem` C functions directly, or `@f4_winimp_<name>` auto-traced stubs.
"""
from __future__ import annotations
import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path

MACOS_TRIPLE = 'arm64-apple-macos14.0'
MACOS_DATALAYOUT = 'e-m:o-i64:64-i128:128-n32:64-S128'

# Exact Fallout 4 PC 1.10.163 PE layout verified across all 269,826 functions:
# .text functions: 0x140001060 .. 0x142c12c10 (< 0x142c17000)
# .rdata / IAT / .data / .bss: >= 0x142c17000
F4_PE_IMAGE_BASE = 0x140000000
F4_PE_CODE_START = 0x140001000
F4_PE_DATA_START = 0x142c17000

RE_TRIPLE = re.compile(r'^target triple = "[^"]*"', re.M)
RE_DATALAYOUT = re.compile(r'^target datalayout = "[^"]*"', re.M)
RE_COMDAT_DEF = re.compile(r'^\$[^\s=]+\s*=\s*comdat\s+\w+.*$', re.M)
RE_COMDAT_USE = re.compile(r'(?:,\s*|\s+)comdat(?:\([^)]*\))?')
RE_DLLSTORAGE = re.compile(r'\b(?:dllimport|dllexport)\s+')
RE_DSO_LOCAL_DECL = re.compile(r'^((?:declare|@[^\s=]+\s*=\s*external(?:\s+thread_local)?)\s+)dso_local\s+', re.M)
RE_PERSONALITY = re.compile(r'\s+personality\s+ptr\s+@__CxxFrameHandler3')
RE_INVOKE_CLEANUP = re.compile(r'\b(?:x86_stdcallcc|x86_fastcallcc|x86_thiscallcc|win64cc)\s+')
RE_WIN_FLAGS = re.compile(r'^!llvm\.linker\.options\s*=.*$', re.M)
RE_GLOBAL_CTORS = re.compile(r'^@llvm\.global_(?:ctors|dtors)\s*=.*$', re.M)
RE_SYM_OR_CSTR = re.compile(r'\bc"(?:[^"\\\n]|\\.)*"|@("[^"\n]+"|[A-Za-z0-9_$.?@]+)')
RE_PE_DATA_REF = re.compile(r'@(f4dat_[0-9a-fA-F]+|__ImageBase)\b')
RE_CONSTEXPR_HEAD = re.compile(
    r'\b(getelementptr(?:\s+inbounds)?(?:\s+nuw)?(?:\s+nsw)?|ptrtoint|inttoptr|bitcast|addrspacecast)\s*\('
)

# Windows CRT/Win32/D3D11/Steam/Bink2/XAudio2 imports routed to our native macOS shim layer
SHIM_PREFIX_FUNCS = {
    'Sleep', 'SleepEx', 'SwitchToThread',
    'GetLastError', 'SetLastError', 'GetCurrentThreadId', 'GetCurrentThread',
    'GetCurrentProcess', 'GetCurrentProcessId', 'GetTickCount', 'GetTickCount64',
    'QueryPerformanceCounter', 'QueryPerformanceFrequency',
    'InitializeCriticalSection', 'InitializeCriticalSectionAndSpinCount',
    'EnterCriticalSection', 'TryEnterCriticalSection', 'LeaveCriticalSection',
    'DeleteCriticalSection', 'InitializeSRWLock', 'AcquireSRWLockExclusive',
    'TryAcquireSRWLockExclusive', 'TryAcquireSRWLockShared',
    'TlsAlloc', 'TlsGetValue', 'TlsSetValue', 'TlsFree',
    'CreateEventA', 'OpenEventA', 'SetEvent', 'ResetEvent',
    'CreateSemaphoreA', 'CreateSemaphoreW', 'ReleaseSemaphore',
    'CreateMutexA', 'OpenMutexA', 'ReleaseMutex',
    'WaitForSingleObject', 'WaitForSingleObjectEx', 'WaitForMultipleObjects', 'CloseHandle',
    'VirtualAlloc', 'VirtualFree', 'VirtualProtect',
    'GetProcessHeap', 'HeapAlloc', 'HeapFree', 'GlobalAlloc', 'GlobalFree', 'GlobalLock', 'GlobalUnlock',
    'CreateFileA', 'CreateFileW', 'ReadFile', 'WriteFile', 'GetOverlappedResult', 'DeleteFileA', 'DeleteFileW',
    'CreateDirectoryA', 'CreateDirectoryW', 'CopyFileA', 'FlushFileBuffers', 'SetEndOfFile',
    'SetFilePointer', 'SetFilePointerEx', 'GetFileSize', 'GetFileSizeEx',
    'GetFileAttributesA', 'GetFileAttributesExA', 'GetFileAttributesW', 'SetFileAttributesA',
    'FindFirstFileA', 'FindFirstFileW', 'FindNextFileA', 'FindNextFileW', 'FindClose',
    'LoadLibraryA', 'LoadLibraryExW', 'GetProcAddress', 'FreeLibrary',
    'GetModuleHandleA', 'GetModuleHandleW', 'GetModuleFileNameA', 'GetModuleFileNameW',
    'OutputDebugStringA', 'OutputDebugStringW', 'MultiByteToWideChar', 'WideCharToMultiByte',
    'GetSystemInfo', 'GlobalMemoryStatusEx', 'CreateThread', 'ResumeThread', 'SuspendThread',
    'SetThreadPriority', 'SetThreadAffinityMask', 'TerminateThread', 'ExitThread', 'ExitProcess',
    'GetExitCodeThread', 'GetThreadId', 'LocalAlloc', 'LocalFree', 'lstrlenA', 'lstrlenW', 'lstrcmpA',
    'RegisterClassA', 'UnregisterClassA', 'CreateWindowExA', 'DestroyWindow', 'DefWindowProcA',
    'ShowWindow', 'SetForegroundWindow', 'SetFocus', 'SetWindowPos', 'SetWindowTextA',
    'GetStockObject', 'GetSystemMetrics', 'SetRect', 'AdjustWindowRect', 'GetClientRect', 'GetWindowRect',
    'ClientToScreen', 'GetActiveWindow', 'GetForegroundWindow', 'FindWindowA', 'IsIconic',
    'GetDC', 'GetDeviceCaps', 'MessageBoxA', 'MessageBoxW',
    'PeekMessageA', 'TranslateMessage', 'DispatchMessageA', 'ShowCursor',
    'GetCursorPos', 'SetCursorPos', 'ClipCursor', 'GetClipCursor', 'GetAsyncKeyState',
    'RegisterRawInputDevices', 'GetRawInputData',
    'GetCurrentDirectoryA', 'GetCurrentDirectoryW', 'GetSystemDirectoryA', 'GetSystemDirectoryW',
    'GetFullPathNameW', 'SHGetFolderPathA', 'GetPrivateProfileIntA', 'GetPrivateProfileStringA',
    'WritePrivateProfileStringA', 'GetLocalTime', 'GetSystemTimeAsFileTime', 'GetTimeZoneInformation',
    'FileTimeToLocalFileTime', 'FileTimeToSystemTime', 'SystemTimeToFileTime', 'CompareFileTime',
    'SetErrorMode', 'IsDebuggerPresent', 'DebugBreak', 'EncodePointer', 'DecodePointer',
    'RegOpenKeyExA', 'RegCreateKeyExA', 'RegQueryValueExA', 'RegSetValueExA', 'RegCloseKey',
    'CoInitialize', 'CoInitializeEx', 'CoUninitialize', 'CoCreateInstance', 'CoCreateGuid',
    'CoTaskMemAlloc', 'CoTaskMemFree',
    'D3D11CreateDevice', 'D3D11CreateDeviceAndSwapChain',
    'CreateDXGIFactory', 'CreateDXGIFactory1',
    'SteamAPI_Init', 'SteamAPI_Shutdown', 'SteamAPI_RunCallbacks',
    'SteamAPI_RegisterCallback', 'SteamAPI_UnregisterCallback',
    'SteamAPI_RegisterCallResult', 'SteamAPI_UnregisterCallResult',
    'SteamUser', 'SteamFriends', 'SteamUserStats', 'SteamApps', 'SteamUtils',
    'BinkOpen', 'BinkClose', 'BinkDoFrame', 'BinkNextFrame', 'BinkWait',
    'BinkCopyToBufferRect', 'BinkPause', 'BinkShouldSkip', 'BinkSetSoundTrack',
    'BinkSetVolume', 'BinkOpenDirectSound', 'BinkSetSoundSystem',
    'X3DAudioInitialize', 'X3DAudioCalculate', 'XAudio2Create',
    'GFSDK_SSAO_CreateContext_D3D11', 'NvAPI_Initialize', 'NvAPI_Unload', 'NvAPI_EnumPhysicalGPUs',
    'WSAStartup', 'WSACleanup', 'WSAGetLastError', 'closesocket', 'htons',
    'memcpy_s', 'memmove_s', 'strcpy_s', 'strncpy_s', 'strcat_s', 'strncat_s', 'strtok_s',
    'sprintf_s', 'vsprintf_s', '_vsnprintf_s', 'vsnprintf_s', 'sscanf_s', 'fopen_s', 'freopen_s', 'bsearch_s',
    'GetUserNameA', 'GetUserNameW', 'GetComputerNameA', 'GetVersionExA', 'GetCommandLineA',
    'GetEnvironmentVariableA', 'SetCurrentDirectoryA', 'GetTempPathA', 'SHCreateDirectoryExA',
    'timeGetTime', 'timeBeginPeriod', 'timeEndPeriod', 'timeGetDevCaps', '_beginthread', 'GetKeyboardLayoutNameA',
    'GetUserDefaultLCID', 'GetACP', 'GetLocaleInfoA',
    '_stricmp', '_strnicmp', '_strlwr_s', '_strupr_s', '_wassert', '_errno',
    '_finite', '_isnan', '_aligned_malloc', '_aligned_free', '_splitpath_s',
    '_Xtime_get_ticks', '_access', '_ismbblead', '_cexit', '_amsg_exit', '_acmdln', '_time64',
    '__crtGetShowWindowMode', '_initterm', '_initterm_e', '_IsNonwritableInCurrentImage', '_XcptFilter',
    'RaiseException', '_CxxThrowException', '__CxxFrameHandler3', '__C_specific_handler',
    'RtlLookupFunctionEntry', 'RtlVirtualUnwind', 'RtlUnwindEx', 'RtlCaptureStackBackTrace',
    'SetUnhandledExceptionFilter',
    '_Xbad_function_call', '_Xlength_error', '_Xout_of_range',
    '_Xinvalid_argument', '_Xoverflow_error', '_Xruntime_error',
}

# Standard C library functions directly available in macOS libSystem with compatible ABI
LIBC_DIRECT_FUNCS = {
    'abort', 'abs', 'atof', 'atoi', 'atol', 'atoll', 'bsearch', 'clearerr', 'clock', 'div', 'exit', '_exit',
    'fclose', 'feof', 'ferror', 'fflush', 'fgetc', 'fgetpos', 'fgets', 'floorf', 'fopen',
    'fprintf', 'fputc', 'fread', 'free', 'frexp', 'fseek', 'fsetpos', 'ftell', 'fwrite',
    'isalnum', 'isalpha', 'isblank', 'iscntrl', 'isdigit', 'isgraph', 'islower', 'isprint',
    'ispunct', 'isspace', 'isupper', 'isxdigit', 'tolower', 'toupper', 'towlower', 'towupper',
    'labs', 'ldexp', 'ldiv', 'llabs', 'localeconv', 'longjmp', 'malloc', 'mbstowcs', 'memchr',
    'memcpy', 'memmove', 'memset', 'modf', 'modff', 'printf', 'qsort', 'rand', 'rename',
    'setlocale', 'setvbuf', 'sprintf', 'snprintf', 'vsprintf', 'vsnprintf', 'srand', 'sscanf',
    'strchr', 'strcmp', 'strcoll', 'strcpy', 'strlen', 'strncmp', 'strncpy', 'strrchr', 'strstr',
    'strtod', 'strtof', 'strtol', 'strtoll', 'strtoul', 'strtoull',
    'wcslen', 'wcscmp', 'wcsncmp', 'wcscpy', 'wcsncpy', 'wcschr', 'wcsrchr', 'wcsstr',
    'sin', 'cos', 'tan', 'asin', 'acos', 'atan', 'atan2', 'sqrt', 'pow', 'exp', 'log', 'log10',
    'ceil', 'floor', 'fmod', 'fabs', 'sinf', 'cosf', 'tanf', 'sqrtf', 'powf', 'expf', 'logf',
    'ceilf', 'fabsf', 'fmodf', 'accept', 'bind', 'connect', 'gethostbyname', 'inet_addr',
    'inet_ntoa', 'listen', 'ntohl', 'ntohs', 'recv', 'recvfrom', 'select', 'send', 'sendto',
    'setsockopt', 'shutdown', 'socket',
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

    Code symbols (< 0x142c17000) ALWAYS map to `f4fn_<addr>` so cross-unit calls
    link across the full 27,045-unit tree. PE data symbols (>= 0x142c17000) map to
    `f4dat_<addr>` and are rewritten inside functions to live `g_f4_pe_base + rva`!
    """
    rewrite: dict[str, str] = {}
    exported: list[tuple[str, str]] = []

    for fn in unit.get('functions', []):
        addr = fn['address'].lower().removeprefix('0x')
        sym = fn['symbol']
        target = f'f4fn_{addr}'
        rewrite[sym] = target
        if '?A0x' in sym:
            anon_sym = re.sub(r'@\?A0x[0-9a-fA-F]*@', '@__f4_anon_compat_@', sym)
            rewrite[anon_sym] = target
        exported.append((f'0x{addr}', target))

    for sym, addr_val in unit.get('symbols', {}).items():
        if sym in rewrite:
            continue
        if isinstance(addr_val, list):
            addr_val = addr_val[0] if addr_val else ''
        if not isinstance(addr_val, str) or not addr_val:
            continue
        addr = addr_val.lower().removeprefix('0x')
        try:
            va = int(addr, 16)
        except ValueError:
            va = 0

        if sym.startswith('__imp_'):
            base = sym[6:]
            if base in SHIM_PREFIX_FUNCS:
                rewrite[sym] = f'f4_shim_{base}'
                rewrite[base] = f'f4_shim_{base}'
            elif base in LIBC_DIRECT_FUNCS:
                rewrite[sym] = base
                rewrite[base] = base
            elif base in MANGLED_SHIM_MAP:
                rewrite[sym] = MANGLED_SHIM_MAP[base]
                rewrite[base] = MANGLED_SHIM_MAP[base]
            else:
                # Direct dllimport call to an unshimmed Win32/CRT function -> auto-traced stub
                # (while raw __imp_ slot reads still point at live PE IAT memory!)
                rewrite[sym] = f'f4dat_{addr}'
                if base and base not in rewrite:
                    san_b = sanitize_macho_ident(base)
                    if len(san_b) > 96:
                        san_b = f'{san_b[:83]}_{hashlib.sha1(base.encode("utf-8")).hexdigest()[:12]}'
                    rewrite[base] = f'f4_winimp_{san_b}'
        elif F4_PE_CODE_START <= va < F4_PE_DATA_START:
            # Every address in .text (0x140001000..0x142c16fff) is an executable function
            # (even when f4_decomp refers to a function callback address as `extern char DAT_140d...`).
            rewrite[sym] = f'f4fn_{addr}'
            if '?A0x' in sym:
                rewrite[re.sub(r'@\?A0x[0-9a-fA-F]*@', '@__f4_anon_compat_@', sym)] = f'f4fn_{addr}'
        elif sym.startswith('?DAT_') or sym.startswith('DAT_') or va >= F4_PE_DATA_START:
            rewrite[sym] = f'f4dat_{addr}'
            if '?A0x' in sym:
                rewrite[re.sub(r'@\?A0x[0-9a-fA-F]*@', '@__f4_anon_compat_@', sym)] = f'f4dat_{addr}'
        elif sym.startswith('?FUN_') or sym.startswith('FUN_'):
            rewrite[sym] = f'f4fn_{addr}'
        else:
            rewrite[sym] = f'f4dat_{addr}'

    return rewrite, exported


def _find_matching_paren(s: str, open_idx: int) -> int:
    depth = 0
    in_str = False
    i = open_idx
    n = len(s)
    while i < n:
        ch = s[i]
        if ch == '"' and (i == 0 or s[i - 1] != '\\'):
            in_str = not in_str
        elif not in_str:
            if ch == '(':
                depth += 1
            elif ch == ')':
                depth -= 1
                if depth == 0:
                    return i
        i += 1
    return -1


def _hoist_pe_constexprs(body: str, sym_to_reg: dict[str, str], ce_insts: list[str]) -> str:
    """Hoist any LLVM ConstantExpr (getelementptr/ptrtoint/bitcast/...) referencing a
    PE data register `%__f4dat_*` / `%__f4_pe_base` into entry-block SSA instructions."""
    counter = 0
    for _ in range(12):
        changed = False
        pos = 0
        while True:
            m = RE_CONSTEXPR_HEAD.search(body, pos)
            if not m:
                break
            op_full = m.group(1)
            open_p = m.end() - 1
            close_p = _find_matching_paren(body, open_p)
            if close_p < 0:
                pos = m.end()
                continue
            inner = body[open_p + 1:close_p]
            # Only hoist if this expression directly contains a PE data ref (or previously hoisted %__f4ce_)
            # AND does NOT contain another unhoisted nested ConstantExpr referencing PE data.
            if ('@f4dat_' in inner or '@__ImageBase' in inner or '%__f4ce_' in inner):
                # Check if any referenced @f4dat_ in inner is actually in sym_to_reg (not skipped TLS)
                has_rewritable = ('%__f4ce_' in inner) or any(rm.group(1) in sym_to_reg for rm in RE_PE_DATA_REF.finditer(inner))
                if not has_rewritable:
                    pos = m.end()
                    continue
                nested = RE_CONSTEXPR_HEAD.search(inner)
                if nested:
                    pos = open_p + 1 + nested.start()
                    continue
                inst_inner = RE_PE_DATA_REF.sub(lambda rm: sym_to_reg.get(rm.group(1), rm.group(0)), inner)
                reg = f'%__f4ce_{counter}'
                counter += 1
                ce_insts.append(f'  {reg} = {op_full} {inst_inner}')
                body = body[:m.start()] + reg + body[close_p + 1:]
                changed = True
                pos = m.start() + len(reg)
                continue
            pos = m.end()
        if not changed:
            break
    return body


def _rewrite_pe_data_in_function(fn_block: str, skip_syms: set[str]) -> tuple[str, bool]:
    """Rewrite all non-TLS @f4dat_<hex> and @__ImageBase uses inside one LLVM `define ... { ... }`
    function body to direct `g_f4_pe_base + rva` pointers computed in the entry block."""
    refs = [s for s in dict.fromkeys(m.group(1) for m in RE_PE_DATA_REF.finditer(fn_block)) if s not in skip_syms]
    if not refs:
        return fn_block, False
    ref_set = set(refs)
    def repl_ref(rm: re.Match) -> str:
        s = rm.group(1)
        return sym_to_reg[s] if s in ref_set else rm.group(0)

    brace_idx = fn_block.find('{')
    if brace_idx < 0:
        return fn_block, False
    header = fn_block[:brace_idx + 1]
    body = fn_block[brace_idx + 1:]

    sym_to_reg: dict[str, str] = {}
    prologue: list[str] = ['  %__f4_pe_base = load ptr, ptr @g_f4_pe_base, align 8']
    for sym in refs:
        if sym == '__ImageBase':
            sym_to_reg[sym] = '%__f4_pe_base'
        else:
            rva = int(sym[6:], 16) - F4_PE_IMAGE_BASE
            reg = f'%__{sym}'
            sym_to_reg[sym] = reg
            if rva == 0:
                sym_to_reg[sym] = '%__f4_pe_base'
            else:
                prologue.append(f'  {reg} = getelementptr inbounds i8, ptr %__f4_pe_base, i64 {rva}')

    ce_insts: list[str] = []
    body = _hoist_pe_constexprs(body, sym_to_reg, ce_insts)
    body = RE_PE_DATA_REF.sub(repl_ref, body)

    # Insert prologue right after any explicit entry block label and leading static `alloca`s
    # so LLVM keeps all static allocas in the entry block prologue.
    body_lines = body.splitlines(keepends=True)
    ins_idx = 0
    if ins_idx < len(body_lines) and body_lines[ins_idx].strip() == '':
        ins_idx += 1
    if ins_idx < len(body_lines) and re.match(r'^[A-Za-z0-9_.$"-]+:\s*(;.*)?$', body_lines[ins_idx].strip()):
        ins_idx += 1
    while ins_idx < len(body_lines):
        st = body_lines[ins_idx].strip()
        if re.match(r'^%[^\s=]+\s*=\s*alloca\b', st):
            ins_idx += 1
        else:
            break

    injected = ''.join(line + '\n' for line in (prologue + ce_insts))
    new_body = ''.join(body_lines[:ins_idx]) + injected + ''.join(body_lines[ins_idx:])
    return header + new_body, True


def _rewrite_all_functions_pe_data(text: str) -> tuple[str, bool]:
    """Scan module text and apply direct PE addressing to every `define ... { ... }` block,
    skipping LLVM `thread_local` globals (which require a GlobalValue for llvm.threadlocal.address)."""
    tls_syms = set(re.findall(r'^@([A-Za-z0-9_$.]+)\s*=.*\bthread_local\b', text, re.M))
    tls_syms.update(re.findall(r'llvm\.threadlocal\.address\.p0\(\s*ptr\s+@([A-Za-z0-9_$.]+)\s*\)', text))
    lines = text.splitlines(keepends=True)
    out: list[str] = []
    used_pe_base = False
    i = 0
    n = len(lines)
    while i < n:
        ln = lines[i]
        if ln.startswith('define '):
            buf = [ln]
            i += 1
            while i < n:
                buf.append(lines[i])
                if lines[i].rstrip() == '}':
                    i += 1
                    break
                i += 1
            fn_text, used = _rewrite_pe_data_in_function(''.join(buf), tls_syms)
            if used:
                used_pe_base = True
            out.append(fn_text)
        else:
            out.append(ln)
            i += 1
    return ''.join(out), used_pe_base


def _rewrite_msvc_sret_abi(text: str) -> str:
    """Preserves Win64 MSVC `sret` register placement (`x0` for free functions, `x1` for
    member functions) and `x0 = sret_ptr` return value when retargeting LLVM IR from
    `aarch64-pc-windows-msvc` to `arm64-apple-macos14.0`.

    Apple Silicon Darwin AAPCS64 ignores `inreg` on `sret(...)` and forces indirect result
    pointers into `x8`, breaking cross-unit calls between C++ `sret` signatures and
    C-style `FUN_*(Out* out, ...)` signatures in `f4_decomp`.
    """
    if 'sret(' not in text:
        return text

    lines = text.splitlines()
    sret_ret_fns: set[str] = set()
    out: list[str] = []
    cur_sret_var: str | None = None

    for line in lines:
        if cur_sret_var is None:
            if line.startswith('define ') and 'sret(' in line:
                m = re.match(r'^(define\b.*?\s)void(\s+@([A-Za-z0-9_$.]+)\s*\()(.*)\)(.*)$', line)
                if m:
                    prefix, mid, fn_name, params_str, suffix = m.groups()
                    sret_var = None
                    depth = 0
                    cur: list[str] = []
                    parts: list[str] = []
                    for ch in params_str:
                        if ch == '(':
                            depth += 1
                        elif ch == ')':
                            depth -= 1
                        if ch == ',' and depth == 0:
                            parts.append(''.join(cur))
                            cur = []
                        else:
                            cur.append(ch)
                    if cur:
                        parts.append(''.join(cur))
                    for part in parts:
                        if 'sret(' in part:
                            toks = part.strip().split()
                            if toks and toks[-1].startswith('%'):
                                sret_var = toks[-1]
                            break
                    if sret_var:
                        cur_sret_var = sret_var
                        sret_ret_fns.add(fn_name)
                        line = f'{prefix}ptr{mid}{params_str}){suffix}'
        else:
            if line.rstrip() == '}':
                cur_sret_var = None
            else:
                if re.match(r'^\s*ret\s+void\b', line):
                    line = re.sub(r'^(\s*)ret\s+void\b', rf'\1ret ptr {cur_sret_var}', line)
                elif 'musttail call' in line:
                    line = line.replace('musttail call', 'tail call')
        out.append(line)

    text = '\n'.join(out) + '\n'

    if sret_ret_fns:
        fn_alt = '|'.join(re.escape(f) for f in sorted(sret_ret_fns, key=len, reverse=True))
        _sret_ign_n = [0]
        def _repl_sret_call(m: re.Match) -> str:
            indent, call_head, call_tail = m.group(1), m.group(2), m.group(3)
            k = _sret_ign_n[0]
            _sret_ign_n[0] += 1
            return f'{indent}%__f4_sret_ign_{k} = {call_head}ptr{call_tail}'
        text = re.sub(
            rf'(?m)^([ \t]*)((?:(?:tail|musttail|notail)\s+)?(?:call|invoke)\b[^@\n]*?\s)void(\s+@(?:{fn_alt})\s*\()',
            _repl_sret_call,
            text,
        )

    text = re.sub(r'\binreg\s+(?=[^,)\n]*\bsret\()', '', text)
    text = re.sub(r'\s*\bsret\([^)]*\)', '', text)
    return text


def _preserve_indirect_tail_thunk_args(text: str) -> str:
    """Prevent LLVM's ARM64 register allocator from picking `x1..x7` as the indirect branch
    target (`br x1`..`br x7`) inside decompiled vtable tail-jump thunks whose C++ signature
    in `f4_decomp` omitted forwarded arguments (e.g. `FUN_141e21040(__int64 a0) { ((vc0*)a0)->s2(); }`
    or `FUN_1422f39a0(self, amount) { self->counter += amount; self->listener->unk20(); }` where
    x64 `jmp [rax+off]` preserves live argument registers `rdx/r8/r9`, whereas ARM64 `tcGPR64`
    allocates `x1..x7` FIRST for `br xN` and clobbers forwarded arguments!).

    For any leaf function (no allocas, no non-intrinsic calls) with indirect `tail call`s:
    - Forward any caller GPR parameters `k` (`len(call_args) <= k < n_params`) through the call,
      and pad remaining unused GPR slots (`max(len(call_args), n_params) .. 7`) with `%__f4p_k`
      added to the function header.
    - This forces LLVM's ARM64 backend to emit `br x8`/`br x16` with zero extra instructions
      and preserves all 8 GPR argument registers (`x0..x7`) intact!
    """
    lines = text.splitlines(keepends=True)
    out: list[str] = []
    i = 0
    n = len(lines)
    re_ind_tail = re.compile(
        r'^(\s*(?:%[^\s=]+\s*=\s*)?(?:tail|musttail)\s+call\b[^@\n]*?\s%[A-Za-z0-9_.$]+\s*\()'
    )
    re_any_call = re.compile(r'\b(?:call|invoke)\b')
    re_pure_intrinsic = re.compile(
        r'\b(?:tail\s+)?call\b[^@\n]*?@llvm\.(?:u?max|u?min|s?max|s?min|abs|ctlz|cttz|ctpop|'
        r'bitreverse|bswap|fshl|fshr|[us](?:add|sub|mul)\.(?:sat|with\.overflow)|'
        r'assume|expect|lifetime\.|dbg\.|fabs|copysign)\b'
    )
    scalar_types = {'ptr', 'i1', 'i8', 'i16', 'i32', 'i64'}

    def _split_top_level(s: str) -> list[str]:
        if not s.strip():
            return []
        parts: list[str] = []
        depth = 0
        cur: list[str] = []
        for ch in s:
            if ch == '(':
                depth += 1
            elif ch == ')':
                depth -= 1
            if ch == ',' and depth == 0:
                parts.append(''.join(cur))
                cur = []
            else:
                cur.append(ch)
        if cur:
            parts.append(''.join(cur))
        return parts

    while i < n:
        ln = lines[i]
        if ln.startswith('define ') and '@f4fn_' in ln:
            buf = [ln]
            i += 1
            while i < n:
                buf.append(lines[i])
                if lines[i].rstrip() == '}':
                    i += 1
                    break
                i += 1

            hdr = buf[0]
            body = buf[1:-1]
            rewritten = False
            if 1 <= len(body) <= 120:
                has_alloca = any(' alloca ' in bl for bl in body)
                if not has_alloca:
                    ind_idxs = []
                    other_call = False
                    for bi, bl in enumerate(body):
                        if re_any_call.search(bl):
                            if re_ind_tail.match(bl):
                                ind_idxs.append(bi)
                            elif re_pure_intrinsic.search(bl):
                                continue
                            else:
                                other_call = True
                                break
                    if ind_idxs and not other_call:
                        m_fn = re.search(r'@(f4fn_[0-9a-fA-F]+)\s*\(', hdr)
                        open_p = (m_fn.end() - 1) if m_fn else -1
                        close_p = _find_matching_paren(hdr, open_p) if open_p >= 0 else -1
                        fn_name = m_fn.group(1) if m_fn else ''
                        # Avoid signature mismatch if another function in the same TU directly calls this fn
                        has_intra_call = bool(
                            fn_name and re.search(rf'\b(?:call|invoke)\b[^@\n]*?@{re.escape(fn_name)}\s*\(', text)
                        )
                        if close_p > open_p and not has_intra_call:
                            params_str = hdr[open_p + 1:close_p]
                            bad_toks = ('...', 'byval', 'inalloca', 'sret', 'float', 'double', '<', '{', '[')
                            if not any(bt in params_str for bt in bad_toks):
                                p_parts = _split_top_level(params_str)
                                n_params = len(p_parts)
                                # Parse each existing parameter's scalar type and SSA name (handling unnamed params)
                                parsed_params: list[tuple[str, str]] = []
                                params_ok = (0 <= n_params <= 7)
                                unnamed_idx = 0
                                for pp in p_parts:
                                    toks = pp.strip().split()
                                    if not toks or toks[0] not in scalar_types:
                                        params_ok = False
                                        break
                                    ptype = toks[0]
                                    if toks[-1].startswith('%'):
                                        pname = toks[-1]
                                        if pname == f'%{unnamed_idx}':
                                            unnamed_idx += 1
                                    else:
                                        pname = f'%{unnamed_idx}'
                                        unnamed_idx += 1
                                    parsed_params.append((ptype, pname))

                                if params_ok:
                                    can_pad = True
                                    need_any = False
                                    new_body = list(body)
                                    for bi in ind_idxs:
                                        bl = new_body[bi]
                                        m_ic = re_ind_tail.match(bl)
                                        c_open = m_ic.end() - 1
                                        c_close = _find_matching_paren(bl, c_open)
                                        if c_close <= c_open:
                                            can_pad = False
                                            break
                                        c_args_str = bl[c_open + 1:c_close]
                                        if any(bt in c_args_str for bt in ('...', 'byval', 'float', 'double', '<', '{', '[')):
                                            can_pad = False
                                            break
                                        c_parts = _split_top_level(c_args_str)
                                        n_call = len(c_parts)
                                        if n_call >= 8:
                                            continue
                                        need_any = True
                                        pad_args: list[str] = []
                                        for k in range(n_call, 8):
                                            if k < n_params:
                                                pt, pn = parsed_params[k]
                                                pad_args.append(f'{pt} {pn}')
                                            else:
                                                pad_args.append(f'i64 %__f4p_{k}')
                                        sep = ', ' if c_args_str.strip() else ''
                                        new_body[bi] = bl[:c_close] + sep + ', '.join(pad_args) + bl[c_close:]
                                    if can_pad and need_any:
                                        hdr_extra = ', '.join(f'i64 %__f4p_{k}' for k in range(n_params, 8))
                                        sep = ', ' if params_str.strip() else ''
                                        new_hdr = hdr[:close_p] + sep + hdr_extra + hdr[close_p:]
                                        out.append(new_hdr)
                                        out.extend(new_body)
                                        out.append(buf[-1])
                                        rewritten = True
            if not rewritten:
                out.extend(buf)
        else:
            out.append(ln)
            i += 1
    return ''.join(out)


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
    # Strip Clang-synthesized Mach-O static ctors/dtors from f4_decomp TUs so dyld never
    # executes game code before main()/f4_pe_load_image() initializes g_f4_pe_base;
    # real Fallout 4 static ctors run cleanly via _initterm() inside __tmainCRTStartup!
    text = RE_GLOBAL_CTORS.sub('', text)

    rewrite: dict[str, str] = {}
    exported: list[tuple[str, str]] = []
    if unit is not None:
        rewrite, exported = build_symbol_rewrite_map(unit)

    # Rewrite quoted/unquoted MSVC symbols while preserving c"..." string literals verbatim
    def repl_sym(match: re.Match) -> str:
        raw_tok = match.group(1)
        if raw_tok is None:
            return match.group(0)
        clean = strip_quotes(raw_tok)
        if clean.startswith('llvm.') or clean.startswith('f4_') or clean == 'g_f4_pe_base':
            return match.group(0)
        if clean in rewrite:
            return '@' + rewrite[clean]
        if '?A0x' in clean:
            # Clang hashes anonymous namespaces to `@?A0x<8hex>@` whereas f4_decomp unit.json
            # records them as `@?A0x@`; normalize so anonymous-namespace vtables (e.g.
            # `??_7PeekStreamReader@?A0x...@6B@` -> 0x142dbcdd8) ALWAYS bind to live PE!
            anon_norm = re.sub(r'@\?A0x[0-9a-fA-F]+@', '@?A0x@', clean)
            if anon_norm in rewrite:
                return '@' + rewrite[anon_norm]
        if clean in MANGLED_SHIM_MAP:
            return '@' + MANGLED_SHIM_MAP[clean]
        if clean in SHIM_PREFIX_FUNCS:
            return '@f4_shim_' + clean
        if clean in LIBC_DIRECT_FUNCS:
            return '@' + clean
        if clean.startswith('?') or '@' in clean:
            # Match ONLY top-level FUN_/DAT_ symbols — NEVER local static variables
            # inside a function (e.g. `?startColumn@?1??FUN_140b49d10@...`)!
            m_fun = re.match(r'^\??FUN_(1[0-9a-fA-F]{8})@', clean)
            if m_fun:
                return '@f4fn_' + m_fun.group(1).lower()
            m_dat = re.match(r'^\??DAT_(1[0-9a-fA-F]{8})@', clean)
            if m_dat:
                h = m_dat.group(1).lower()
                return ('@f4fn_' if (F4_PE_CODE_START <= int(h, 16) < F4_PE_DATA_START) else '@f4dat_') + h
            san = sanitize_macho_ident(clean)
            if len(san) > 120:
                h = hashlib.sha1(clean.encode('utf-8')).hexdigest()[:12]
                return f'@f4mangled_{san[:107]}_{h}'
            return '@f4mangled_' + san
        # Handle unmangled `extern "C"` Fallout 4 address symbols (e.g. `DAT_146a8c9c0`, `g_146a8cb20`, `FUN_140d35930`)
        m_c_fun = re.match(r'^FUN_(1[0-9a-fA-F]{8})$', clean)
        if m_c_fun:
            return '@f4fn_' + m_c_fun.group(1).lower()
        m_c_dat = re.match(r'^(?:DAT|g)_(1[0-9a-fA-F]{8})$', clean)
        if m_c_dat:
            h = m_c_dat.group(1).lower()
            return ('@f4fn_' if (F4_PE_CODE_START <= int(h, 16) < F4_PE_DATA_START) else '@f4dat_') + h
        return match.group(0)

    text = RE_SYM_OR_CSTR.sub(repl_sym, text)

    # Also preserve any `thread_local` global's Mach-O TLS naming prefix (`f4tls_<addr>`) so
    # `f4_link_table.py` emits `_Thread_local` definitions that match Mach-O TLV relocations!
    tls_raw_syms = set(re.findall(r'^@(f4dat_[0-9a-fA-F]+)\s*=.*\bthread_local\b', text, re.M))
    tls_raw_syms.update(re.findall(r'llvm\.threadlocal\.address\.p0\(\s*ptr\s+@(f4dat_[0-9a-fA-F]+)\s*\)', text))
    for ts in tls_raw_syms:
        tls_name = 'f4tls_' + ts[len('f4dat_'):]
        text = re.sub(rf'@{re.escape(ts)}\b', '@' + tls_name, text)

    # Rewrite all non-TLS @f4dat_<hex> and @__ImageBase accesses inside function bodies to live PE memory!
    text, used_pe_base = _rewrite_all_functions_pe_data(text)

    # Preserve Win64 MSVC `sret` register placement (`x0`/`x1`) & `x0` return value on macOS ARM64
    text = _rewrite_msvc_sret_abi(text)

    # Fix Apple Silicon variadic ABI mismatch on Ghidra/f4_decomp `typedef uint64_t vfunc_t(...);`
    # / `code_t(...)` indirect calls. On Windows x64/ARM64 variadic args pass in registers,
    # whereas macOS arm64 puts all `...` args on the stack (`[sp]`). Bare `(...)` with zero fixed
    # params only appears in untyped indirect function pointers (real C variadics like printf
    # always have >=1 fixed parameter); stripping `(...) ` passes all args in x0..x7 / d0..d7!
    text = re.sub(r'(\b(?:call|invoke)\b[^@\n%]*?)\(\.\.\.\)\s+([%@])', r'\1\2', text)

    # Preserve GPR argument registers (`x0..x7`) across short indirect vtable tail-jump thunks
    text = _preserve_indirect_tail_thunk_args(text)

    # Deduplicate external global & function declarations and soften internal helper linkage.
    # CRITICAL: Only functions explicitly listed in `unit['functions']` (`owned_f4fns`) may be
    # exported externally as `@f4fn_<addr>`. Other TUs sometimes emit header-inlined copies
    # (`linkonce_odr`) or simplified Q14 helper bodies (e.g. `f4g_141d0f850.cpp`'s simplified
    # `CreateVertexBuffer`) for functions owned by another unit; exporting them would let `ld`
    # silently hijack the authoritative implementation across the entire game!
    owned_f4fns: set[str] | None = ({macho_sym for _, macho_sym in exported} if unit is not None else None)
    defined_syms: set[str] = set()
    for line in text.splitlines():
        m_fn = re.match(r'^define\b[^@]*@([A-Za-z0-9_$.]+)\s*\(', line)
        if m_fn:
            fn_nm = m_fn.group(1)
            if owned_f4fns is not None and fn_nm.startswith('f4fn_') and fn_nm not in owned_f4fns:
                if not re.match(r'^define\s+(?:internal|private|linkonce_odr|available_externally)\b', line):
                    continue
            defined_syms.add(fn_nm)
            continue
        m_g = re.match(r'^@([A-Za-z0-9_$.]+)\s*=\s*(.+)$', line)
        if m_g and not m_g.group(2).lstrip().startswith('external'):
            defined_syms.add(m_g.group(1))

    # Count remaining uses of @f4dat_* / @__ImageBase outside their own external declarations
    body_non_decl_lines = [
        ln for ln in text.splitlines()
        if not re.match(r'^@(f4dat_[0-9a-fA-F]+|__ImageBase)\s*=\s*external\b', ln)
    ]
    still_referenced_pe = set(m.group(1) for m in RE_PE_DATA_REF.finditer('\n'.join(body_non_decl_lines)))

    seen_ext_globals: set[str] = set()
    seen_def_globals: set[str] = set()
    seen_declares: set[str] = set()
    seen_def_fns: set[str] = set()
    out_lines: list[str] = []
    lines_all = text.splitlines()
    li = 0
    ln_total = len(lines_all)
    while li < ln_total:
        line = lines_all[li]
        li += 1
        m_glob = re.match(r'^@([A-Za-z0-9_$.]+)\s*=\s*external\b', line)
        if m_glob:
            name = m_glob.group(1)
            # Drop unused @f4dat_* / @__ImageBase external decls now replaced by @g_f4_pe_base + rva
            if (name.startswith('f4dat_') or name == '__ImageBase') and name not in still_referenced_pe:
                continue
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
                    m_anyfn = re.match(r'^define\b[^@]*@([A-Za-z0-9_$.]+)\s*\(', line)
                    if m_anyfn:
                        fn_name = m_anyfn.group(1)
                        if fn_name in seen_def_fns or fn_name in seen_def_globals:
                            # Skip duplicate COMDAT function body inside the same TU
                            while li < ln_total and lines_all[li].rstrip() != '}':
                                li += 1
                            if li < ln_total:
                                li += 1
                            continue
                        if owned_f4fns is not None and fn_name.startswith('f4fn_') and fn_name not in owned_f4fns:
                            if re.match(r'^define\s+(?:internal|private)\b', line):
                                # Truly TU-internal non-owned helper: keep private so it never hijacks external symbols!
                                seen_def_fns.add(fn_name)
                                line = re.sub(r'^define\s+(?:internal|private)\s+', 'define internal ', line)
                            else:
                                # Non-owned external / linkonce_odr / available_externally helper body:
                                # drop body and declare external so both this TU and external callers
                                # invoke the real authoritative owner (preventing stub-calling inline
                                # copies like FillStyleSwfReader::Read in f4g_14231c840.cpp from
                                # shadowing the full authoritative implementation!).
                                while li < ln_total and lines_all[li].rstrip() != '}':
                                    li += 1
                                if li < ln_total:
                                    li += 1
                                if fn_name not in seen_declares:
                                    at_pos = line.find('@' + fn_name)
                                    open_p = line.find('(', at_pos) if at_pos >= 0 else -1
                                    close_p = _find_matching_paren(line, open_p) if open_p >= 0 else -1
                                    if close_p > open_p:
                                        hdr = line[:open_p]
                                        hdr = re.sub(r'^define\s+', 'declare ', hdr)
                                        hdr = re.sub(r'\b(?:dso_local|dso_preemptable|weak_odr|weak|external|internal|private|linkonce_odr|available_externally|hidden|protected|local_unnamed_addr|unnamed_addr)\s+', '', hdr)
                                        params = re.sub(r'\s+%(?:[0-9A-Za-z_.$]+|"[^"]+")(?=\s*(?:,|$))', '', line[open_p + 1:close_p])
                                        seen_declares.add(fn_name)
                                        out_lines.append(f'{hdr}({params})')
                                continue
                        elif fn_name.startswith('f4fn_'):
                            # Exported owned f4fn_* functions MUST have external weak_odr linkage (even if
                            # authored inside an anonymous `namespace { ... }` in f4_decomp!) so cross-unit
                            # calls and PE .reloc vtable patching always resolve to native ARM64 code!
                            seen_def_fns.add(fn_name)
                            line = re.sub(r'^define\s+(?:internal|private|linkonce_odr|weak_odr|weak)\s+', 'define ', line)
                            line = 'define weak_odr ' + line[len('define '):]
                        else:
                            seen_def_fns.add(fn_name)
                            if fn_name in (
                                'f4mangled___2_YAPEAX_K_Z',
                                'f4mangled___3_YAXPEAX_Z',
                                'f4mangled___3_YAXPEAX_K_Z',
                                'f4mangled____U_YAPEAX_K_Z',
                                'f4mangled____V_YAXPEAX_Z',
                                'f4mangled____V_YAXPEAX_K_Z',
                            ):
                                # Never let a TU-local fake global `operator new`/`delete` (e.g. bnet's
                                # `DAT_1465a34b8` allocator hook in `f4g_142686ed0.cpp`) hijack global
                                # C++ `operator new`/`delete` across the entire linked binary!
                                line = re.sub(r'^define\s+(?:internal|private|linkonce_odr|weak_odr|weak)\s+', 'define ', line)
                                line = 'define internal ' + line[len('define '):]
                            elif not re.match(r'^define\s+(?:internal|private|linkonce_odr|weak_odr)\b', line):
                                line = 'define linkonce_odr ' + line[len('define '):]
        out_lines.append(line)

    text = '\n'.join(out_lines) + '\n'
    missing_ext: list[str] = []
    if used_pe_base and 'g_f4_pe_base' not in seen_ext_globals:
        missing_ext.append('@g_f4_pe_base = external global ptr, align 8')
    if '__ImageBase' in still_referenced_pe and '__ImageBase' not in defined_syms and '__ImageBase' not in seen_ext_globals:
        missing_ext.append('@__ImageBase = external global i8')
    for sym in sorted(still_referenced_pe):
        if sym != '__ImageBase' and sym not in defined_syms and sym not in seen_ext_globals and sym not in seen_declares:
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
    # Pass 1 (`clang++ -O1/-O2 -S -emit-llvm`) already ran IR optimization per isolated
    # `f4m_*` namespace. Disable pass-2 IR passes (`-Xclang -disable-llvm-passes`) while
    # keeping `-O1`/`-O2` ARM64 backend codegen so LLVM never runs InstCombine/Inliner
    # across intra-TU `@f4fn_*` calls whose decompiled arity differs (e.g. 0-arg JMP thunks
    # like `f4fn_141baaee0` called with 3 args from `f4fn_141baaf90`).
    cmd = [
        'clang',
        '-target', f'arm64-apple-macos{deploy_target}',
        opt_level,
        '-Xclang', '-disable-llvm-passes',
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
