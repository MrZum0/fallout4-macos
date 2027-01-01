#!/usr/bin/env python3
"""Generates the native ARM64 function dispatch table (`f4_func_table.c`),
auto-traced Win32 import fallbacks (`f4_winimp_*`), and residual module-level
PE data binding slots from a `f4_compile.py` manifest.

Handles arbitrary archive sizes (including all 27,045 f4_decomp units) by chunking
`nm -g` invocations so we never exceed macOS ARG_MAX!
"""
from __future__ import annotations
import argparse
import json
import re
import subprocess
from pathlib import Path

RE_ADDR_SYM = re.compile(r'^(f4dat|f4imp)_([0-9a-fA-F]+)$')

# Fallout 4 PC 1.10.163 linker-generated 6-byte IAT jump thunks (0x142936c00..0x1429380ff).
# f4_decomp does not emit separate C++ functions for these 6-byte `jmp [__imp_...]` thunks,
# so we bind each thunk directly to macOS libSystem / f4_shim_* via a 1-instruction ARM64
# tail branch (`b _target`) that preserves all integer, FP/SIMD, and vararg registers!
F4_PE_IAT_THUNKS: dict[str, str] = {
    'f4fn_142936c62': '___RTDynamicCast',
    'f4fn_142936c74': '_f4_shim__stricmp',
    'f4fn_142936c7a': '_cosf',
    'f4fn_142936c80': '_sinf',
    'f4fn_142936c86': '_atoi',
    'f4fn_142936c8c': '_f4_shim__strnicmp',
    'f4fn_142936c92': '_strncmp',
    'f4fn_142936d0e': '_f4_shim_strcpy_s',
    'f4fn_142936d2c': '_strchr',
    'f4fn_142936d32': '_strstr',
    'f4fn_142936d38': '_memset',
    'f4fn_142936d3e': '_memcmp',
    'f4fn_142936d44': '_memcpy',
    'f4fn_142936d4a': '_f4_shim_strncpy_s',
    'f4fn_142936d50': '_fmodf',
    'f4fn_142936d68': '_strrchr',
    'f4fn_142936d6e': '_memmove',
    'f4fn_142936d86': '_f4_shim__errno',
    'f4fn_142936d92': '_powf',
    'f4fn_142936d98': '_isalpha',
    'f4fn_142936d9e': '_f4_shim_strtok_s',
    'f4fn_142936db0': '_printf',
    'f4fn_142936db6': '_isspace',
    'f4fn_142936dc2': '_fflush',
    'f4fn_142936dec': '_fwrite',
    'f4fn_142936e16': '_strcmp',
    'f4fn_142936e1c': '_f4_shim__time64',
    'f4fn_142936e22': '_atan2f',
    'f4fn_142936e28': '_acosf',
    'f4fn_142936e2e': '_atanf',
    'f4fn_142936e34': '_tanf',
    'f4fn_142936e40': '_expf',
    'f4fn_142936e46': '_isdigit',
    'f4fn_142936e4c': '_atof',
    'f4fn_142936e64': '_asinf',
    'f4fn_142936e6a': '_logf',
    'f4fn_142936e90': '_strtod',
    'f4fn_142936e9c': '_strtol',
    'f4fn_14293764e': '_modf',
    'f4fn_142937654': '_f4_shim___iob_func',
    'f4fn_14293765a': '_fprintf',
    'f4fn_142937666': '_free',
    'f4fn_14293766c': '_malloc',
    'f4fn_142937684': '_f4_shim__CxxThrowException',
    'f4fn_14293768a': '_f4_shim___CxxFrameHandler3',
    'f4fn_1429377c0': '_f4_shim___security_check_cookie',
    'f4fn_14293781c': '_fread',
    'f4fn_142937822': '_fseek',
    'f4fn_142937828': '_ftell',
    'f4fn_14293783a': '_longjmp',
    'f4fn_142937876': '_rand',
    'f4fn_14293787c': '_srand',
    'f4fn_1429378ee': '_f4_shim__vsnprintf_s',
    'f4fn_142937918': '_log10f',
    'f4fn_14293791e': '_sinhf',
    'f4fn_142937a38': '_cos',
    'f4fn_142937a3e': '_sin',
    'f4fn_142937a44': '_floorf',
    'f4fn_142937a9e': '_isxdigit',
    'f4fn_142937ab0': '_f4_shim__itoa_s',
    'f4fn_142937ab6': '_atan2',
    'f4fn_142937abc': '_floor',
    'f4fn_142937ac2': '_fmod',
    'f4fn_142937ac8': '_sqrt',
    'f4fn_142937ace': '_sqrtf',
    'f4fn_142937ae0': '_f4_shim__ftime64',
    'f4fn_142937ae6': '_acos',
    'f4fn_142937aec': '_asin',
    'f4fn_142937af2': '_atan',
    'f4fn_142937afe': '_exp',
    'f4fn_142937b04': '_log',
    'f4fn_142937b0a': '_pow',
    'f4fn_142937b10': '_tan',
    'f4fn_142937b16': '_wcscoll',
    'f4fn_142937b40': '_f4_shim__gmtime64',
    'f4fn_142937bf6': '_f4_shim__lock',
    'f4fn_142937bfc': '_f4_shim__unlock',
    'f4fn_142937c08': '_f4_shim___dllonexit',
    'f4fn_142937c1a': '_f4_shim___security_check_cookie',
    'f4fn_142937c76': '_f4_shim___crtGetShowWindowMode',
    'f4fn_142937c7c': '_f4_shim__amsg_exit',
    'f4fn_142937ebc': '_f4_shim__initterm_e',
    'f4fn_142937ec2': '_f4_shim__initterm',
    'f4fn_142937ece': '_f4_shim___security_check_cookie',
    'f4fn_142937fe8': '_f4_shim_GFSDK_SSAO_CreateContext_D3D11',
    'f4fn_142937fee': '_f4_shim_D3D11CreateDeviceAndSwapChain',
    'f4fn_142937ff4': '_f4_shim_CreateDXGIFactory',
    # Key cross-unit C++ aliases when a caller's unit.json omits a symbol's PE address
    'f4mangled__Allocate_MemoryManager__QEAAPEAX_KI_N_Z': '_f4fn_141b0efd0',
    'f4mangled__GetThreadScrapHeap_MemoryManager__QEAAPEAVScrapHeap__XZ': '_f4fn_141b0e470',
    'f4mangled__InsertUninitialized_BSTArrayBase__QEAA_NAEBUIAllocatorFunctor_1_PEAXIII_Z': '_f4fn_141b10e10',
    'f4mangled__AddUninitialized_BSTArrayBase__QEAAIAEAUIAllocatorFunctor_1_II_Z': '_f4fn_141b10d80',
    'f4mangled__AddUninitialized_BSTArrayBase__QEAAIAEBUIAllocatorFunctor_1_II_Z': '_f4fn_141b10d80',
    'f4mangled__Lock_BSSpinLock__QEAAXPEBD_Z': '_f4fn_1400244d0',
    'f4mangled__CreateDuplicateForm_TESForm__UEAAPEAV1__NPEAV__BSTHashMap_PEAVTESForm__PEAV1_UBSTDefaultScatterTable_____Z': '_f4fn_140152600',
    'f4mangled__GetTextForParsedSubTag_TESForm__UEBAPEBDAEBVBSFixedString___Z': '_f4fn_140154510',
    'f4mangled__decomposeRestAxis_hkQuaternionf__QEBAXAEBVhkVector4f__AEAV1_AEAVhkSimdFloat32___Z': '_f4fn_14169afc0',
    'f4mangled__init_hknpCapsuleShape__IEAAXAEBVhkVector4f__0_Z': '_f4fn_141658f90',
    'f4mangled__Append_SparseArray_Impl_AS3_GFx_Scaleform__QEAAXIPEBVValue_345__Z': '_f4fn_142180930',
    'f4mangled__Parse_LongFormatter_Scaleform__UEAAXAEBVStringDataPtr_2__Z': '_f4fn_1421b91b0',
    'f4mangled__ReleaseInternal___RefCountBaseGC__0BEI__AS3_GFx_Scaleform__AEBAXXZ': '_f4fn_1420c6790',
    'f4mangled__Reallocate___BSTArrayAllocatorFunctor_V__BSTSmallArrayHeapAllocator__0CAA_____UEAA_NIIIII_Z': '_f4fn_14042d790',
    'f4mangled__Reallocate___BSTArrayAllocatorFunctor_V__BSTSmallArrayHeapAllocator__0CE_____UEAA_NIIIII_Z': '_f4fn_141afa190',
    'f4mangled__ScatterFree_f4m_142821d20__YAXPEAX_Z': '_f4fn_142821d20',
    'f4mangled__UpdateInitState_MemoryManager__KAXPEADPEAI_Z': '_f4fn_141b0f450',
    # MSVC global operator new / delete / new[] / delete[] -> Fallout 4's real MemoryManager
    # (0x1400030d0 / 0x140003110) so std::string/std::vector match engine MemoryManager frees!
    'f4mangled___2_YAPEAX_K_Z': '_f4fn_1400030d0',
    'f4mangled___3_YAXPEAX_Z': '_f4fn_140003110',
    'f4mangled___3_YAXPEAX_K_Z': '_f4fn_140003110',
    'f4mangled____U_YAPEAX_K_Z': '_f4fn_1400030d0',
    'f4mangled____V_YAXPEAX_Z': '_f4fn_140003110',
    'f4mangled____V_YAXPEAX_K_Z': '_f4fn_140003110',
    # Unmangled C libpng & Expat cross-unit refs from src/vs2010/f4c_*.c
    'png_chunk_warning': '_f4fn_14245fb00',
    'png_destroy_struct': '_f4fn_142479660',
    'XML_Parse': '_f4fn_14235a760',
    'f4mangled__GetStream_BSResourceStreamParser__UEBAPEAVNiBinaryStream__XZ': '_f4fn_1429771b0',
    'f4mangled__BufferStream___BSStreamParser_D_f4m_1421113e0__QEAA_NXZ': '_f4fn_142112f20',
    'f4mangled__BufferStream___BSStreamParser__W__AEAA_NXZ': '_f4fn_1422e7870',
    'f4mangled__IsEmpty_ShapeDataInterface_Render_Scaleform__UEBA_NXZ': '_f4fn_1420b3780',
    'f4mangled__GetFillStyleCount_ConstShapeNoStyles_GFx_Scaleform__UEBAIXZ': '_f4fn_1421f9e00',
    'f4mangled__GetStrokeStyleCount_ConstShapeNoStyles_GFx_Scaleform__UEBAIXZ': '_f4fn_1421fb930',
    'f4mangled__GetFillStyle_ConstShapeNoStyles_GFx_Scaleform__UEBAXIPEAUFillStyleType_Render_3__Z': '_f4fn_1421f9df0',
    'f4mangled__GetStrokeStyle_ConstShapeNoStyles_GFx_Scaleform__UEBAXIPEAUStrokeStyleType_Render_3__Z': '_f4fn_1421fb920',
    'f4mangled__GetStartingPos_ShapeDataBase_GFx_Scaleform__UEBAIXZ': '_f4fn_142136150',
    'f4mangled__Rewind_ShapeDataInterface_Render_Scaleform__UEBAXXZ': '_f4fn_1420cd1f0',
    'f4mangled__ReadPathInfo_ShapeDataBase_GFx_Scaleform__UEBA_AW4ShapePathType_Render_3_PEAUShapePosInfo_53_PEAMPEAI_Z': '_f4fn_14231d210',
    'f4mangled__ReadEdge_ShapeDataBase_GFx_Scaleform__UEBA_AW4PathEdgeType_Render_3_PEAUShapePosInfo_53_PEAM_Z': '_f4fn_14231c1f0',
    'f4mangled__SkipPathData_ShapeDataInterface_Render_Scaleform__UEBAXPEAUShapePosInfo_23__Z': '_f4fn_1420d5f50',
    'f4mangled__GetBoundsLocal_ShapeDataBase_GFx_Scaleform__UEBA_AV__Rect_M_Render_3_XZ': '_f4fn_142135f20',
    'f4mangled__SetBoundsLocal_ShapeDataBase_GFx_Scaleform__UEAAXAEBV__Rect_M_Render_3__Z': '_f4fn_142137130',
    'f4mangled__GetRectBoundsLocal_ShapeDataBase_GFx_Scaleform__UEBA_AV__Rect_M_Render_3_XZ': '_f4fn_142136100',
    'f4mangled__SetRectBoundsLocal_ShapeDataBase_GFx_Scaleform__UEAAXAEBV__Rect_M_Render_3__Z': '_f4fn_142137230',
    'f4mangled__Read_ConstShapeNoStyles_GFx_Scaleform__UEAA_NPEAVLoadProcess_23_W4TagType_23_I_N_Z': '_f4fn_14231ab40',
    'f4mangled___1RefCountImplCore_Scaleform__UEAA_XZ': '_f4_sf_noop',
    'f4mangled__Destruct___ConstructorMov_UAdvanceEntry_FontData_GFx_Scaleform___Scaleform__SAXPEAUAdvanceEntry_FontData_GFx_2__Z': '_f4_sf_noop',
    'f4mangled__CheckExpand___HashSetBase_PEAVResource_GFx_Scaleform__UResourcePtrHashFunc_ResourceLib_23_U4523_U__AllocatorGH_PEAVReso': '_f4_sf_resourcelib_pinset_check_expand',
    'f4mangled__SetCachedHash___HashsetEntry_PEAVResource_GFx_Scaleform__UResourcePtrHashFunc_ResourceLib_23__Scaleform__QEAAX_K_Z': '_f4_sf_noop',
    'f4mangled__Get_FallbackInner_1421016c0_Scaleform_f4m_1421016c0__UEAAPEAUResource_1421016c0_23_H_Z': '_f4_sf_statebag_vcall_get',
    'f4mangled__DAT_141615900_pow2__YAII_Z': '_f4_dat_141615900_pow2',
    'f4mangled__DAT_141615900_scrap__YAPEAXPEAVScrapHeap___K_Z': '_f4_dat_141615900_scrap',
    'f4mangled__DAT_141616a60_scrapfree__YAXPEAVScrapHeap__PEAX_Z': '_f4_dat_141616a60_scrapfree',
    'f4mangled___reserveMore_hkArrayUtil__SAXAEAVhkMemoryAllocator__PEAXH_Z': '_f4fn_1414d7200',
}

# Static PE .data/.rdata objects whose mangled symbol is occasionally omitted from an individual
# unit.json `symbols` map (e.g., Havok container allocators, SIMD constants). Bound from the live
# relocated/vtable-patched PE image during `f4_pe_bind_data_symbols()`.
F4_PE_MANGLED_DATA_BINDINGS: dict[str, tuple[int, int]] = {
    'f4mangled__s_alloc_hkContainerTempAllocator__2UAllocator_1_A': (0x14382a4c8, 8),
    'f4mangled__s_alloc_hkContainerHeapAllocator__2UAllocator_1_A': (0x14382a4d0, 8),
    'f4mangled__s_alloc_hkContainerDebugAllocator__2UAllocator_1_A': (0x14382a4d8, 8),
    'f4mangled__g_vectorfConstants__3QBT__m128__B': (0x143828450, 512),
    'f4mangled__hkVector4Comparison_maskToLastIndex__3QBEB': (0x142dcab90, 16),
    'f4mangled__hkSse_signMask_hkMath__3QBHB': (0x142db9e00, 16),
    'f4mangled__hkSse_piOver2_hkMath__3QBHB': (0x142db9e30, 16),
    'f4mangled__hkSse_floatOne_hkMath__3QBHB': (0x142db9e80, 16),
    'f4mangled__hkSse_floatTwo_hkMath__3QBHB': (0x142db9e90, 16),
    'f4mangled__hkSse_floatThree_hkMath__3QBHB': (0x142db9ea0, 16),
    'f4mangled__hkSse_floatHalf_hkMath__3QBHB': (0x142db9eb0, 16),
    'f4mangled__g_XMIdentityR3_DirectX__3UXMVECTORF32_1_B': (0x142c48f50, 16),
    'f4mangled__g_XMOne_DirectX__3UXMVECTORF32_1_B': (0x142c48f60, 16),
    'f4mangled__g_XMMask3_DirectX__3UXMVECTORI32_1_B': (0x142c49380, 16),
    'f4mangled__g_XMMask3_DirectX_f4m_1401c5350__3UXMVECTORI32_12_B': (0x142c49380, 16),
    'f4mangled__g_XMMask3_DirectX_f4m_141dce7b0__3UXMVECTORI32_12_B': (0x142c49380, 16),
    'f4mangled__g_XMMaskW_DirectX__3UXMVECTORI32_1_B': (0x142c49390, 16),
    'f4mangled__g_XMMaskW_DirectX_f4m_1401c5350__3UXMVECTORI32_12_B': (0x142c49390, 16),
    'f4mangled__g_XMMaskW_DirectX_f4m_141dce7b0__3UXMVECTORI32_12_B': (0x142c49390, 16),
    'f4mangled__hNull___BSUntypedPointerHandle__0BF__04__2V1_B': (0x1438cce04, 4),
}

# Match MSVC static data globals (@@2/@@3/@@4/??_7/??_R) while excluding global/member
# `operator new`/`delete`, function signatures (`_Z`/`_XZ`), and 12-hex hash suffixes on truncated functions.
RE_MANGLED_DATA = re.compile(r'(?<!^f4mangled_)__(?:2|3|4)[A-Z][A-Za-z0-9_]*$|___7|___R')
RE_MANGLED_FN_ACCESS = re.compile(r'__(?:Q|U|S|Y|A|I|C|M|E|G|W)[A-Z]')


def collect_unresolved_f4_symbols(
    objects: list[str],
    archive_path: Path | None = None,
) -> tuple[set[str], list[str], list[str], list[str], list[str]]:
    """Inspects compiled f4_decomp Mach-O objects (or a pre-built static archive in one pass)
    via `nm -g` and returns (defined_syms, data_syms, tls_syms, fn_syms, winimp_syms)."""
    if not objects and not (archive_path and archive_path.is_file()):
        return (set(), [], [], [], [])
    defined: set[str] = set()
    undef: set[str] = set()

    def _scan_nm(args: list[str]):
        res = subprocess.run(['nm', '-g', *args], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        for line in res.stdout.splitlines():
            parts = line.split()
            if len(parts) == 2 and parts[0] == 'U':
                undef.add(parts[1].lstrip('_'))
            elif len(parts) >= 3 and parts[1] in ('T', 'D', 'B', 'S', 'C', 'W', 'V', 'R'):
                defined.add(parts[2].lstrip('_'))

    if archive_path and archive_path.is_file():
        _scan_nm([str(archive_path)])
    else:
        chunk_size = 512
        for i in range(0, len(objects), chunk_size):
            _scan_nm(objects[i:i + chunk_size])

    missing = sorted(undef - defined)
    data_syms: list[str] = []
    tls_syms: list[str] = []
    fn_syms: list[str] = []
    winimp_syms: list[str] = []
    for sym in missing:
        if sym.startswith('f4tls_'):
            tls_syms.append(sym)
        elif sym.startswith(('f4dat_', 'f4imp_')):
            data_syms.append(sym)
        elif sym.startswith('f4_winimp_'):
            winimp_syms.append(sym)
        elif sym.startswith(('f4fn_', 'f4sym_', 'f4mangled_', 'png_', 'XML_')):
            fn_syms.append(sym)
    return (defined, data_syms, tls_syms, fn_syms, winimp_syms)


def generate_link_table(manifest: dict, out_c: Path, archive_path: Path | None = None) -> int:
    exports: dict[str, str] = manifest.get('exports', {})
    objects: list[str] = manifest.get('objects', [])
    defined_syms, data_syms, tls_syms, fn_syms, winimp_syms = collect_unresolved_f4_symbols(
        objects, archive_path=archive_path
    )
    entries = sorted(
        ((int(addr, 16), sym) for addr, sym in exports.items() if ((not objects and not archive_path) or sym in defined_syms)),
        key=lambda item: item[0],
    )

    data_bindings: list[tuple[int, str, int, int]] = []
    for sym in data_syms:
        m = RE_ADDR_SYM.match(sym)
        if m:
            is_imp = 1 if m.group(1) == 'f4imp' else 0
            va = int(m.group(2), 16)
            slot_sz = 8 if is_imp else 64
            data_bindings.append((va, sym, slot_sz, is_imp))
    data_bindings.sort(key=lambda x: x[0])

    lines = [
        '/* Auto-generated by tools/f4_link_table.py — do not edit manually. */',
        '#include <stddef.h>',
        '#include <stdint.h>',
        '#include <stdio.h>',
        '#include <string.h>',
        '',
        'extern void *f4_pe_va_to_host(uint64_t pe_va);',
        '',
        'static void f4_log_missing_stub(const char *kind, const char *name, int *logged) {',
        '    if (!*logged) {',
        '        *logged = 1;',
        '        fprintf(stderr, "[MacFO4] unimplemented %s called: %s\\n", kind, name);',
        '    }',
        '}',
        '',
        'typedef struct F4NativeFnEntry {',
        '    uint64_t pe_va;',
        '    void *native_fn;',
        '} F4NativeFnEntry;',
        '',
        'typedef struct F4PeDataBinding {',
        '    uint64_t pe_va;',
        '    void *host_slot;',
        '    size_t slot_size;',
        '    int is_import;',
        '} F4PeDataBinding;',
        '',
    ]

    for _, sym in entries:
        lines.append(f'extern void {sym}(void) __attribute__((weak));')

    if tls_syms:
        lines.append('')
        lines.append('/* Native Mach-O _Thread_local (.tls) slots referenced by f4_decomp __declspec(thread) globals */')
        for sym in tls_syms:
            lines.append(f'__attribute__((weak, aligned(16))) _Thread_local uint8_t {sym}[4096] = {{0}};')

    if data_syms:
        lines.append('')
        lines.append('/* Residual module-level PE data slots (all function-body PE data uses g_f4_pe_base + rva directly) */')
        for sym in data_syms:
            if sym.startswith('f4imp_'):
                lines.append(f'__attribute__((weak, aligned(8))) uint64_t {sym} = 0;')
            else:
                lines.append(f'__attribute__((weak, aligned(16))) uint8_t {sym}[64] = {{0}};')

    if winimp_syms:
        lines.append('')
        lines.append('/* Auto-traced stubs for Win32/CRT imports not yet implemented in f4_crt_shims/f4_win32_* */')
        for sym in winimp_syms:
            clean = sym[len('f4_winimp_'):]
            if clean in ('_fmode', '_commode', '_acmdln', '_wcmdln', '_environ'):
                lines.append(f'__attribute__((weak)) uint64_t {sym} = 0;')
            else:
                lines.append(
                    f'__attribute__((weak)) uint64_t {sym}(void) {{ '
                    f'static int _l = 0; f4_log_missing_stub("Win32 import", "{clean}", &_l); return 0; }}'
                )

    if fn_syms:
        fallback_alloc_thunks = {
            'f4mangled___2_YAPEAX_K_Z': '_malloc',
            'f4mangled___3_YAXPEAX_Z': '_free',
            'f4mangled___3_YAXPEAX_K_Z': '_free',
            'f4mangled____U_YAPEAX_K_Z': '_malloc',
            'f4mangled____V_YAXPEAX_Z': '_free',
            'f4mangled____V_YAXPEAX_K_Z': '_free',
        }
        def _resolve_thunk_target(sym: str) -> str | None:
            if sym in F4_PE_IAT_THUNKS:
                tgt = F4_PE_IAT_THUNKS[sym]
                if not tgt.startswith('_f4fn_') or tgt[1:] in defined_syms:
                    return tgt
                if sym in fallback_alloc_thunks:
                    return fallback_alloc_thunks[sym]
                return None
            if sym in fallback_alloc_thunks:
                return fallback_alloc_thunks[sym]
            if sym.startswith('f4mangled__ScatterAlloc_') and sym.endswith('__YAPEAX_K_Z'):
                return '_f4_shim_scatter_alloc'
            if sym.startswith('f4mangled___0AllocInfo_Scaleform') and sym.endswith('__QEAA_IPEBDI_Z'):
                return '_f4_sf_alloc_info_ctor'
            if '_Memory_Scaleform' in sym:
                if sym.startswith('f4mangled__AllocAutoHeap_Memory_Scaleform'):
                    return '_f4_sf_alloc_auto_heap' if 'AllocInfo' in sym else '_f4_sf_alloc_auto_heap_noinfo'
                if sym.startswith('f4mangled__AllocInHeap_Memory_Scaleform'):
                    return '_f4_sf_alloc_in_heap' if 'AllocInfo' in sym else '_f4_sf_alloc_in_heap_noinfo'
                if sym.startswith('f4mangled__Alloc_Memory_Scaleform'):
                    return '_f4_sf_alloc' if 'AllocInfo' in sym else '_f4_sf_alloc_noinfo'
                if sym.startswith('f4mangled__Realloc_Memory_Scaleform'):
                    return '_f4_sf_realloc'
                if sym.startswith('f4mangled__Free_Memory_Scaleform'):
                    return '_f4_sf_free'
            if '_AllocatorBase' in sym and 'Scaleform' in sym:
                if sym.startswith('f4mangled__Alloc___AllocatorBaseLH_'):
                    return '_f4_sf_alloc_auto_heap_noinfo'
                if sym.startswith('f4mangled__Alloc___AllocatorBaseDH_'):
                    return '_f4_sf_alloc_in_heap_noinfo'
                if sym.startswith('f4mangled__Alloc___AllocatorBaseGH_'):
                    return '_f4_sf_alloc_gh'
                if sym.startswith('f4mangled__Realloc___AllocatorBase'):
                    return '_f4_sf_realloc'
                if sym.startswith('f4mangled__Free___AllocatorBase'):
                    return '_f4_sf_free'
            if sym.startswith('f4mangled__SetMenuAndType_UIMessage_'):
                return '_f4fn_142050280' if 'f4fn_142050280' in defined_syms else None
            if 'BSTArrayAllocatorFunctor' in sym:
                if 'BSTSmallArrayHeapAllocator' in sym:
                    if sym.startswith(('f4mangled__Allocate___BSTArrayAllocatorFunctor_', 'f4mangled__Reserve___BSTArrayAllocatorFunctor_')):
                        return '_f4_bst_small_alloc'
                    if sym.startswith(('f4mangled__Reallocate___BSTArrayAllocatorFunctor_', 'f4mangled__Resize___BSTArrayAllocatorFunctor_')):
                        return '_f4_bst_small_realloc'
                    if sym.startswith('f4mangled__Deallocate___BSTArrayAllocatorFunctor_'):
                        return '_f4_bst_small_dealloc'
                elif 'BSTArrayHeapAllocator' in sym:
                    if sym.startswith(('f4mangled__Allocate___BSTArrayAllocatorFunctor_', 'f4mangled__Reserve___BSTArrayAllocatorFunctor_')):
                        return '_f4_bst_heap_alloc'
                    if sym.startswith(('f4mangled__Reallocate___BSTArrayAllocatorFunctor_', 'f4mangled__Resize___BSTArrayAllocatorFunctor_')):
                        return '_f4_bst_heap_realloc'
                    if sym.startswith('f4mangled__Deallocate___BSTArrayAllocatorFunctor_'):
                        return '_f4_bst_heap_dealloc'
            if sym.startswith('f4mangled__Reserve___ArrayDataBase_V__RangeData_V__Ptr_VTextFormat_'):
                return '_f4fn_14227fa10'
            if sym == 'f4mangled__BernsteinHashFunctionCIS_String_Scaleform__SA_KPEBX_K1_Z':
                return '_f4fn_142124630'
            if sym == 'f4mangled__SFtowlower_Scaleform__YA_W_W_Z':
                return '_towlower'
            if sym.startswith('f4mangled__GetStateAddRef_StateBag_'):
                return '_f4_sf_statebag_vcall_get'
            if sym.startswith('f4mangled__FindSlotValues_Slots_AS3_GFx_Scaleform_'):
                return '_f4fn_14209c690'
            if sym.startswith('f4mangled__ReleaseInternal_Value_AS3_GFx_Scaleform_f4m_') and sym.endswith('__AEAAXXZ'):
                return '_f4fn_1420c6890' if 'f4fn_1420c6890' in defined_syms else None
            if sym.startswith('f4mangled__IsEmpty___Hashset') and 'Scaleform' in sym:
                return '_f4_sf_hashset_entry_is_empty'
            if sym.startswith('f4mangled__SetCachedHash___HashsetCached') and 'Scaleform' in sym:
                return '_f4_sf_hashset_entry_set_cached_hash'
            if sym.startswith('f4mangled__GetCachedHash___HashsetCached') and 'Scaleform' in sym:
                return '_f4_sf_hashset_entry_get_cached_hash'
            if sym.startswith('f4mangled__Clear___Hashset') and 'Scaleform' in sym:
                return '_f4_sf_hashset_entry_clear'
            if sym.startswith('f4mangled__CheckExpand___HashSetBase_UNodePtr_FontManager_GFx_Scaleform__'):
                return '_f4_sf_fontmgr_check_expand'
            if sym == 'f4mangled__GetSize_String_Scaleform__QEBA_KXZ':
                return '_f4_sf_string_get_size'
            if sym == 'f4mangled__ToCStr_String_Scaleform__QEBAPEBDXZ':
                return '_f4_sf_string_to_cstr'
            if sym == 'f4mangled___0NoCaseKey_String_Scaleform__QEAA_AEBV12__Z':
                return '_f4_sf_nocasekey_ctor'
            if sym.startswith('f4mangled__CheckExpand___HashSetBase_PEAVResource_GFx_Scaleform__'):
                return '_f4_sf_resourcelib_pinset_check_expand'
            if sym.startswith('f4mangled__GetStatesAddRef_StateBag_GFx_Scaleform_'):
                return '_f4_sf_statebag_vcall_get_states'
            if sym.startswith('f4mangled___0EntryData_ContextImpl_Render_Scaleform'):
                return '_f4_sf_entry_data_ctor'
            if sym.startswith('f4mangled___3__RefCountBaseStatImpl_') and 'Scaleform' in sym:
                return '_f4_sf_free'
            if sym.startswith('f4mangled__IsMovable___ConstructorMov_') and sym.endswith('__SA_NXZ'):
                return '_f4_sf_return_true'
            if sym in (
                'f4mangled__Destruct___ConstructorMov_D_Scaleform__SAXPEAD_Z',
                'f4mangled__Destruct___ConstructorMov_H_Scaleform__SAXPEAH_Z',
                'f4mangled__Destruct___ConstructorMov_J_Scaleform__SAXPEAJ_Z',
                'f4mangled__Destruct___ConstructorMov_K_Scaleform__SAXPEAK_Z',
                'f4mangled__Destruct___ConstructorMov_N_Scaleform__SAXPEAN_Z',
            ):
                return '_f4_sf_noop'
            return None

        thunk_map: dict[str, str] = {}
        for s in fn_syms:
            tgt = _resolve_thunk_target(s)
            if tgt and (not tgt.startswith('_f4fn_') or tgt[1:] in defined_syms):
                thunk_map[s] = tgt
        thunk_syms = list(thunk_map.keys())
        mangled_data_syms = [
            s for s in fn_syms
            if s not in thunk_map
            and s.startswith('f4mangled_')
            and (
                s in F4_PE_MANGLED_DATA_BINDINGS
                or (
                    RE_MANGLED_DATA.search(s)
                    and not s.endswith(('_Z', '_XZ'))
                    and not RE_MANGLED_FN_ACCESS.search(s)
                )
            )
        ]
        for s in mangled_data_syms:
            if s in F4_PE_MANGLED_DATA_BINDINGS:
                va, sz = F4_PE_MANGLED_DATA_BINDINGS[s]
                data_bindings.append((va, s, sz, 0))
        data_bindings.sort(key=lambda x: x[0])
        stub_syms = [s for s in fn_syms if s not in thunk_map and s not in mangled_data_syms]
        if thunk_syms:
            lines.append('')
            lines.append('/* Zero-overhead ARM64 tail-branch bindings for Fallout4.exe 1.10.163 IAT thunks & aliases */')
            for sym in thunk_syms:
                tgt = thunk_map[sym]
                lines.append(
                    f'__asm__(".text\\n.globl _{sym}\\n.weak_definition _{sym}\\n.p2align 2\\n'
                    f'_{sym}:\\n  b {tgt}\\n");'
                )
        if mangled_data_syms:
            lines.append('')
            lines.append('/* Writable zero-initialized storage for unmapped C++ static data globals (MSVC @@2/@@3/@@4/vtable/RTTI) */')
            for sym in mangled_data_syms:
                lines.append(f'__attribute__((weak, aligned(16))) uint8_t {sym}[4096] = {{0}};')
        if stub_syms:
            lines.append('')
            lines.append('/* Weak cross-unit stubs for uncompiled functions (overridden when full tree is linked) */')
            for sym in stub_syms:
                if sym.startswith('f4mangled___0') or sym.startswith('f4mangled____G'):
                    # MSVC C++ constructors (??0) and scalar deleting dtors (??_G) MUST return `this` in x0!
                    lines.append(
                        f'__attribute__((weak)) uint64_t {sym}(uint64_t self) {{ '
                        f'static int _l = 0; f4_log_missing_stub("f4_decomp fn", "{sym}", &_l); return self; }}'
                    )
                else:
                    lines.append(
                        f'__attribute__((weak)) uint64_t {sym}(void) {{ '
                        f'static int _l = 0; f4_log_missing_stub("f4_decomp fn", "{sym}", &_l); return 0; }}'
                    )

    lines.append('')
    lines.append('static const F4NativeFnEntry g_f4_native_fns[] = {')
    for va, sym in entries:
        lines.append(f'    {{ 0x{va:016x}ULL, (void *)(uintptr_t)&{sym} }},')
    if not entries:
        lines.append('    { 0ULL, NULL },')
    lines.append('};')
    lines.append('')
    lines.append(f'const size_t g_f4_native_fn_count = {len(entries)}u;')
    lines.append('')
    lines.append('static const F4PeDataBinding g_f4_pe_data_bindings[] = {')
    for va, sym, slot_sz, is_imp in data_bindings:
        lines.append(f'    {{ 0x{va:016x}ULL, (void *)&{sym}, {slot_sz}u, {is_imp} }},')
    if not data_bindings:
        lines.append('    { 0ULL, NULL, 0u, 0 },')
    lines.append('};')
    lines.append('')
    lines.append(f'const size_t g_f4_pe_data_binding_count = {len(data_bindings)}u;')
    lines.append('')
    lines.append('void *f4_lookup_native_fn(uint64_t pe_va) {')
    lines.append('    size_t lo = 0, hi = g_f4_native_fn_count;')
    lines.append('    while (lo < hi) {')
    lines.append('        size_t mid = lo + ((hi - lo) >> 1);')
    lines.append('        uint64_t cur = g_f4_native_fns[mid].pe_va;')
    lines.append('        if (cur == pe_va) return g_f4_native_fns[mid].native_fn;')
    lines.append('        if (cur < pe_va) lo = mid + 1;')
    lines.append('        else hi = mid;')
    lines.append('    }')
    lines.append('    return NULL;')
    lines.append('}')
    lines.append('')
    lines.append('size_t f4_native_fn_table_count(void) { return g_f4_native_fn_count; }')
    lines.append('')
    lines.append('size_t f4_pe_data_binding_count(void) { return g_f4_pe_data_binding_count; }')
    lines.append('')
    lines.append('uint32_t f4_pe_bind_data_symbols(void) {')
    lines.append('    uint32_t bound = 0;')
    lines.append('    for (size_t i = 0; i < g_f4_pe_data_binding_count; ++i) {')
    lines.append('        const F4PeDataBinding *b = &g_f4_pe_data_bindings[i];')
    lines.append('        if (!b->host_slot || b->slot_size == 0) continue;')
    lines.append('        void *src = f4_pe_va_to_host(b->pe_va);')
    lines.append('        if (src) {')
    lines.append('            memcpy(b->host_slot, src, b->slot_size);')
    lines.append('            bound++;')
    lines.append('        }')
    lines.append('    }')
    lines.append('    return bound;')
    lines.append('}')
    lines.append('')

    out_c.parent.mkdir(parents=True, exist_ok=True)
    out_c.write_text('\n'.join(lines), encoding='utf-8')
    return len(entries)


def main():
    ap = argparse.ArgumentParser(description='Generate C link dispatch & PE data binding table')
    ap.add_argument('--manifest', type=Path, help='Manifest JSON emitted by f4_compile.py')
    ap.add_argument('-o', '--output', type=Path, required=True, help='Output C source file')
    args = ap.parse_args()

    manifest = json.loads(args.manifest.read_text(encoding='utf-8')) if args.manifest and args.manifest.is_file() else {}
    cnt = generate_link_table(manifest, args.output)
    print(f'f4_link_table: generated {args.output} ({cnt} native ARM64 function bindings)')


if __name__ == '__main__':
    main()
