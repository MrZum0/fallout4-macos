#include "f4_runtime.h"
#include "f4_f4se.h"

#include <CommonCrypto/CommonDigest.h>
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
    uint32_t rdata_rva = 0, data_rva = 0, tls_rva = 0;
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
        } else if (memcmp(sh, ".data", 5) == 0 && data_rva == 0) {
            data_rva = va;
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
