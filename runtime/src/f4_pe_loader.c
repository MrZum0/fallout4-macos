#include "f4_runtime.h"
#include "f4_f4se.h"

#include <CommonCrypto/CommonDigest.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach-o/ldsyms.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

static uint64_t f4_unimplemented_iat_stub(void) {
    return 0;
}

/* Default weak native function lookup (overridden when compiled f4_decomp table is linked) */
__attribute__((weak)) void *f4_lookup_native_fn(uint64_t pe_va) {
    (void)pe_va;
    return NULL;
}

__attribute__((weak)) size_t f4_native_fn_table_count(void) {
    return 0;
}

__attribute__((weak)) size_t f4_pe_data_binding_count(void) {
    return 0;
}

__attribute__((weak)) uint32_t f4_pe_bind_data_symbols(void) {
    return 0;
}

/* Exact Fallout 4 PC 1.10.163 code fingerprints from momusdigital/f4_decomp/build/image_check.json */
typedef struct F4Probe {
    uint64_t address;
    uint32_t size;
    const char *sha256;
} F4Probe;

static const F4Probe kF4Probes110163[] = {
    { 0x14002b110ULL, 365, "50404adcf0552582a06562cdd0da2fd10fa72c2b37132a0a0ec1dcb35536508a" },
    { 0x1402ebd00ULL, 212, "87967b6b6365b20ddf4db1eae9ef541f92e9c116dafa66fbc723af9d0ed50a33" },
    { 0x140357890ULL, 251, "46a1d6a189f1ac7c9072613fca88e6ec3c1c359f701c0e15f98c1481ffcfd180" },
    { 0x140695b50ULL, 293, "7ef24415d6d8e41832090f0030fa2eea119eec12103427f7dc2aafc87ce4fe5d" },
    { 0x140758c40ULL, 201, "7f25088e42414488ef15b93ee30f638c6687e22a2c1643f278511477e2031087" },
    { 0x1407993c0ULL, 211, "83960d894aeb79edd1c6da59d2c80ed38408823b29f554b5ae117dae3b2affbf" },
    { 0x140c26c40ULL, 548, "7a7308e472aeaeab2728762f510f3bde6ef0f9b86ee67b43c6960aabc1728a77" },
    { 0x140e495d0ULL, 430, "e7aea4c0f1b83de7924a49b54c5de5bb80e29073f037b388f5998d532e98cc9c" },
    { 0x140ee3230ULL, 216, "a05b3489e16306f22a107eb7b5d087e081c5b1c6d1bc9cfd6dc5eed9795e752a" },
    { 0x140ef6620ULL, 405, "2c8e747f6375b88ea2e294737486651a7e3ad7ee56d5c483f8c7c31feea90775" },
    { 0x140f5be50ULL, 271, "1c2300aa9370702b0f10a38626daac17406317491a210a34c00ff496c5e52bd1" },
    { 0x141635860ULL, 273, "d6bc4385c07278fd95754e7922505993736e6f312b463c6e1e539c7396e09d5c" },
    { 0x141a7aa50ULL, 256, "13cb5bff74a3381189e38fc64d0b985a37e65b84a5007f02530f8ebcb99914b8" },
    { 0x1422441e0ULL, 282, "f87c03863d44257a99df48405b9e287d5af2c42a8236498886c7987c05a2581c" },
    { 0x1428ea3d0ULL, 228, "201ea97b84263528ed5c6b36186dc058dc6b9ca376b8bc01a788266e2da03194" },
    { 0x142968210ULL, 346, "1eead20a966a4216b7fa642067b390ff33974861facf985e4183a279610b4bf9" },
};

static F4RuntimeConfig g_cfg;
static F4VfsHandle *g_vfs = NULL;
/* Public PE base pointer read directly by retargeted f4_decomp ARM64 functions
 * (`g_f4_pe_base + (pe_va - 0x140000000)`) so all .rdata/.data/.bss globals share
 * one coherent contiguous address space matching Fallout4.exe. */
uint8_t *g_f4_pe_base = NULL;
static size_t g_pe_mapped_len = 0;
static F4PeImageInfo g_pe_info;

#define F4_MAX_ADJ_THUNKS 4096u
typedef struct F4AdjThunkEntry {
    uint64_t offset;
    void *target;
} F4AdjThunkEntry;
F4AdjThunkEntry g_f4_adj_thunks[F4_MAX_ADJ_THUNKS];
static uint32_t g_f4_adj_thunk_count = 0;

#if defined(__aarch64__) && defined(__APPLE__)
extern const uint8_t f4_adj_thunk_stubs[];
__asm__(
    ".section __TEXT,__text,regular,pure_instructions\n"
    ".p2align 4\n"
    "_f4_adj_thunk_dispatch:\n"
    "  adrp x17, _g_f4_adj_thunks@PAGE\n"
    "  add  x17, x17, _g_f4_adj_thunks@PAGEOFF\n"
    "  add  x17, x17, x16, lsl #4\n"
    "  ldp  x16, x17, [x17]\n"
    "  sub  x0, x0, x16\n"
    "  br   x17\n"
    ".p2align 3\n"
    "_f4_adj_thunk_stubs:\n"
    ".set _f4_adj_i, 0\n"
    ".rept 4096\n"
    "  movz x16, #_f4_adj_i\n"
    "  b    _f4_adj_thunk_dispatch\n"
    ".set _f4_adj_i, _f4_adj_i + 1\n"
    ".endr\n"
);

static void *f4_alloc_adj_thunk(uint64_t offset, void *target) {
    if (!target) return NULL;
    for (uint32_t i = 0; i < g_f4_adj_thunk_count; ++i) {
        if (g_f4_adj_thunks[i].offset == offset && g_f4_adj_thunks[i].target == target) {
            return (void *)(uintptr_t)(f4_adj_thunk_stubs + (size_t)i * 8u);
        }
    }
    if (g_f4_adj_thunk_count >= F4_MAX_ADJ_THUNKS) return NULL;
    uint32_t idx = g_f4_adj_thunk_count++;
    g_f4_adj_thunks[idx].offset = offset;
    g_f4_adj_thunks[idx].target = target;
    return (void *)(uintptr_t)(f4_adj_thunk_stubs + (size_t)idx * 8u);
}
#else
static void *f4_alloc_adj_thunk(uint64_t offset, void *target) {
    (void)offset; (void)target;
    return NULL;
}
#endif

static uint32_t f4_pdata_u32(const uint8_t *pdata, uint32_t byte_off) {
    return (uint32_t)pdata[byte_off + 0]
         | ((uint32_t)pdata[byte_off + 1] << 8)
         | ((uint32_t)pdata[byte_off + 2] << 16)
         | ((uint32_t)pdata[byte_off + 3] << 24);
}

static int f4_pdata_has_start(const uint8_t *pdata, uint32_t count, uint32_t rva) {
    uint32_t lo = 0, hi = count;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1);
        uint32_t beg = f4_pdata_u32(pdata, mid * 12u);
        if (beg == rva) return 1;
        if (beg < rva) lo = mid + 1;
        else hi = mid;
    }
    return 0;
}

static uint32_t f4_pdata_prev_func_root(const uint8_t *pdata, uint32_t count, uint32_t rva, uint32_t max_gap, uint64_t image_base, void **out_native_fn) {
    uint32_t lo = 0, hi = count;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1);
        uint32_t beg = f4_pdata_u32(pdata, mid * 12u);
        if (beg < rva) lo = mid + 1;
        else hi = mid;
    }
    uint32_t prev_end = 0;
    if (lo > 0) {
        uint32_t idx = lo - 1;
        uint32_t beg = f4_pdata_u32(pdata, idx * 12u);
        uint32_t end = f4_pdata_u32(pdata, idx * 12u + 4u);
        if (end > rva) return 0; /* rva is inside an existing .pdata function body, not a trailing thunk */
        prev_end = end;
        if ((rva - end) <= max_gap) {
            /* Walk backwards across MSVC shrink-wrapped / chained contiguous `.pdata` blocks
             * (e.g. 0x142097fc2 -> 0x142097fb5 -> 0x142097f2d -> 0x142097ef0) to the root function. */
            for (uint32_t step = 0; step < 24; ++step) {
                void *fn = f4_lookup_native_fn(image_base + beg);
                if (fn) {
                    if (out_native_fn) *out_native_fn = fn;
                    return beg;
                }
                if (idx == 0) break;
                uint32_t pbeg = f4_pdata_u32(pdata, (idx - 1) * 12u);
                uint32_t pend = f4_pdata_u32(pdata, (idx - 1) * 12u + 4u);
                if (pend != beg) break;
                idx--;
                beg = pbeg;
            }
        }
    }
    /* Fallback for Win64 leaf target functions (which have no `.pdata` entry, e.g. 3-byte
     * `FUN_142097570` right before its `adjustor{80}` thunk at `0x142097574`): locate the
     * nearest compiled native function strictly after `prev_end` within 64 bytes of `rva`. */
    for (uint32_t back = 1; back <= 0x40u && back <= rva && (rva - back) >= prev_end; ++back) {
        uint32_t cand = rva - back;
        void *fn = f4_lookup_native_fn(image_base + cand);
        if (fn) {
            if (out_native_fn) *out_native_fn = fn;
            return cand;
        }
    }
    return 0;
}

static uint32_t f4_extract_native_adj_offset(const void *fn_ptr) {
#if defined(__aarch64__) && defined(__APPLE__)
    if (!fn_ptr) return 0;
    uintptr_t p = (uintptr_t)fn_ptr;
    uintptr_t pool_lo = (uintptr_t)f4_adj_thunk_stubs;
    uintptr_t pool_hi = pool_lo + (size_t)F4_MAX_ADJ_THUNKS * 8u;
    if (p >= pool_lo && p < pool_hi && ((p - pool_lo) & 7u) == 0) {
        uint32_t idx = (uint32_t)((p - pool_lo) >> 3);
        if (idx < g_f4_adj_thunk_count) return (uint32_t)g_f4_adj_thunks[idx].offset;
        return 0;
    }
    if ((p & 3u) != 0) return 0;
    const uint32_t *ins = (const uint32_t *)fn_ptr;
    /* Pattern 1: leaf `sub x0, x0, #imm; b target` */
    if ((ins[0] & 0xFFC003FFu) == 0xD1000000u && (ins[1] & 0xFC000000u) == 0x14000000u) {
        uint32_t imm = (ins[0] >> 10) & 0xFFFu;
        if (imm >= 8u && (imm & 7u) == 0 && imm <= 0x800u) return imm;
    }
    /* Pattern 2: compiled `??_EClass@@W..@` scalar deleting destructor adjuster at any -O level */
    if (ins[0] == 0xA9BE4FF4u && ins[1] == 0xA9017BFDu &&
        (ins[2] & 0xFFC003FFu) == 0xD1000013u &&
        ins[3] == 0x2A0103F4u && ins[4] == 0xAA1303E0u) {
        uint32_t imm = (ins[2] >> 10) & 0xFFFu;
        if (imm >= 8u && (imm & 7u) == 0 && imm <= 0x800u) return imm;
    }
    /* Pattern 3: generic prologue scan (first 6 instructions) for `sub x<d>, x0, #imm`
     * followed immediately by `b` or `mov x0, x<d>` (handles -O1/-Os register choices). */
    for (uint32_t i = 0; i < 6u; ++i) {
        uint32_t op = ins[i];
        if ((op & 0xFC000000u) == 0x94000000u || op == 0xD65F03C0u) break; /* bl / ret */
        if ((op & 0xFFC003E0u) == 0xD1000000u) { /* sub x<rd>, x0, #imm12 */
            uint32_t imm = (op >> 10) & 0xFFFu;
            uint32_t rd = op & 0x1Fu;
            if (imm >= 8u && (imm & 7u) == 0 && imm <= 0x800u && rd != 31u) {
                if (rd == 0u && (ins[i + 1] & 0xFC000000u) == 0x14000000u) return imm;
                for (uint32_t j = i + 1; j < i + 4u && j < 8u; ++j) {
                    if (ins[j] == (0xAA0003E0u | (rd << 16))) return imm; /* mov x0, x<rd> */
                }
            }
        }
    }
#else
    (void)fn_ptr;
#endif
    return 0;
}

/* Exported __ImageBase fallback symbol */
uint8_t __ImageBase = 0;

static uint16_t rd16(const uint8_t *p) { return (uint16_t)p[0] | ((uint16_t)p[1] << 8); }
static uint32_t rd32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static uint64_t rd64(const uint8_t *p) {
    return (uint64_t)rd32(p) | ((uint64_t)rd32(p + 4) << 32);
}

static void sha256_hex(const uint8_t *data, size_t len, char out[65]) {
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data, (CC_LONG)len, digest);
    static const char hex[] = "0123456789abcdef";
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; ++i) {
        out[i * 2] = hex[(digest[i] >> 4) & 0xf];
        out[i * 2 + 1] = hex[digest[i] & 0xf];
    }
    out[64] = '\0';
}

void f4_runtime_set_config(const F4RuntimeConfig *cfg) {
    if (cfg) g_cfg = *cfg;
}

const F4RuntimeConfig *f4_runtime_get_config(void) {
    return &g_cfg;
}

F4VfsHandle *f4_runtime_get_vfs(void) {
    return g_vfs;
}

void *f4_pe_va_to_host(uint64_t pe_va) {
    if (!g_f4_pe_base || pe_va < g_pe_info.pe_image_base) return NULL;
    uint64_t rva = pe_va - g_pe_info.pe_image_base;
    if (rva >= g_pe_info.size_of_image) return NULL;
    return g_f4_pe_base + rva;
}

int f4_pe_is_host_pe_address(const void *ptr) {
    if (!g_f4_pe_base || g_pe_mapped_len == 0 || !ptr) return 0;
    uintptr_t p = (uintptr_t)ptr;
    uintptr_t lo = (uintptr_t)g_f4_pe_base;
    return (p >= lo && p < lo + g_pe_mapped_len) ? 1 : 0;
}

uint64_t f4_pe_host_to_va(const void *ptr) {
    if (!f4_pe_is_host_pe_address(ptr)) return 0;
    return g_pe_info.pe_image_base + (uint64_t)((uintptr_t)ptr - (uintptr_t)g_f4_pe_base);
}

void f4_pe_unload(void) {
    if (g_f4_pe_base && g_pe_mapped_len > 0) {
        munmap(g_f4_pe_base, g_pe_mapped_len);
    }
    g_f4_pe_base = NULL;
    g_pe_mapped_len = 0;
    g_f4_adj_thunk_count = 0;
    memset(&g_pe_info, 0, sizeof(g_pe_info));
}

int f4_pe_load_memory(const uint8_t *pe_bytes, size_t len, F4PeImageInfo *out_info) {
    if (!pe_bytes || len < 0x100 || pe_bytes[0] != 'M' || pe_bytes[1] != 'Z') {
        return -1;
    }
    uint32_t pe_off = rd32(pe_bytes + 0x3c);
    if ((size_t)pe_off + 0x108 > len || memcmp(pe_bytes + pe_off, "PE\0\0", 4) != 0) {
        return -2;
    }
    uint16_t machine = rd16(pe_bytes + pe_off + 4);
    if (machine != 0x8664) { /* IMAGE_FILE_MACHINE_AMD64 */
        return -3;
    }
    uint16_t num_sec = rd16(pe_bytes + pe_off + 6);
    uint16_t opt_size = rd16(pe_bytes + pe_off + 20);
    const uint8_t *opt = pe_bytes + pe_off + 24;
    if (opt_size < 0x70 || rd16(opt) != 0x20b) { /* PE32+ */
        return -4;
    }

    uint32_t entry_rva = rd32(opt + 16);
    uint64_t image_base = rd64(opt + 24);
    uint32_t size_of_image = rd32(opt + 56);
    uint32_t size_of_headers = rd32(opt + 60);
    uint32_t num_rvas = rd32(opt + 108);

    if (size_of_image < 0x1000 || size_of_image > (512u << 20)) {
        return -5;
    }

    f4_pe_unload();

    void *mapped = mmap((void *)(uintptr_t)image_base, size_of_image, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (mapped == MAP_FAILED) {
        mapped = mmap(NULL, size_of_image, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    }
    if (mapped == MAP_FAILED) {
        return -6;
    }
    g_f4_pe_base = (uint8_t *)mapped;
    g_pe_mapped_len = size_of_image;

    size_t hdr_copy = size_of_headers < len ? size_of_headers : len;
    if (hdr_copy > size_of_image) hdr_copy = size_of_image;
    memcpy(g_f4_pe_base, pe_bytes, hdr_copy);

    uint32_t text_rva = 0, text_size = 0;
    uint32_t rdata_rva = 0, rdata_size = 0, data_rva = 0, pdata_rva = 0, pdata_size = 0, tls_rva = 0;
    const uint8_t *sec_tbl = opt + opt_size;
    for (uint16_t i = 0; i < num_sec; ++i) {
        const uint8_t *sh = sec_tbl + (size_t)i * 40;
        if ((size_t)(sh + 40 - pe_bytes) > len) break;
        uint32_t vs = rd32(sh + 8);
        uint32_t va = rd32(sh + 12);
        uint32_t rs = rd32(sh + 16);
        uint32_t ro = rd32(sh + 20);
        if (memcmp(sh, ".text", 5) == 0 && text_rva == 0) {
            text_rva = va;
            text_size = vs > rs ? vs : rs;
        } else if (memcmp(sh, ".rdata", 6) == 0 && rdata_rva == 0) {
            rdata_rva = va;
            rdata_size = rs < vs ? rs : vs;
        } else if (memcmp(sh, ".data", 5) == 0 && data_rva == 0) {
            data_rva = va;
        } else if (memcmp(sh, ".pdata", 6) == 0 && pdata_rva == 0) {
            pdata_rva = va;
            pdata_size = rs < vs ? rs : vs;
        } else if (memcmp(sh, ".tls", 4) == 0 && tls_rva == 0) {
            tls_rva = va;
        }
        if (va < size_of_image && ro < len) {
            size_t copy_n = rs;
            if (ro + copy_n > len) copy_n = len - ro;
            if (va + copy_n > size_of_image) copy_n = size_of_image - va;
            if (copy_n > 0) memcpy(g_f4_pe_base + va, pe_bytes + ro, copy_n);
        }
    }

    memset(&g_pe_info, 0, sizeof(g_pe_info));
    g_pe_info.pe_image_base = image_base;
    g_pe_info.host_image_base = (uint64_t)(uintptr_t)g_f4_pe_base;
    g_pe_info.size_of_image = size_of_image;
    g_pe_info.entry_rva = entry_rva;
    g_pe_info.text_rva = text_rva;
    g_pe_info.text_size = text_size;

    /* Verify Fallout 4 1.10.163 fingerprints (f4_decomp/build/image_check.json) */
    uint32_t matched = 0;
    size_t probe_cnt = sizeof(kF4Probes110163) / sizeof(kF4Probes110163[0]);
    for (size_t i = 0; i < probe_cnt; ++i) {
        if (kF4Probes110163[i].address < image_base) continue;
        uint64_t rva = kF4Probes110163[i].address - image_base;
        if (rva + kF4Probes110163[i].size > size_of_image) continue;
        char digest[65];
        sha256_hex(g_f4_pe_base + rva, kF4Probes110163[i].size, digest);
        if (strcmp(digest, kF4Probes110163[i].sha256) == 0) matched++;
    }
    g_pe_info.probes_matched = matched;
    /* Accept either 15/16 raw .text SHA-256 probes (GOG/unpacked) OR exact 1.10.163 Steam
     * PE section geometry (.rdata @ 0x2c17000, .data @ 0x36cb000, .tls @ 0x6a8c000) whose
     * .rdata/.data/.reloc/IAT are plaintext while native ARM64 f4_decomp replaces .text. */
    int exact_1_10_163_layout = (rdata_rva == 0x02c17000u && data_rva == 0x036cb000u && tls_rva == 0x06a8c000u);
    g_pe_info.valid_1_10_163 = (matched >= 15 || exact_1_10_163_layout) ? 1 : 0;

    /* Apply PE Base Relocations (.reloc):
     * - 64-bit pointers targeting .text -> rewrite to compiled native ARM64 function!
     * - 64-bit pointers targeting .rdata/.data -> rebase to host_image_base! */
    const uint8_t *dd = opt + 112;
    if (num_rvas > 5) {
        uint32_t reloc_rva = rd32(dd + 5 * 8);
        uint32_t reloc_sz = rd32(dd + 5 * 8 + 4);
        if (reloc_rva > 0 && reloc_rva + reloc_sz <= size_of_image) {
            uint32_t pos = 0;
            uint64_t text_lo = image_base + text_rva;
            uint64_t text_hi = text_lo + text_size;
            while (pos + 8 <= reloc_sz) {
                uint32_t page_rva = rd32(g_f4_pe_base + reloc_rva + pos);
                uint32_t block_sz = rd32(g_f4_pe_base + reloc_rva + pos + 4);
                if (block_sz < 8 || pos + block_sz > reloc_sz) break;
                uint32_t count = (block_sz - 8) / 2;
                for (uint32_t k = 0; k < count; ++k) {
                    uint16_t entry = rd16(g_f4_pe_base + reloc_rva + pos + 8 + k * 2);
                    uint16_t kind = entry >> 12;
                    uint16_t off = entry & 0x0fff;
                    if (kind == 10) { /* IMAGE_REL_BASED_DIR64 */
                        uint32_t target_rva = page_rva + off;
                        if (target_rva + 8 <= size_of_image) {
                            uint64_t *slot = (uint64_t *)(g_f4_pe_base + target_rva);
                            uint64_t orig_va = *slot;
                            if (orig_va >= text_lo && orig_va < text_hi) {
                                void *native_fn = f4_lookup_native_fn(orig_va);
                                if (native_fn) {
                                    *slot = (uint64_t)(uintptr_t)native_fn;
                                    g_pe_info.native_vtables_patched++;
                                } else {
                                    *slot = (orig_va - image_base) + g_pe_info.host_image_base;
                                }
                                g_pe_info.relocs_applied++;
                            } else if (orig_va >= image_base && orig_va < image_base + size_of_image) {
                                *slot = (orig_va - image_base) + g_pe_info.host_image_base;
                                g_pe_info.relocs_applied++;
                            }
                        }
                    }
                }
                pos += block_sz;
            }
        }
    }

    /* Synthesize zero-JIT ARM64 multiple-inheritance `this`-adjuster thunks for secondary
     * vtable virtual destructors (MSVC `[thunk]:scalar deleting destructor'adjustor{off}'`,
     * e.g. BSResourceStreamParser::BSStreamParserData at 0x142112974). Uses RTTI
     * CompleteObjectLocator (`vtable[-1]`) matched by `pTypeDescriptor` + `.pdata` leaf check. */
    if (rdata_rva > 0 && rdata_size > 32 && rdata_rva + rdata_size <= size_of_image && text_size > 0) {
        const uint32_t kMapBits = 15; /* 32768 buckets */
        const uint32_t kMapMask = (1u << kMapBits) - 1u;
        typedef struct { uint32_t ptd; void *fn; } F4TdPrimary;
        F4TdPrimary *td_map = (F4TdPrimary *)calloc(1u << kMapBits, sizeof(F4TdPrimary));
        if (td_map) {
            uint64_t host_lo = g_pe_info.host_image_base;
            uint64_t host_hi = host_lo + size_of_image;
            uint64_t host_rdata_lo = host_lo + rdata_rva;
            uint64_t host_rdata_hi = host_rdata_lo + rdata_size;
            uint64_t host_text_lo = host_lo + text_rva;
            uint64_t host_text_hi = host_text_lo + text_size;
            const uint8_t *pdata_ptr = (pdata_rva > 0 && pdata_rva + pdata_size <= size_of_image)
                                     ? (g_f4_pe_base + pdata_rva) : NULL;
            uint32_t pdata_cnt = pdata_ptr ? (pdata_size / 12u) : 0u;

            /* Pass 1: record primary vtable (offset==0, cdOffset==0) native slot 0 per pTypeDescriptor */
            for (uint32_t p = 0; p + 16 <= rdata_size; p += 8) {
                uint64_t col_ptr = *(const uint64_t *)(g_f4_pe_base + rdata_rva + p);
                if (col_ptr < host_rdata_lo || col_ptr + 24 > host_rdata_hi) continue;
                uint32_t col_rva = (uint32_t)(col_ptr - host_lo);
                const uint8_t *col = g_f4_pe_base + col_rva;
                if (rd32(col + 0) != 1u || rd32(col + 20) != col_rva) continue;
                uint32_t off = rd32(col + 4);
                uint32_t cd_off = rd32(col + 8);
                uint32_t ptd = rd32(col + 12);
                uint32_t pcd = rd32(col + 16);
                if (off != 0 || cd_off != 0 || ptd == 0 || ptd >= size_of_image) continue;
                if (pcd < rdata_rva || pcd >= rdata_rva + rdata_size) continue;
                uint64_t s0 = *(const uint64_t *)(g_f4_pe_base + rdata_rva + p + 8);
                if (s0 >= 0x100000000ULL && (s0 < host_lo || s0 >= host_hi)) {
                    uint32_t h = (ptd * 2654435761u) >> (32 - kMapBits);
                    for (uint32_t probe = 0; probe < 128; ++probe) {
                        uint32_t idx = (h + probe) & kMapMask;
                        if (td_map[idx].ptd == 0 || td_map[idx].ptd == ptd) {
                            td_map[idx].ptd = ptd;
                            td_map[idx].fn = (void *)(uintptr_t)s0;
                            break;
                        }
                    }
                }
            }

            /* Pass 2: patch ALL uncompiled leaf adjuster thunks in secondary vtables (offset > 0):
             * - Slot 0 (`scalar deleting destructor'adjustor{off}'`): matched to primary vtable slot 0.
             * - Any slot k >= 0 (e.g. `AvmSprite::ExecuteInitActionFrameTags'adjustor{80}'` at 0x142097fd4):
             *   MSVC places leaf `sub rcx, off; jmp target` thunks right after `target`'s `.pdata` EndAddress! */
            for (uint32_t p = 0; p + 16 <= rdata_size; p += 8) {
                uint64_t col_ptr = *(const uint64_t *)(g_f4_pe_base + rdata_rva + p);
                if (col_ptr < host_rdata_lo || col_ptr + 24 > host_rdata_hi) continue;
                uint32_t col_rva = (uint32_t)(col_ptr - host_lo);
                const uint8_t *col = g_f4_pe_base + col_rva;
                if (rd32(col + 0) != 1u || rd32(col + 20) != col_rva) continue;
                uint32_t off = rd32(col + 4);
                uint32_t cd_off = rd32(col + 8);
                uint32_t ptd = rd32(col + 12);
                uint32_t pcd = rd32(col + 16);
                if (off == 0 || cd_off != 0 || ptd == 0 || ptd >= size_of_image) continue;
                if (pcd < rdata_rva || pcd >= rdata_rva + rdata_size) continue;
                void *primary_fn = NULL;
                uint32_t h = (ptd * 2654435761u) >> (32 - kMapBits);
                for (uint32_t probe = 0; probe < 128; ++probe) {
                    uint32_t idx = (h + probe) & kMapMask;
                    if (td_map[idx].ptd == 0) break;
                    if (td_map[idx].ptd == ptd) { primary_fn = td_map[idx].fn; break; }
                }
                for (uint32_t s = 0; s < 256 && p + 8 + s * 8 + 8 <= rdata_size; ++s) {
                    uint64_t *slot_ptr = (uint64_t *)(g_f4_pe_base + rdata_rva + p + 8 + s * 8);
                    uint64_t sv = *slot_ptr;
                    if (s > 0 && sv >= host_rdata_lo && sv + 24 <= host_rdata_hi) {
                        uint32_t next_col_rva = (uint32_t)(sv - host_lo);
                        const uint8_t *ncol = g_f4_pe_base + next_col_rva;
                        if (rd32(ncol + 0) == 1u && rd32(ncol + 20) == next_col_rva) break;
                    }
                    if (sv >= 0x100000000ULL && (sv < host_lo || sv >= host_hi)) {
                        continue; /* Already patched to a native ARM64 function */
                    }
                    if (sv < host_text_lo || sv >= host_text_hi) {
                        break; /* End of this vtable */
                    }
                    uint32_t thunk_rva = (uint32_t)(sv - host_lo);
                    if (pdata_ptr && f4_pdata_has_start(pdata_ptr, pdata_cnt, thunk_rva)) {
                        continue; /* Real uncompiled non-leaf function, not an adjuster thunk */
                    }
                    void *target_fn = NULL;
                    if (s == 0 && primary_fn) {
                        target_fn = primary_fn;
                    } else if (pdata_ptr) {
                        f4_pdata_prev_func_root(pdata_ptr, pdata_cnt, thunk_rva, 0x38u, image_base, &target_fn);
                    }
                    if (target_fn) {
                        void *thunk = f4_alloc_adj_thunk(off, target_fn);
                        if (thunk) {
                            *slot_ptr = (uint64_t)(uintptr_t)thunk;
                            g_pe_info.native_vtables_patched++;
                        }
                    }
                }
            }

            /* Pass 3: patch NO-RTTI secondary vtables (compiled with /GR-, e.g. Scaleform AS3
             * AvmSprite/AvmDisplayObjContainer/Stage) whose vtable[-1] == 0 and whose slot[0]
             * is a compiled native ARM64 `this`-adjuster thunk revealing the exact `off`! */
            if (pdata_ptr) {
                uintptr_t macho_text_lo = 0, macho_text_hi = 0;
                /* Always resolve OUR main executable header (`&_mh_execute_header`), NEVER
                 * `_dyld_get_image_header(0)` which points to `gameoverlayrenderer.dylib`
                 * when launched with Steam Overlay `DYLD_INSERT_LIBRARIES`! */
                const struct mach_header_64 *mh = &_mh_execute_header;
                intptr_t slide = 0;
                uint32_t img_cnt = _dyld_image_count();
                for (uint32_t i = 0; i < img_cnt; ++i) {
                    if ((const struct mach_header_64 *)_dyld_get_image_header(i) == mh) {
                        slide = _dyld_get_image_vmaddr_slide(i);
                        break;
                    }
                }
                const struct section_64 *tsec = getsectbynamefromheader_64(mh, "__TEXT", "__text");
                if (tsec && tsec->size >= 32) {
                    macho_text_lo = (uintptr_t)((intptr_t)tsec->addr + slide);
                    macho_text_hi = macho_text_lo + (uintptr_t)tsec->size - 32u;
                }
                for (uint32_t p = 0; macho_text_lo && p + 24 <= rdata_size; p += 8) {
                    uint64_t hdr = *(const uint64_t *)(g_f4_pe_base + rdata_rva + p);
                    if (hdr != 0) continue;
                    uint64_t s0 = *(const uint64_t *)(g_f4_pe_base + rdata_rva + p + 8);
                    if (s0 < macho_text_lo || s0 >= macho_text_hi) continue;
                    uint32_t off = f4_extract_native_adj_offset((const void *)(uintptr_t)s0);
                    if (off == 0) continue;
                    for (uint32_t s = 1; s < 256 && p + 8 + s * 8 + 8 <= rdata_size; ++s) {
                        uint64_t *slot_ptr = (uint64_t *)(g_f4_pe_base + rdata_rva + p + 8 + s * 8);
                        uint64_t sv = *slot_ptr;
                        if (sv == 0) break;
                        if (sv >= macho_text_lo && sv < macho_text_hi + 32u) {
                            continue; /* Already patched to a native ARM64 function */
                        }
                        if (sv < host_text_lo || sv >= host_text_hi) {
                            break; /* End of this vtable */
                        }
                        uint32_t thunk_rva = (uint32_t)(sv - host_lo);
                        if (f4_pdata_has_start(pdata_ptr, pdata_cnt, thunk_rva)) {
                            continue;
                        }
                        void *target_fn = NULL;
                        f4_pdata_prev_func_root(pdata_ptr, pdata_cnt, thunk_rva, 0x38u, image_base, &target_fn);
                        if (target_fn) {
                            void *thunk = f4_alloc_adj_thunk(off, target_fn);
                            if (thunk) {
                                *slot_ptr = (uint64_t)(uintptr_t)thunk;
                                g_pe_info.native_vtables_patched++;
                            }
                        }
                    }
                }
            }
            free(td_map);
        }
    }

    /* Resolve PE Import Address Table (IAT) to native macOS/Rust shims */
    if (num_rvas > 1) {
        uint32_t imp_rva = rd32(dd + 1 * 8);
        uint32_t imp_sz = rd32(dd + 1 * 8 + 4);
        if (imp_rva > 0 && imp_rva + 20 <= size_of_image && imp_sz >= 20) {
            for (uint32_t off = 0; off + 20 <= imp_sz; off += 20) {
                const uint8_t *desc = g_f4_pe_base + imp_rva + off;
                uint32_t oft = rd32(desc);
                uint32_t name_rva = rd32(desc + 12);
                uint32_t ft = rd32(desc + 16);
                if (name_rva == 0 || ft == 0) break;
                const char *dll_name = (name_rva < size_of_image) ? (const char *)(g_f4_pe_base + name_rva) : "";
                uint32_t ilt_rva = oft ? oft : ft;
                for (uint32_t idx = 0;; ++idx) {
                    if (ilt_rva + (idx + 1) * 8 > size_of_image || ft + (idx + 1) * 8 > size_of_image) break;
                    uint64_t thunk = rd64(g_f4_pe_base + ilt_rva + idx * 8);
                    if (thunk == 0) break;
                    uint64_t *iat_slot = (uint64_t *)(g_f4_pe_base + ft + idx * 8);
                    void *shim = NULL;
                    if (thunk & (1ULL << 63)) {
                        uint16_t ord = (uint16_t)(thunk & 0xffffu);
                        if (strncasecmp(dll_name, "XINPUT", 6) == 0) {
                            if (ord == 2) shim = f4_lookup_iat_shim_by_name("XInputGetState");
                            else if (ord == 3) shim = f4_lookup_iat_shim_by_name("XInputSetState");
                            else if (ord == 4) shim = f4_lookup_iat_shim_by_name("XInputGetCapabilities");
                        }
                    } else {
                        uint32_t ibn_rva = (uint32_t)thunk;
                        if (ibn_rva + 3 < size_of_image) {
                            const char *fn_name = (const char *)(g_f4_pe_base + ibn_rva + 2);
                            shim = f4_lookup_iat_shim_by_name(fn_name);
                        }
                    }
                    if (shim) {
                        *iat_slot = (uint64_t)(uintptr_t)shim;
                        g_pe_info.imports_resolved++;
                    } else {
                        /* Never leave a raw PE RVA in the IAT where indirect calls could jump! */
                        *iat_slot = (uint64_t)(uintptr_t)&f4_unimplemented_iat_stub;
                    }
                }
            }
        }
    }

    /* Synchronize relocated PE .rdata/.data & IAT slots into compiled ARM64 data slots */
    g_pe_info.data_symbols_bound = f4_pe_bind_data_symbols();

    if (out_info) *out_info = g_pe_info;
    return 0;
}

int f4_pe_load_image(const char *exe_path, F4PeImageInfo *out_info) {
    if (!exe_path || !*exe_path) return -1;
    FILE *f = fopen(exe_path, "rb");
    if (!f) return -2;
    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    if (sz <= 0 || sz > (256L << 20)) {
        fclose(f);
        return -3;
    }
    rewind(f);
    uint8_t *buf = (uint8_t *)malloc((size_t)sz);
    if (!buf) {
        fclose(f);
        return -4;
    }
    size_t got = fread(buf, 1, (size_t)sz, f);
    fclose(f);
    int rc = f4_pe_load_memory(buf, got, out_info);
    free(buf);
    return rc;
}

static void mount_all_ba2_archives(F4VfsHandle *vfs, const char *data_dir) {
    DIR *d = opendir(data_dir);
    if (!d) return;
    struct dirent *ent;
    char full[1280];
    while ((ent = readdir(d)) != NULL) {
        size_t nlen = strlen(ent->d_name);
        if (nlen > 4 && strcasecmp(ent->d_name + nlen - 4, ".ba2") == 0) {
            snprintf(full, sizeof(full), "%s/%s", data_dir, ent->d_name);
            f4_vfs_mount_ba2(vfs, full);
        }
    }
    closedir(d);
}

int f4_runtime_init(const F4RuntimeConfig *cfg) {
    if (cfg) g_cfg = *cfg;
    if (g_vfs) {
        f4_vfs_destroy(g_vfs);
        g_vfs = NULL;
    }
    if (g_cfg.game_root[0]) {
        g_vfs = f4_vfs_create(g_cfg.game_root);
        char data_dir[1152];
        snprintf(data_dir, sizeof(data_dir), "%s/Data", g_cfg.game_root);
        if (g_vfs) mount_all_ba2_archives(g_vfs, data_dir);
        if (g_cfg.steam_enabled) {
            f4_steam_init_runtime(data_dir);
        }
        f4_f4se_init(data_dir);
    }
    f4_d3d11_init_backend(g_cfg.backend);
    f4_xaudio2_init();
    f4_input_init();
    return 0;
}

void f4_runtime_shutdown(void) {
    f4_f4se_shutdown();
    f4_input_shutdown();
    f4_xaudio2_shutdown();
    f4_steam_shutdown_runtime();
    f4_pe_unload();
    if (g_vfs) {
        f4_vfs_destroy(g_vfs);
        g_vfs = NULL;
    }
}
