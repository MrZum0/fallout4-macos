/* Comprehensive native Apple Silicon runtime, PE loader, VFS/BA2, Steam All-6-DLC,
 * and LIVE Metal GPU DXBC->MSL shader compilation test suite for MacFO4. */
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include "f4_runtime.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

extern uint32_t f4_shim_TlsAlloc(void);
extern int f4_shim_TlsSetValue(uint32_t, void *);
extern void *f4_shim_TlsGetValue(uint32_t);
extern int f4_shim_TlsFree(uint32_t);
extern void *f4_shim_CreateEventA(void *, int, int, const char *);
extern int f4_shim_SetEvent(void *);
extern uint32_t f4_shim_WaitForSingleObject(void *, uint32_t);
extern int f4_shim_CloseHandle(void *);
extern void *f4_shim_CreateFileA(const char *, uint32_t, uint32_t, void *, uint32_t, uint32_t, void *);
extern int f4_shim_ReadFile(void *, void *, uint32_t, uint32_t *, void *);
extern int32_t f4_shim_D3D11CreateDeviceAndSwapChain(void *, int, void *, uint32_t, const int *, uint32_t, uint32_t, const void *, void **, void **, int *, void **);
extern void f4_shim_X3DAudioCalculate(const uint8_t *, const void *, const void *, uint32_t, void *);
extern void *f4_shim_SteamApps(void);

static int g_dummy_native_fn_called = 0;
static void dummy_native_fn(void) { g_dummy_native_fn_called++; }

/* Override weak symbol to prove PE .reloc vtable patching binds 0x140001080 -> dummy_native_fn */
void *f4_lookup_native_fn(uint64_t pe_va) {
    if (pe_va == 0x140001080ULL) return (void *)(uintptr_t)&dummy_native_fn;
    return NULL;
}
size_t f4_native_fn_table_count(void) { return 1; }

static void wr16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
static void wr32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); p[2] = (uint8_t)(v >> 16); p[3] = (uint8_t)(v >> 24);
}
static void wr64(uint8_t *p, uint64_t v) { wr32(p, (uint32_t)v); wr32(p + 4, (uint32_t)(v >> 32)); }

static void test_pe_loader_and_vtable_relocation(void) {
    printf("[test] PE32+ loader + .reloc native ARM64 vtable binding...\n");
    uint8_t *pe = (uint8_t *)calloc(1, 0x5000);
    pe[0] = 'M'; pe[1] = 'Z';
    wr32(pe + 0x3c, 0x80);
    uint8_t *nt = pe + 0x80;
    memcpy(nt, "PE\0\0", 4);
    wr16(nt + 4, 0x8664); /* AMD64 */
    wr16(nt + 6, 3);      /* 3 sections: .text, .rdata, .reloc */
    wr16(nt + 20, 0xf0);  /* optional header size */
    uint8_t *opt = nt + 24;
    wr16(opt, 0x20b);     /* PE32+ */
    wr32(opt + 16, 0x1080); /* entry RVA */
    wr64(opt + 24, 0x140000000ULL);
    wr32(opt + 56, 0x5000); /* SizeOfImage */
    wr32(opt + 60, 0x400);  /* SizeOfHeaders */
    wr32(opt + 108, 16);    /* NumberOfRvaAndSizes */
    /* DataDirectory[5] = Base Relocation Table at RVA 0x3000, size 12 */
    wr32(opt + 112 + 5 * 8, 0x3000);
    wr32(opt + 112 + 5 * 8 + 4, 12);

    uint8_t *sec = opt + 0xf0;
    memcpy(sec, ".text\0\0\0", 8);
    wr32(sec + 8, 0x1000); wr32(sec + 12, 0x1000); wr32(sec + 16, 0x1000); wr32(sec + 20, 0x1000);
    sec += 40;
    memcpy(sec, ".rdata\0\0", 8);
    wr32(sec + 8, 0x1000); wr32(sec + 12, 0x2000); wr32(sec + 16, 0x1000); wr32(sec + 20, 0x2000);
    sec += 40;
    memcpy(sec, ".reloc\0\0", 8);
    wr32(sec + 8, 0x1000); wr32(sec + 12, 0x3000); wr32(sec + 16, 0x1000); wr32(sec + 20, 0x3000);

    /* Place a vtable entry at RVA 0x2000 pointing to original VA 0x140001080 */
    wr64(pe + 0x2000, 0x140001080ULL);
    /* Relocation block for page 0x2000, offset 0, DIR64 (type 10) */
    wr32(pe + 0x3000, 0x2000);
    wr32(pe + 0x3004, 12);
    wr16(pe + 0x3008, (10u << 12) | 0u);

    F4PeImageInfo info;
    assert(f4_pe_load_memory(pe, 0x5000, &info) == 0);
    assert(info.relocs_applied == 1);
    assert(info.native_vtables_patched == 1);

    uint64_t *vtable_slot = (uint64_t *)f4_pe_va_to_host(0x140002000ULL);
    assert(vtable_slot != NULL);
    void (*fn)(void) = (void (*)(void))(uintptr_t)(*vtable_slot);
    fn();
    assert(g_dummy_native_fn_called == 1);
    f4_pe_unload();
    free(pe);
    printf("  PASS (relocated vtable slot dispatched native ARM64 function)\n");
}

static void test_kernel_vfs_and_all_dlcs(void) {
    printf("[test] Win32 Kernel + Rust VFS + All 6 DLCs + Steam bridge...\n");
    uint32_t tls = f4_shim_TlsAlloc();
    assert(tls != 0xffffffffu);
    int marker = 111;
    assert(f4_shim_TlsSetValue(tls, &marker) == 1);
    assert(f4_shim_TlsGetValue(tls) == &marker);
    assert(f4_shim_TlsFree(tls) == 1);
    assert(f4_read_gs_qword(0x30) == (uint64_t)(uintptr_t)f4_get_teb());

    void *ev = f4_shim_CreateEventA(NULL, 1, 0, NULL);
    assert(ev != NULL);
    assert(f4_shim_WaitForSingleObject(ev, 0) == 258u);
    assert(f4_shim_SetEvent(ev) == 1);
    assert(f4_shim_WaitForSingleObject(ev, 100) == 0u);
    assert(f4_shim_CloseHandle(ev) == 1);

    /* Create temporary Fallout 4 Data directory with all 6 official DLCs + loose file */
    char tmpdir[] = "/tmp/macfo4_rt_test_XXXXXX";
    assert(mkdtemp(tmpdir) != NULL);
    char data_dir[512];
    snprintf(data_dir, sizeof(data_dir), "%s/Data", tmpdir);
    mkdir(data_dir, 0755);

    const char *dlcs[] = {
        "Fallout4.esm", "DLCRobot.esm", "DLCworkshop01.esm", "DLCCoast.esm",
        "DLCworkshop02.esm", "DLCworkshop03.esm", "DLCNukaWorld.esm"
    };
    for (int i = 0; i < 7; ++i) {
        char fp[600];
        snprintf(fp, sizeof(fp), "%s/%s", data_dir, dlcs[i]);
        FILE *f = fopen(fp, "wb");
        assert(f != NULL);
        uint8_t tes4[42] = {0};
        memcpy(tes4, "TES4", 4);
        wr32(tes4 + 4, 18);
        wr32(tes4 + 8, 1);
        memcpy(tes4 + 24, "HEDR", 4);
        wr16(tes4 + 28, 12);
        float ver = 0.95f;
        memcpy(tes4 + 30, &ver, 4);
        wr32(tes4 + 34, 1234);
        fwrite(tes4, 1, sizeof(tes4), f);
        fclose(f);
    }

    char ini_path[600];
    snprintf(ini_path, sizeof(ini_path), "%s/Fallout4.ini", tmpdir);
    FILE *fi = fopen(ini_path, "wb");
    fputs("[General]\nsLanguage=en\n", fi);
    fclose(fi);

    F4RuntimeConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    snprintf(cfg.game_root, sizeof(cfg.game_root), "%s", tmpdir);
    cfg.width = 1920; cfg.height = 1080; cfg.steam_enabled = 1; cfg.backend = F4_BACKEND_METAL_NATIVE;
    assert(f4_runtime_init(&cfg) == 0);

    /* Verify case-insensitive Windows backslash open via CreateFileA */
    void *fh = f4_shim_CreateFileA("C:\\FALLOUT4.INI", 0x80000000u, 1, NULL, 3, 0, NULL);
    assert(fh != (void *)(uintptr_t)-1);
    char buf[64] = {0};
    uint32_t got = 0;
    assert(f4_shim_ReadFile(fh, buf, sizeof(buf) - 1, &got, NULL) == 1);
    assert(strstr(buf, "sLanguage=en") != NULL);
    assert(f4_shim_CloseHandle(fh) == 1);

    /* Verify all 6 official DLC AppIDs report installed through SteamApps proxy */
    uint32_t dlc_appids[6] = { 435870, 435880, 435881, 480630, 480631, 490650 };
    void **apps_vtbl = *(void ***)f4_shim_SteamApps();
    bool (*is_dlc_fn)(void *, uint32_t) = (bool (*)(void *, uint32_t))apps_vtbl[7];
    for (int i = 0; i < 6; ++i) {
        assert(f4_steam_is_dlc_installed(dlc_appids[i]) == 1);
        assert(is_dlc_fn(f4_shim_SteamApps(), dlc_appids[i]) == true);
    }

    /* Verify X3DAudio -> Rust 3D spatial stereo panning */
    struct { float x, y, z; } dummy = {0}; (void)dummy;
    typedef struct { float x, y, z; } V3;
    struct { V3 f, t, p, v; void *c; } L = { {0,1,0}, {0,0,1}, {0,0,0}, {0,0,0}, NULL };
    struct { void *c; V3 f, t, p, v; } E = { NULL, {0,-1,0}, {0,0,1}, {20,0,0}, {0,0,0} };
    float mat[2] = {0, 0};
    struct { float *m, *d; uint32_t sc, dc; float a,b,c,dp,ang,dist; } D = { mat, NULL, 1, 2, 0,0,0,0,0,0 };
    f4_shim_X3DAudioCalculate(NULL, &L, &E, 0, &D);
    assert(fabsf(D.dist - 20.0f) < 0.01f);
    assert(mat[1] > mat[0]);

    f4_runtime_shutdown();
    char rm_cmd[600];
    snprintf(rm_cmd, sizeof(rm_cmd), "rm -rf '%s'", tmpdir);
    system(rm_cmd);
    printf("  PASS (Kernel, Rust VFS, All 6 DLCs via SteamApps, X3DAudio 3D pan)\n");
}

static size_t build_dxbc_container(uint8_t *out, uint32_t stage) {
    /* Build authentic DXBC SM5.0 container (stage 1=VS or 0=PS): dcl_temps 2; mov o0, v0; ret */
    uint8_t isgn[44] = {0};
    wr32(isgn, 1); wr32(isgn + 4, 8); wr32(isgn + 8, 32); wr32(isgn + 20, 3);
    isgn[28] = 0x0f; isgn[29] = 0x0f;
    memcpy(isgn + 32, "POSITION\0\0\0\0", 12);

    uint8_t osgn[44] = {0};
    wr32(osgn, 1); wr32(osgn + 4, 8); wr32(osgn + 8, 32);
    wr32(osgn + 16, stage == 1 ? 1u : 0u);
    wr32(osgn + 20, 3); osgn[28] = 0x0f; osgn[29] = 0x0f;
    memcpy(osgn + 32, stage == 1 ? "SV_Position\0" : "SV_Target\0\0\0", 12);

    uint32_t shex_w[10];
    shex_w[0] = (stage << 16) | (5u << 4);
    shex_w[1] = 10;
    shex_w[2] = (2u << 24) | 104u; /* dcl_temps 2 */
    shex_w[3] = 2;
    shex_w[4] = (5u << 24) | 54u;  /* mov o0, v0 */
    shex_w[5] = 2u | (0xfu << 4) | (2u << 12) | (1u << 20);
    shex_w[6] = 0;
    shex_w[7] = 2u | (1u << 2) | (0xe4u << 4) | (1u << 12) | (1u << 20);
    shex_w[8] = 0;
    shex_w[9] = (1u << 24) | 62u;  /* ret */

    uint32_t off0 = 32 + 12;
    uint32_t off1 = off0 + 8 + sizeof(isgn);
    uint32_t off2 = off1 + 8 + sizeof(osgn);
    uint32_t total = off2 + 8 + sizeof(shex_w);

    memset(out, 0, total);
    memcpy(out, "DXBC", 4);
    wr32(out + 20, 1);
    wr32(out + 24, total);
    wr32(out + 28, 3);
    wr32(out + 32, off0);
    wr32(out + 36, off1);
    wr32(out + 40, off2);

    memcpy(out + off0, "ISGN", 4); wr32(out + off0 + 4, sizeof(isgn)); memcpy(out + off0 + 8, isgn, sizeof(isgn));
    memcpy(out + off1, "OSGN", 4); wr32(out + off1 + 4, sizeof(osgn)); memcpy(out + off1 + 8, osgn, sizeof(osgn));
    memcpy(out + off2, "SHEX", 4); wr32(out + off2 + 4, sizeof(shex_w)); memcpy(out + off2 + 8, shex_w, sizeof(shex_w));
    return total;
}

static void test_live_metal_gpu_dxbc_pipeline(void) {
    printf("[test] Apple Silicon Metal D3D11 + Rust DXBC->MSL shader pipeline...\n");
    uint8_t vs_dxbc[512], ps_dxbc[512];
    size_t vs_len = build_dxbc_container(vs_dxbc, 1);
    size_t ps_len = build_dxbc_container(ps_dxbc, 0);

    /* Always verify Rust DXBC SM5.0 -> MSL 3.0 translation */
    char *vs_msl = NULL, *ps_msl = NULL;
    size_t vs_msl_len = 0, ps_msl_len = 0;
    F4DxbcShaderInfo vs_info, ps_info;
    assert(f4_dxbc_translate_to_msl_rust(vs_dxbc, vs_len, NULL, &vs_msl, &vs_msl_len, &vs_info) == 0);
    assert(f4_dxbc_translate_to_msl_rust(ps_dxbc, ps_len, NULL, &ps_msl, &ps_msl_len, &ps_info) == 0);
    assert(vs_info.stage == 1 && vs_info.major_ver == 5 && strstr(vs_msl, "vertex VSOut f4_vs_main") != NULL);
    assert(ps_info.stage == 0 && ps_info.major_ver == 5 && strstr(ps_msl, "fragment float4 f4_ps_main") != NULL);
    f4_rust_free_string(vs_msl);
    f4_rust_free_string(ps_msl);

    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    if (!dev) {
        printf("  PASS (DXBC SM5.0 VS & PS -> MSL verified; live Metal GPU skipped in headless/sandboxed runner)\n");
        return;
    }
    printf("  GPU: %s\n", dev.name.UTF8String);

    void *d3d_dev = NULL, *d3d_ctx = NULL, *sc = NULL;
    int fl = 0;
    assert(f4_shim_D3D11CreateDeviceAndSwapChain(NULL, 1, NULL, 0, NULL, 0, 7, NULL, &sc, &d3d_dev, &fl, &d3d_ctx) == 0);
    assert(d3d_dev != NULL && d3d_ctx != NULL && sc != NULL && fl == 0xb000);

    char err[512] = {0};
    if (f4_metal_compile_dxbc_smoke(vs_dxbc, vs_len, err, sizeof(err)) != 0) {
        fprintf(stderr, "VS Metal compile failed: %s\n", err);
        abort();
    }
    if (f4_metal_compile_dxbc_smoke(ps_dxbc, ps_len, err, sizeof(err)) != 0) {
        fprintf(stderr, "PS Metal compile failed: %s\n", err);
        abort();
    }
    printf("  PASS (DXBC SM5.0 VS & PS translated by Rust and compiled cleanly on %s!)\n", dev.name.UTF8String);
}

int main(void) {
    @autoreleasepool {
        printf("=== MacFO4 Native Apple Silicon Runtime Test Suite ===\n");
        printf("Core: %s\n", f4_rust_core_version());
        test_pe_loader_and_vtable_relocation();
        test_kernel_vfs_and_all_dlcs();
        test_live_metal_gpu_dxbc_pipeline();
        printf("=== ALL RUNTIME & METAL GPU TESTS PASSED ===\n");
    }
    return 0;
}
