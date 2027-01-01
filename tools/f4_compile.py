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
    h.update(b'macfo4-arm64-v19-full27k\0')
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
                # exported `?A0x` f4_decomp functions (e.g. LooseFileStream::DoRead/DoReadAt/DoSeek)!
                # Match both line-start and inline `namespace {` (e.g. `namespace BSResource { namespace { ... } }`).
                mod_txt = _re.sub(
                    r'(?<![A-Za-z0-9_])namespace(\s*\{)',
                    r'namespace __f4_anon_compat_ {} using namespace __f4_anon_compat_; namespace __f4_anon_compat_\1',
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
            if 'struct FileInfo_141b86150' in mod_txt and 'uint32_t version;' in mod_txt:
                # BSSystemFile::DoGetInfo (0x141b47cf0) writes 8-byte `uint64_t uiFileSize` at +0x18;
                # `FileInfo_141b86150` typed +0x18 as 4-byte `uint32_t version`, overflowing onto saved x24!
                mod_txt = _re.sub(
                    r'(struct\s+FileInfo_141b86150\s*\{[^}]*?uint32_t\s+version\s*;)',
                    r'\1\n    uint32_t versionHigh;',
                    mod_txt,
                    count=1,
                )
            if 'BSResourceNiBinaryStream_141b93d00::FUN_141b93d00' in mod_txt and 'void BSResourceNiBinaryStream_141b93d00::FUN_141b93d00(' in mod_txt:
                # NiBinaryStream::DoRead (0x141b93d00) must return `bytesRead` in x0/rax!
                # f4_decomp's staging unit omitted the return value (relying on MSVC x86-64 leaving bytesRead in rax),
                # which caused Clang ARM64 to return ErrorCode=0 as bytesRead and break every .nif/.bgem stream read!
                mod_txt = mod_txt.replace(
                    'virtual void FUN_141b93d00(void* buffer, uint64_t size);',
                    'virtual uint64_t FUN_141b93d00(void* buffer, uint64_t size);',
                    1,
                ).replace(
                    'void BSResourceNiBinaryStream_141b93d00::FUN_141b93d00(void* buffer, uint64_t size)',
                    'uint64_t BSResourceNiBinaryStream_141b93d00::FUN_141b93d00(void* buffer, uint64_t size)',
                    1,
                ).replace(
                    '        status = result;\n    }\n}',
                    '        status = result;\n    }\n    return bytesRead;\n}',
                    1,
                )
                unit = dict(unit)
                unit['functions'] = [
                    {**fn, 'symbol': fn.get('symbol', '').replace(
                        '?FUN_141b93d00@BSResourceNiBinaryStream_141b93d00@f4m_141b93d00@@UEAAXPEAX_K@Z',
                        '?FUN_141b93d00@BSResourceNiBinaryStream_141b93d00@f4m_141b93d00@@UEAA_KPEAX_K@Z',
                    )}
                    for fn in unit.get('functions', [])
                ]
            if 'uint64_t FUN_140046b70(uint64_t, uint64_t, uint64_t);' in mod_txt:
                # FormatFixedString260 (0x140046b70) is variadic (uses va_start); on Darwin ARM64
                # variadic arguments MUST be passed on the stack rather than in x2..x7!
                mod_txt = mod_txt.replace(
                    'uint64_t FUN_140046b70(uint64_t, uint64_t, uint64_t);',
                    'extern "C" uint64_t f4fn_140046b70(uint64_t, uint64_t, ...);\n'
                    'static inline uint64_t FUN_140046b70(uint64_t a, uint64_t b, uint64_t c) { return f4fn_140046b70(a, b, c); }',
                )
            if 'struct AtomicOpsRaw : public AtomicOpsRawBase' in mod_txt and 'struct AtomicOpsRawBase' not in mod_txt and 'class AtomicOpsRawBase' not in mod_txt:
                mod_txt = _re.sub(
                    r'(template\s*<[^>\n]+>\s*\n)?([ \t]*struct\s+AtomicOpsRaw\s*:\s*public\s+AtomicOpsRawBase)',
                    r'struct AtomicOpsRawBase {};\n\1\2',
                    mod_txt,
                    count=1,
                )
            if 'FUN_1420c6790();' in mod_txt and _re.search(r'(?m)^(?:extern\s+)?void\s+FUN_1420c6790\s*\(\s*(?:void)?\s*\)\s*;', mod_txt):
                # RefCountBaseGC<328>::ReleaseInternal (0x1420c6790) takes `this` in rcx/x0; Ghidra
                # decompilations of SPtr::SetPtr/Release emitted 0-arg `FUN_1420c6790()` relying on
                # MSVC x86-64 leaving the decremented pointer in rcx. Pass the object pointer explicitly!
                new_txt = _re.sub(
                    r'(\*\(uint32_t\s*\*\)\s*\(([^()+\n]+?)\s*\+\s*0x20\)\s*=[^\n;]*;\s*\n[ \t]*)FUN_1420c6790\(\);',
                    r'\1::f4fn_1420c6790((unsigned long long)(\2));',
                    mod_txt,
                )
                new_txt = _re.sub(
                    r'(--([A-Za-z_]\w*)->(?:refCount|counter);\s*)FUN_1420c6790\(\);',
                    r'\1::f4fn_1420c6790((unsigned long long)(\2));',
                    new_txt,
                )
                new_txt = _re.sub(
                    r'(([A-Za-z_]\w*)->flags\s*=\s*flags\s*-\s*1;\s*\n[ \t]*)FUN_1420c6790\(\);',
                    r'\1::f4fn_1420c6790((unsigned long long)(\2));',
                    new_txt,
                )
                if new_txt != mod_txt:
                    mod_txt = 'extern "C" void f4fn_1420c6790(unsigned long long);\n' + new_txt
            if 'class LoadTaskDataBase : public RefCountBase<' in mod_txt and 'class RefCountImplCore\n{\nprotected:\n    int    RefCount;\n};' in mod_txt:
                # Real Scaleform::RefCountImplCore has `virtual ~RefCountImplCore()`, making it
                # the primary polymorphic base of LoadTaskData (so TagMemAllocator sits at +0x10,
                # not shifted to +0x18 by a derived vfptr + alignment padding in GFx_ImportLoader).
                mod_txt = mod_txt.replace(
                    'class RefCountImplCore\n{\nprotected:\n    int    RefCount;\n};',
                    'class RefCountImplCore\n{\npublic:\n    virtual ~RefCountImplCore();\nprotected:\n    int    RefCount;\n};',
                )
            if 'StringDataPtr FUN_1421a8850(const unsigned char*& cp, uint64_t size)' in mod_txt:
                # Real Scaleform::StringDataPtr has a user-defined constructor, making it non-POD so
                # both Win64 x86-64 and aarch64-pc-windows-msvc return it via hidden `sret` in x0
                # (matching callers like FUN_1421b0770 and ReadStringPtr<unsigned char>).
                mod_txt = mod_txt.replace(
                    'class StringDataPtr {\npublic:\n    const unsigned char* data;\n    uint64_t length;\n};',
                    'class StringDataPtr {\npublic:\n    const unsigned char* data;\n    uint64_t length;\n    StringDataPtr() {}\n};',
                    1,
                )
            if 'class TreeRoot : public TreeContainer' in mod_txt and 'Color    BGColor;' in mod_txt and 'f4fn_1420f7e30' not in mod_txt:
                # Delegate TreeRoot::NodeData() to Fallout4.exe's real 0x1420f7e30 constructor so
                # the object gets the complete 10-slot patched PE vtable (DAT_142eb4580, including
                # PropagateUp/ConstructCopy/CopyTo/Destroy/ReleaseNodes) instead of a truncated TU vtable!
                mod_txt = 'extern "C" void* f4fn_1420f7e30(void*);\n' + mod_txt.replace(
                    '        Viewport VP;\n        Color    BGColor;\n    };',
                    '        Viewport VP;\n        Color    BGColor;\n'
                    '        NodeData() { ::f4fn_1420f7e30(this); }\n    };',
                    1,
                )
            if 'class ShapeDataInterface : public RefCountBase<' in mod_txt and 'virtual void Rewind() const ;' in mod_txt and 'GetStartingPos() const = 0;' not in mod_txt:
                # Restore exact Fallout4.exe 1.10.163 ShapeDataInterface vtable slots 6, 8, 9
                # (GetStartingPos, ReadPathInfo, ReadEdge) so `new ConstShapeNoStyles` in FontData::Read
                # emits the exact 16-slot vtable matching ShapeDataBase::ComputeBound & GlyphCache!
                mod_txt = mod_txt.replace(
                    '    virtual void Rewind() const ;\n    virtual void SkipPathData(ShapePosInfo* pos) const;',
                    '    virtual unsigned GetStartingPos() const = 0;\n'
                    '    virtual void Rewind() const ;\n'
                    '    virtual ShapePathType ReadPathInfo(ShapePosInfo* pos, float* coord, unsigned* styles) const = 0;\n'
                    '    virtual PathEdgeType ReadEdge(ShapePosInfo* pos, float* coord) const = 0;\n'
                    '    virtual void SkipPathData(ShapePosInfo* pos) const;',
                    1,
                )
            if 'extern unsigned int DAT_141615900_pow2(unsigned int);' in mod_txt and 'f4fn_141615900' not in mod_txt:
                # f4g_141610df0.cpp's inline BSTScatterTableBase(aSize) leaves `pThreadScrapHeap`
                # uninitialized (stack garbage) and calls placeholder DAT_141615900_* helpers,
                # causing ScrapHeap::Allocate to crash on a stack address. Forward ctor/dtor to
                # Fallout4.exe's compiled byte-exact 0x141615900 / 0x141616a60 implementations!
                mod_txt = (
                    'extern "C" void f4fn_141615900(void*, unsigned int);\n'
                    'extern "C" void f4fn_141616a60(void*);\n'
                    + mod_txt.replace(
                        '    unsigned int sz = aSize ? DAT_141615900_pow2(aSize) : 8;\n'
                        '    if (sz < 8) sz = 8;\n'
                        '    uiSize = sz; uiFree = sz; uiLastFree = 0;\n'
                        '    pTerminator = reinterpret_cast<EntryType*>(DAT_sentinel);\n'
                        '    pTable = AllocEntries(sz);\n'
                        '    if (pTable) for (unsigned int i = 0; i < sz; ++i) pTable[i].pNext = 0;',
                        '    ::f4fn_141615900(this, aSize);',
                        1,
                    ).replace(
                        '    if (pTable)\n    {\n        EntryType* pTerm = pTerminator;',
                        '    ::f4fn_141616a60(this);\n    return;\n    if (pTable)\n    {\n        EntryType* pTerm = pTerminator;',
                        1,
                    )
                )
            if 'bhkWorld::bhkWorld(const hknpWorldCinfo &arhknpWInfo)' in mod_txt and '    Init(arhknpWInfo);\n' in mod_txt:
                # f4blk_141d60000_e_f4.cpp declares only 2 virtual slots on bhkWorld (~bhkWorld, Init),
                # whereas bhkWorld's retargeted PE vtable (0x142e3d568) has NiObject's ~40 slots before Init.
                # MSVC devirtualizes `Init(arhknpWInfo)` inside the ctor to 0x141d712c0; qualify it for Clang!
                mod_txt = mod_txt.replace(
                    '    Init(arhknpWInfo);\n',
                    '    bhkWorld::Init(arhknpWInfo);\n',
                    1,
                )
            if 'class bhkWorld {\npublic:\n  virtual ~bhkWorld();\n  unsigned refCount;\n  hkRefPtr<hkTaskQueue> spTaskQueue;' in mod_txt:
                # f4blk_141d70000_1_o2.cpp (bhkWorld::Init 0x141d712c0) omitted the NiObject primary base
                # class while declaring 16-byte-aligned `hkVector4f Origin`. Under MSVC ABI, an align(16)
                # class without a polymorphic base aligns fields after vfptr to +0x10 instead of +0x08,
                # shifting `spTaskQueue` (+0x10 -> +0x18) and `spWorldNP` (+0x60 -> +0x70), breaking
                # both bhkWorld::bhkWorld (0x141d6e1c0) and TESObjectCELL::CreateWorld (0x1403c5280)!
                mod_txt = mod_txt.replace(
                    'class bhkWorld {\npublic:\n  virtual ~bhkWorld();\n  unsigned refCount;\n',
                    'class _F4BhkwNiObjectBase {\npublic:\n  virtual ~_F4BhkwNiObjectBase();\n  unsigned refCount;\n};\n'
                    'class bhkWorld : public _F4BhkwNiObjectBase {\npublic:\n  virtual ~bhkWorld();\n',
                    1,
                )
            if 'typedef std::aligned_storage<4736, 8>::type ProcessQueue;' in mod_txt and '__declspec(align(128)) ProcessQueue PostProcessQueue;' in mod_txt:
                # f4blk_141ca0000_4_o2.cpp (IOManager::OnProcessResources 0x141ca4660) declares
                # `virtual ~IOManager()` on a class with no polymorphic base plus `align(128)` on
                # PostProcessQueue. Under MSVC ABI that pads 120 bytes after vfptr, shifting
                # `ResourceDBA` from +0x1380 to +0x1400 (reading `pLoadQueuedPriorityCallback`!).
                # Use explicit 0x48-byte queue alignment pad so PostProcessQueue=+0x100, ResourceDBA=+0x1380!
                mod_txt = mod_txt.replace(
                    '    __declspec(align(128)) ProcessQueue PostProcessQueue;',
                    '    char _f4_qpad[0x48];\n    ProcessQueue PostProcessQueue;',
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
            need_ns_op_new = "'operator new' cannot be declared inside a namespace" in stderr_txt or "'operator delete' cannot be declared inside a namespace" in stderr_txt
            need_global_spec = (
                'must occur at global scope' in stderr_txt
                or ("cannot be declared inside a namespace" in stderr_txt and not need_ns_op_new)
            )
            need_deleted_dtor = (
                'cannot override a non-deleted function' in stderr_txt
                or "no suitable member 'operator delete'" in stderr_txt
            )
            need_enum_fixed = 'enumeration previously declared with fixed underlying type' in stderr_txt
            need_dep_template = 'reference to non-static member function must be called' in stderr_txt
            tmpl_spec_lines = {int(n) for n in _re.findall(r":(\d+):\d+: error: template specialization requires 'template<>'", stderr_txt)}
            ptr_zero_lines = {int(n) for n in _re.findall(r':(\d+):\d+: error: ordered comparison between pointer and zero', stderr_txt)}
            need_func_cast = "expected '(' for function-style cast" in stderr_txt or ("expected ')'" in stderr_txt and "__int64(" in compile_src.read_text(encoding='utf-8', errors='replace'))
            need_dat_restrict = '__restrict' in stderr_txt and 'discards qualifiers' in stderr_txt
            need_rcast_const = 'reinterpret_cast from' in stderr_txt and 'casts away qualifiers' in stderr_txt
            need_const_iter = 'expected class name' in stderr_txt and 'ConstIterator' in stderr_txt
            need_range_base = 'expected class name' in stderr_txt and 'class RangeData : public Range' in stderr_txt
            need_stdarg = "unknown type name 'va_list'" in stderr_txt
            need_abs64 = "use of undeclared identifier '_abs64'" in stderr_txt
            need_exc_spec = (
                'target exception specification is not superset of source' in stderr_txt
                or ('incompatible function pointer types assigning to' in stderr_txt and 'throw()' in stderr_txt)
            )
            need_spec_after_inst = 'explicit specialization of' in stderr_txt and 'after instantiation' in stderr_txt
            need_cstring = any(
                f"use of undeclared identifier '{fn}'" in stderr_txt
                for fn in ('memset', 'memcpy', 'memmove', 'memcmp', 'strlen', 'strcmp', 'strncmp', 'strcpy', 'strncpy', 'strcat', 'strstr', 'strchr', 'strrchr')
            )
            conflicting_dats = list(dict.fromkeys(
                _re.findall(r"declaration of '(DAT_[0-9a-fA-F]+)' with C language linkage conflicts with declaration in global scope", stderr_txt)
            ))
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
            if need_anon or conflicting_externs or conflicting_dats or missing_tmpls or need_global_spec or need_deleted_dtor or need_enum_fixed or need_dep_template or tmpl_spec_lines or ptr_zero_lines or need_func_cast or need_dat_restrict or need_rcast_const or need_const_iter or need_range_base or need_stdarg or need_abs64 or need_exc_spec or need_spec_after_inst or need_cstring or need_ns_op_new or rvalue_types or temp_param_names or lvalue_fn_names:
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
                            def _tls_compat(m):
                                ret_t = _re.sub(r'\s+', ' ', m.group(2)).strip()
                                has_extra = bool(m.group(4))
                                is_void_ptr = ret_t.replace(' ', '') in ('void*', 'LPVOID', 'PVOID')
                                in_ns = 'namespace f4m_' in patched_src[:m.start()]
                                if not has_extra and is_void_ptr:
                                    return f'{m.group(1)} /* [MacFO4 compat: declared by wincompat] */'
                                if in_ns:
                                    return (
                                        f'{m.group(1)} static inline {ret_t} TlsGetValue(unsigned long _f4_a0, ...) '
                                        f'{{ return ({ret_t})::TlsGetValue(_f4_a0); }}'
                                    )
                                if has_extra:
                                    return (
                                        f'{m.group(1)} static inline {ret_t} TlsGetValue(unsigned long _f4_a0, void*, void* = 0) '
                                        f'{{ return ({ret_t})::TlsGetValue(_f4_a0); }}'
                                    )
                                return f'{m.group(1)} /* [MacFO4 compat: declared by wincompat] */'
                            patched_src = _re.sub(
                                r'(?m)(^|;)[ \t]*(?:extern\s+"C"\s*)?(?:__declspec\(dllimport\)\s*)?([A-Za-z_][\w: ]*\s*\*?)\s+(?:__stdcall\s+|_stdcall\s+|WINAPI\s+)?TlsGetValue\s*\(\s*([^,);]+)\s*(?:,\s*([^,);]+)\s*(?:,\s*([^,);]+)\s*)?)?\)\s*;',
                                _tls_compat,
                                patched_src,
                            )
                        patched_src = _re.sub(
                            rf'(?m)(^|;)[ \t]*(?:extern(?:\s+"C")?\s+|__declspec\(dllimport\)\s+)[^\n;={{}}]*\b{esc_cfn}\s*\([^;=]*\)\s*;',
                            r'\1 /* [MacFO4 compat: declared by wincompat] */',
                            patched_src,
                        )
                        patched_src = _re.sub(
                            rf'(?m)(^|;)[ \t]*(?:void|int|unsigned|long|short|char|bool|uint\d+_t|int\d+_t|size_t|BOOL|DWORD|LONG|HANDLE|HMODULE|HWND|LPVOID|HRESULT|LSTATUS)\s*\*?\s*(?:__stdcall\s+|_stdcall\s+|__cdecl\s+|WINAPI\s+)?\b{esc_cfn}\s*\([^;=]*\)\s*;',
                            r'\1 /* [MacFO4 compat: declared by wincompat] */',
                            patched_src,
                        )
                if need_anon:
                    patched_src = _re.sub(
                        r'(?<![A-Za-z0-9_])namespace(\s*\{)',
                        r'namespace __f4_anon_compat_ {} using namespace __f4_anon_compat_; namespace __f4_anon_compat_\1',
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
                    # Prefer surgically hoisting ONLY the reported global-scope template specializations
                    # (`error: class template specialization of 'Foo' must occur at global scope`) out
                    # of their enclosing `namespace f4m_<hex>` via close/reopen, qualifying any local
                    # types from `f4m_<hex>` inside the hoisted specialization so ALL function/symbol
                    # mangled names keep their exact `@f4m_<hex>@` namespace qualification!
                    hoisted = False
                    ns_re = _re.compile(r'(?m)^[ \t]*namespace\s+(f4m_[0-9a-fA-F]+)\s*\{')
                    ns_matches = list(ns_re.finditer(patched_src))
                    global_specs = list(dict.fromkeys(
                        _re.findall(r"template specialization of '([A-Za-z_]\w*)' must occur at global scope", stderr_txt)
                    ))
                    if ns_matches and global_specs:
                        new_p = patched_src
                        for gspec in global_specs:
                            hdr_re = _re.compile(
                                rf'(?m)^[ \t]*template\s*<\s*>\s*(?:class|struct)\s+{_re.escape(gspec)}\s*<([^>\n]+)>\s*\{{'
                            )
                            pos = 0
                            while True:
                                hm = hdr_re.search(new_p, pos)
                                if not hm:
                                    break
                                # Find the immediately enclosing `namespace f4m_<hex>` before hm.start()
                                enc_ns = None
                                for nm in ns_re.finditer(new_p, 0, hm.start()):
                                    enc_ns = nm
                                if not enc_ns:
                                    pos = hm.end()
                                    continue
                                ns_name = enc_ns.group(1)
                                between = new_p[enc_ns.end():hm.start()]
                                if _re.search(rf'(?m)^\}}[ \t]*//[ \t]*namespace\s+{_re.escape(ns_name)}\b', between):
                                    pos = hm.end()
                                    continue
                                depth = 1
                                i = hm.end()
                                while i < len(new_p) and depth > 0:
                                    if new_p[i] == '{':
                                        depth += 1
                                    elif new_p[i] == '}':
                                        depth -= 1
                                    i += 1
                                while i < len(new_p) and new_p[i] in ' \t\r\n':
                                    i += 1
                                if i < len(new_p) and new_p[i] == ';':
                                    i += 1
                                if depth == 0:
                                    spec_body = new_p[hm.start():i]
                                    # Qualify local types declared inside `ns_name` prior to this specialization
                                    # (e.g., `BSPathingRequest`, `MovementMessage`) directly as `ns_name::Type`.
                                    local_types = set(_re.findall(r'\b(?:struct|class|enum)\s+([A-Za-z_]\w*)\b', between))
                                    local_types.update(_re.findall(r'\btypedef\s+[^;{}]+?\b([A-Za-z_]\w*)\s*;', between))
                                    local_types.discard(gspec)
                                    for lt in sorted(local_types, key=len, reverse=True):
                                        if lt in spec_body:
                                            spec_body = _re.sub(
                                                rf'(?<![A-Za-z0-9_:.>~])\b{_re.escape(lt)}\b',
                                                f'{ns_name}::{lt}',
                                                spec_body,
                                            )
                                    repl = f'}} // pause {ns_name}\n{spec_body}\nnamespace {ns_name} {{'
                                    new_p = new_p[:hm.start()] + repl + new_p[i:]
                                    pos = hm.start() + len(repl)
                                else:
                                    pos = hm.end()
                        if new_p != patched_src:
                            patched_src = new_p
                            hoisted = True
                    if not hoisted and len(ns_matches) == 1:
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
                    # Under MSVC 2012, defining member placement `operator delete(void*, ...)` did not
                    # delete an inherited virtual destructor; restore 1-arg `operator delete(void*)`
                    # ONLY inside class bodies that don't already declare 1-arg `operator delete(void*)`.
                    def _add_1arg_delete(m):
                        if m.group(1):
                            return m.group(0)
                        ctx = patched_src[max(0, m.start() - 300):m.start()]
                        if _re.search(r'operator\s+delete\s*\(\s*void\s*\*\s*[A-Za-z_0-9]*\s*\)', ctx):
                            return m.group(0)
                        return m.group(2) + '\n    static void operator delete(void*) {}'
                    patched_src = _re.sub(
                        r'(inline\s+)?((?:static\s+)?void\s+operator\s+delete\s*\(\s*void\s*\*\s*[A-Za-z_0-9]*\s*,[^)]*\)\s*(?:\{[^}]*\}|;))',
                        _add_1arg_delete,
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
                if tmpl_spec_lines:
                    # MSVC 2012 allowed explicit member/ctor specializations without leading `template<>`;
                    # insert `template<> ` ONLY on the exact declaration lines reported by Clang.
                    t_lines = patched_src.splitlines()
                    for ln_no in tmpl_spec_lines:
                        if 1 <= ln_no <= len(t_lines) and not t_lines[ln_no - 1].lstrip().startswith('template'):
                            t_lines[ln_no - 1] = 'template<> ' + t_lines[ln_no - 1]
                    patched_src = '\n'.join(t_lines) + '\n'
                if ptr_zero_lines:
                    # MSVC 2012 allowed `ptr > 0` (meaning `ptr != 0`); rewrite ONLY on reported error lines.
                    p_lines = patched_src.splitlines()
                    for ln_no in ptr_zero_lines:
                        if 1 <= ln_no <= len(p_lines):
                            p_lines[ln_no - 1] = _re.sub(r'>\s*0\b', '!= 0', p_lines[ln_no - 1], count=1)
                    patched_src = '\n'.join(p_lines) + '\n'
                if need_func_cast:
                    # MSVC 2012 allowed multi-word function-style casts like `unsigned char(v)` / `unsigned __int64(1)`.
                    patched_src = _re.sub(
                        r'\b(unsigned|signed)\s+(char|short|int|long|__int64)\s*\(',
                        r'(\1 \2)(',
                        patched_src,
                    )
                if need_rcast_const:
                    # MSVC 2012 allowed `reinterpret_cast<FnPtr>(const void*)` without const_cast.
                    # Wrap in outer parens so postfix call `(this)` binds to the cast result, not the operand.
                    patched_src = _re.sub(
                        r'reinterpret_cast<([^>\n]+)>\(([^)\n]+)\)',
                        r'((\1)(\2))',
                        patched_src,
                    )
                if need_dat_restrict:
                    # Strip `__restrict` only on `extern ... DAT_*` globals (preserving function parameter ABI).
                    patched_src = _re.sub(
                        r'(extern\s+[^;\n]*?)\b__restrict\b([^;\n]*\bDAT_[0-9a-fA-F]+)',
                        r'\1\2',
                        patched_src,
                    )
                if need_const_iter:
                    patched_src = patched_src.replace(
                        'struct Iterator : public ConstIterator',
                        'struct ConstIterator {}; struct Iterator : public ConstIterator',
                    )
                if need_range_base:
                    patched_src = patched_src.replace(
                        'template <class T>\nclass RangeData : public Range',
                        'class Range { public: __int64 Index; unsigned __int64 Length; };\ntemplate <class T>\nclass RangeData : public Range',
                    )
                if need_stdarg:
                    patched_src = '#include <stdarg.h>\n' + patched_src
                if need_abs64:
                    patched_src = 'static inline long long _abs64(long long _v) { return _v < 0 ? -_v : _v; }\n' + patched_src
                if need_exc_spec:
                    patched_src = _re.sub(r'\)\s*throw\s*\(\s*\)\s*;', ');', patched_src)
                if need_spec_after_inst:
                    # MSVC 2012 allowed defining an explicit member specialization after a class body
                    # that implicitly instantiated it; forward-declare the specialization before the class.
                    for fn_sp in dict.fromkeys(_re.findall(r"explicit specialization of '([A-Za-z_]\w*)' after instantiation", stderr_txt)):
                        m_sp = _re.search(
                            rf'(?m)^[ \t]*(template\s*<\s*>\s*(?:inline\s+)?[^\n{{;]+::{_re.escape(fn_sp)}\s*\([^\n{{;]*\)\s*(?:const)?)\s*\n?\s*\{{',
                            patched_src,
                        )
                        if m_sp:
                            fwd_decl = m_sp.group(1).strip() + ';\n'
                            # Insert before the class/struct preceding the specialization
                            inst_m = _re.search(r':(\d+):\d+: note: implicit instantiation first required here', stderr_txt)
                            if inst_m:
                                inst_ln = int(inst_m.group(1))
                                plines = patched_src.splitlines(True)
                                ins_idx = max(0, inst_ln - 1)
                                while ins_idx > 0 and not _re.match(r'^(?:class|struct)\s+[A-Za-z_]', plines[ins_idx]):
                                    ins_idx -= 1
                                plines.insert(ins_idx, fwd_decl)
                                patched_src = ''.join(plines)
                if need_cstring:
                    patched_src = '#include <string.h>\n' + patched_src
                if need_ns_op_new:
                    patched_src = '#include <new>\n' + _re.sub(
                        r'(?m)^[ \t]*(?:inline\s+)?void\s*\*?\s*(?:__cdecl\s+)?operator\s+(?:new|delete)\s*\([^;\n{}]*\)\s*(?:\{[^}]*\}|;)',
                        '/* [MacFO4 compat: use global placement new/delete from <new>] */',
                        patched_src,
                    )
                if conflicting_dats:
                    for dsym in conflicting_dats:
                        patched_src = _re.sub(
                            rf'(?m)^[ \t]*extern\s+(?:"C"\s+)?[^\n;={{}}]*\b{_re.escape(dsym)}\b[^\n;]*;',
                            f'using ::{dsym};',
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
