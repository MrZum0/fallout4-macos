/* Comprehensive native Apple Silicon runtime, PE loader + data binding, EH/SEH unwind,
 * Base-Game-Only / Optional-DLC filtering, ARM64 F4SE Plugin Host, and LIVE Metal 3
 * D3D11 Deferred CommandList + Indexed Draw + Compute Dispatch test suite for MacFO4. */
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include "f4_runtime.h"
#include "f4_frame_pacing.h"
#include "f4_f4se.h"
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
extern void f4_shim__CxxThrowException(void *, const void *);
extern void *f4_shim_BinkOpen(const char *, uint32_t);
extern void f4_shim_BinkClose(void *);
extern int f4_shim_BinkDoFrame(void *);
extern void f4_shim_BinkNextFrame(void *);
extern int f4_shim_BinkCopyToBufferRect(void *, void *, int32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t);
extern uint16_t f4_shim_RegisterClassA(const void *);
extern void *f4_shim_CreateWindowExA(uint32_t, const char *, const char *, uint32_t, int, int, int, int, void *, void *, void *, void *);
extern void *f4_shim_GetActiveWindow(void);
extern void *f4_shim_FindWindowA(const char *, const char *);
extern uint32_t f4_shim_GetPrivateProfileStringA(const char *, const char *, const char *, char *, uint32_t, const char *);
extern int32_t f4_shim_RegQueryValueExA(void *, const char *, uint32_t *, uint32_t *, uint8_t *, uint32_t *);
extern void f4_shim__initterm(void (**)(void), void (**)(void));
extern int32_t f4_shim_CreateDXGIFactory(const void *, void **);
extern int f4_shim_NvAPI_Initialize(void);

static int g_dummy_native_fn_called = 0;
static void dummy_native_fn(void) { g_dummy_native_fn_called++; }
static uint64_t g_test_pe_data_slot = 0;

/* Override weak symbols to prove BOTH .reloc vtable patching AND PE .data/.rdata symbol binding */
void *f4_lookup_native_fn(uint64_t pe_va) {
    if (pe_va == 0x140001080ULL) return (void *)(uintptr_t)&dummy_native_fn;
    return NULL;
}
size_t f4_native_fn_table_count(void) { return 1; }
size_t f4_pe_data_binding_count(void) { return 1; }
uint32_t f4_pe_bind_data_symbols(void) {
    void *src = f4_pe_va_to_host(0x140002010ULL);
    if (src) {
        memcpy(&g_test_pe_data_slot, src, sizeof(g_test_pe_data_slot));
        return 1;
    }
    return 0;
}

static void wr16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
static void wr32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); p[2] = (uint8_t)(v >> 16); p[3] = (uint8_t)(v >> 24);
}
static void wr64(uint8_t *p, uint64_t v) { wr32(p, (uint32_t)v); wr32(p + 4, (uint32_t)(v >> 32)); }

static void test_pe_loader_data_binding_and_eh(void) {
    printf("[test] PE32+ loader + .reloc vtable binding + .rdata binding + C++ EH unwind...\n");
    uint8_t *pe = (uint8_t *)calloc(1, 0x5000);
    pe[0] = 'M'; pe[1] = 'Z';
    wr32(pe + 0x3c, 0x80);
    uint8_t *nt = pe + 0x80;
    memcpy(nt, "PE\0\0", 4);
    wr16(nt + 4, 0x8664);
    wr16(nt + 6, 3);
    wr16(nt + 20, 0xf0);
    uint8_t *opt = nt + 24;
    wr16(opt, 0x20b);
    wr32(opt + 16, 0x1080);
    wr64(opt + 24, 0x140000000ULL);
    wr32(opt + 56, 0x5000);
    wr32(opt + 60, 0x400);
    wr32(opt + 108, 16);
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

    wr64(pe + 0x2000, 0x140001080ULL);
    wr64(pe + 0x2010, 0xF4110163CAFEBABEULL);
    wr32(pe + 0x3000, 0x2000);
    wr32(pe + 0x3004, 12);
    wr16(pe + 0x3008, (10u << 12) | 0u);

    F4PeImageInfo info;
    assert(f4_pe_load_memory(pe, 0x5000, &info) == 0);
    assert(info.relocs_applied == 1);
    assert(info.native_vtables_patched == 1);
    assert(info.data_symbols_bound == 1);
    assert(g_test_pe_data_slot == 0xF4110163CAFEBABEULL);

    uint64_t *vtable_slot = (uint64_t *)f4_pe_va_to_host(0x140002000ULL);
    assert(vtable_slot != NULL);
    void (*fn)(void) = (void (*)(void))(uintptr_t)(*vtable_slot);
    fn();
    assert(g_dummy_native_fn_called == 1);
    f4_pe_unload();
    free(pe);

    /* Verify MSVC C++ EH unwind (_CxxThrowException caught cleanly by f4_eh_try_invoke) */
    uint32_t caught_code = 0;
    int sentinel = 42;
    void (^throw_fn)(void *) = ^(void *ctx) { f4_shim__CxxThrowException(ctx, NULL); };
    (void)throw_fn;
    struct { int *ptr; } eh_ctx = { &sentinel };
    extern void f4_shim_RaiseException(uint32_t, uint32_t, uint32_t, const uintptr_t *);
    (void)f4_shim_RaiseException;
    /* Use plain C helper trampoline via static function below */
    extern void test_throw_helper(void *ctx);
    int caught = f4_eh_try_invoke(test_throw_helper, &eh_ctx, &caught_code);
    assert(caught == 1);
    assert(caught_code == 0xE06D7363u);
    assert(f4_eh_last_exception_object() == &eh_ctx);
    printf("  PASS (vtable reloc + PE .rdata binding + MSVC C++ EH unwind 0x%08x)\n", caught_code);
}

void test_throw_helper(void *ctx) {
    f4_shim__CxxThrowException(ctx, NULL);
}

static void write_tes4_file(const char *path) {
    FILE *f = fopen(path, "wb");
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

static void test_kernel_vfs_optional_dlcs_and_f4se(void) {
    printf("[test] Win32 Kernel + Rust VFS + Base-Only/Partial DLCs + ARM64 F4SE Plugin Host...\n");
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

    char tmpdir[] = "/tmp/macfo4_rt_test_XXXXXX";
    assert(mkdtemp(tmpdir) != NULL);
    char data_dir[512], docs_dir[512], f4se_dir[512], f4se_root[512];
    snprintf(data_dir, sizeof(data_dir), "%s/Data", tmpdir);
    snprintf(docs_dir, sizeof(docs_dir), "%s/Docs", tmpdir);
    snprintf(f4se_root, sizeof(f4se_root), "%s/Data/F4SE", tmpdir);
    snprintf(f4se_dir, sizeof(f4se_dir), "%s/Data/F4SE/Plugins", tmpdir);
    mkdir(data_dir, 0755);
    mkdir(docs_dir, 0755);
    mkdir(f4se_root, 0755);
    mkdir(f4se_dir, 0755);

    /* 1) Base-Game-Only install (ONLY Fallout4.esm, zero DLCs!) */
    char base_esm[600];
    snprintf(base_esm, sizeof(base_esm), "%s/Fallout4.esm", data_dir);
    write_tes4_file(base_esm);

    char ini_path[600];
    snprintf(ini_path, sizeof(ini_path), "%s/Fallout4.ini", tmpdir);
    FILE *fi = fopen(ini_path, "wb");
    fputs("[General]\nsLanguage=en\n", fi);
    fclose(fi);

    /* Compile a real native ARM64 F4SE plugin .dylib + place a dummy Win64 .dll alongside it */
    char plug_src[600], plug_dylib[600], fake_dll[600], marker_file[600];
    snprintf(plug_src, sizeof(plug_src), "%s/test_plugin.c", tmpdir);
    snprintf(plug_dylib, sizeof(plug_dylib), "%s/test_macfo4_plugin.dylib", f4se_dir);
    snprintf(fake_dll, sizeof(fake_dll), "%s/legacy_win64.dll", f4se_dir);
    snprintf(marker_file, sizeof(marker_file), "%s/f4se_ran.txt", tmpdir);

    FILE *fdll = fopen(fake_dll, "wb");
    fputs("MZ", fdll);
    fclose(fdll);

    FILE *fsrc = fopen(plug_src, "wb");
    fprintf(fsrc,
        "#include <stdbool.h>\n"
        "#include <stdint.h>\n"
        "#include <stdio.h>\n"
        "typedef struct { uint32_t iv; const char *name; uint32_t ver; } PI;\n"
        "typedef struct { const char *s; uint32_t t; uint32_t len; void *d; } Msg;\n"
        "typedef struct { uint32_t iv; bool (*Reg)(uint32_t, const char*, void(*)(Msg*)); } MsgI;\n"
        "typedef struct { uint32_t iv; void (*Add)(void(*)(void*), void*); } TaskI;\n"
        "typedef struct { uint32_t fv, rv, ev, isE; void *(*QI)(uint32_t); uint32_t (*GH)(void); } F4I;\n"
        "static int g_post_load = 0;\n"
        "static void on_task(void *ctx) { (void)ctx; FILE *f = fopen(\"%s\", \"wb\"); if (f) { fprintf(f, \"OK:%%d\\n\", g_post_load); fclose(f); } }\n"
        "static void on_msg(Msg *m) { if (m->t == 0) g_post_load++; }\n"
        "bool F4SEPlugin_Query(const F4I *f4, PI *info) { (void)f4; info->iv = 1; info->name = \"MacFO4TestPlug\"; info->ver = 1; return true; }\n"
        "bool F4SEPlugin_Load(const F4I *f4) {\n"
        "  MsgI *m = (MsgI*)f4->QI(1); if (m) m->Reg(f4->GH(), \"F4SE\", on_msg);\n"
        "  TaskI *t = (TaskI*)f4->QI(5); if (t) t->Add(on_task, 0);\n"
        "  return true;\n"
        "}\n",
        marker_file);
    fclose(fsrc);

    char cc_cmd[1600];
    snprintf(cc_cmd, sizeof(cc_cmd), "clang -target arm64-apple-macos14.0 -dynamiclib -O2 '%s' -o '%s'", plug_src, plug_dylib);
    assert(system(cc_cmd) == 0);

    F4RuntimeConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    snprintf(cfg.game_root, sizeof(cfg.game_root), "%s", tmpdir);
    snprintf(cfg.user_docs, sizeof(cfg.user_docs), "%s", docs_dir);
    cfg.width = 1920; cfg.height = 1080; cfg.steam_enabled = 1; cfg.backend = F4_BACKEND_METAL_NATIVE;
    assert(f4_runtime_init(&cfg) == 0);

    /* Verify Base-Game-Only: SteamApps reports 0/6 DLCs installed and base game works cleanly! */
    uint32_t dlc_appids[6] = { 435870, 435880, 435881, 480630, 480631, 490650 };
    void **apps_vtbl = *(void ***)f4_shim_SteamApps();
    bool (*is_dlc_fn)(void *, uint32_t) = (bool (*)(void *, uint32_t))apps_vtbl[7];
    for (int i = 0; i < 6; ++i) {
        assert(f4_steam_is_dlc_installed(dlc_appids[i]) == 0);
        assert(is_dlc_fn(f4_shim_SteamApps(), dlc_appids[i]) == false);
    }

    /* Verify ARM64 F4SE Plugin Host loaded .dylib, skipped .dll, dispatched PostLoad, and ran queued task */
    assert(f4_f4se_flush_tasks() == 1);
    F4SEHostStats fstats;
    f4_f4se_get_stats(&fstats);
    assert(fstats.loaded_arm64_plugins == 1);
    assert(fstats.skipped_win64_dlls == 1);
    assert(fstats.messages_dispatched >= 2);
    assert(fstats.tasks_executed == 1);
    FILE *fm = fopen(marker_file, "rb");
    assert(fm != NULL);
    char mtxt[32] = {0};
    fread(mtxt, 1, sizeof(mtxt) - 1, fm);
    fclose(fm);
    assert(strstr(mtxt, "OK:1") != NULL);

    /* 2) Now install 2 DLCs (Automatron + Far Harbor) and verify partial DLC selection via DLCList.txt! */
    char dlc1[600], dlc2[600], ptxt[600], dlctxt[600];
    snprintf(dlc1, sizeof(dlc1), "%s/DLCRobot.esm", data_dir);
    snprintf(dlc2, sizeof(dlc2), "%s/DLCCoast.esm", data_dir);
    snprintf(ptxt, sizeof(ptxt), "%s/Plugins.txt", docs_dir);
    snprintf(dlctxt, sizeof(dlctxt), "%s/DLCList.txt", docs_dir);
    write_tes4_file(dlc1);
    write_tes4_file(dlc2);
    /* Enable ONLY Far Harbor (DLCCoast.esm) while Automatron is on disk but disabled */
    assert(f4_plugins_write_filtered_load_order(data_dir, ptxt, dlctxt, "DLCCoast.esm") == 1);
    f4_steam_init_runtime(data_dir);
    assert(f4_steam_is_dlc_installed(435881) == 1); /* Far Harbor enabled */
    assert(f4_steam_is_dlc_installed(435870) == 0); /* Automatron disabled by user DLCList.txt */

    /* Verify runtime Base-Only override */
    f4_steam_set_base_only(1);
    assert(f4_steam_is_dlc_installed(435881) == 0);
    f4_steam_set_base_only(0);

    /* Verify case-insensitive Windows backslash open via CreateFileA */
    void *fh = f4_shim_CreateFileA("C:\\FALLOUT4.INI", 0x80000000u, 1, NULL, 3, 0, NULL);
    assert(fh != (void *)(uintptr_t)-1);
    char buf[64] = {0};
    uint32_t got = 0;
    assert(f4_shim_ReadFile(fh, buf, sizeof(buf) - 1, &got, NULL) == 1);
    assert(strstr(buf, "sLanguage=en") != NULL);
    assert(f4_shim_CloseHandle(fh) == 1);

    /* Verify X3DAudio -> Rust 3D spatial stereo panning */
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
    printf("  PASS (Base-Only 0/6 DLC, Partial 1/2 DLC filter, ARM64 F4SE plugin + task queue, VFS, X3DAudio)\n");
}

static size_t build_dxbc_passthru_vs(uint8_t *out) {
    /* VS SM5.0 with 2 inputs (POSITION v0, COLOR v1) -> 2 outputs (SV_Position o0, COLOR o1) */
    uint8_t isgn[80] = {0};
    wr32(isgn, 2); wr32(isgn + 4, 8);
    uint32_t s0 = 8 + 48, s1 = s0 + 12;
    wr32(isgn + 8, s0); wr32(isgn + 20, 3); wr32(isgn + 24, 0); isgn[28] = 0x0f; isgn[29] = 0x0f;
    wr32(isgn + 32, s1); wr32(isgn + 44, 3); wr32(isgn + 48, 1); isgn[52] = 0x0f; isgn[53] = 0x0f;
    memcpy(isgn + s0, "POSITION\0\0\0\0", 12);
    memcpy(isgn + s1, "COLOR\0\0\0\0\0\0\0", 12);

    uint8_t osgn[80] = {0};
    wr32(osgn, 2); wr32(osgn + 4, 8);
    wr32(osgn + 8, s0); wr32(osgn + 16, 1); wr32(osgn + 20, 3); wr32(osgn + 24, 0); osgn[28] = 0x0f; osgn[29] = 0x0f;
    wr32(osgn + 32, s1); wr32(osgn + 44, 3); wr32(osgn + 48, 1); osgn[52] = 0x0f; osgn[53] = 0x0f;
    memcpy(osgn + s0, "SV_Position\0", 12);
    memcpy(osgn + s1, "COLOR\0\0\0\0\0\0\0", 12);

    uint32_t shex_w[15];
    shex_w[0] = (1u << 16) | (5u << 4);
    shex_w[1] = 15;
    shex_w[2] = (2u << 24) | 104u; shex_w[3] = 2; /* dcl_temps 2 */
    /* mov o0, v0 */
    shex_w[4] = (5u << 24) | 54u;
    shex_w[5] = 2u | (0xfu << 4) | (2u << 12) | (1u << 20); shex_w[6] = 0;
    shex_w[7] = 2u | (1u << 2) | (0xe4u << 4) | (1u << 12) | (1u << 20); shex_w[8] = 0;
    /* mov o1, v1 */
    shex_w[9] = (5u << 24) | 54u;
    shex_w[10] = 2u | (0xfu << 4) | (2u << 12) | (1u << 20); shex_w[11] = 1;
    shex_w[12] = 2u | (1u << 2) | (0xe4u << 4) | (1u << 12) | (1u << 20); shex_w[13] = 1;
    shex_w[14] = (1u << 24) | 62u; /* ret */

    uint32_t off0 = 44, off1 = off0 + 8 + sizeof(isgn), off2 = off1 + 8 + sizeof(osgn);
    uint32_t total = off2 + 8 + sizeof(shex_w);
    memset(out, 0, total);
    memcpy(out, "DXBC", 4); wr32(out + 20, 1); wr32(out + 24, total); wr32(out + 28, 3);
    wr32(out + 32, off0); wr32(out + 36, off1); wr32(out + 40, off2);
    memcpy(out + off0, "ISGN", 4); wr32(out + off0 + 4, sizeof(isgn)); memcpy(out + off0 + 8, isgn, sizeof(isgn));
    memcpy(out + off1, "OSGN", 4); wr32(out + off1 + 4, sizeof(osgn)); memcpy(out + off1 + 8, osgn, sizeof(osgn));
    memcpy(out + off2, "SHEX", 4); wr32(out + off2 + 4, sizeof(shex_w)); memcpy(out + off2 + 8, shex_w, sizeof(shex_w));
    return total;
}

static size_t build_dxbc_color_ps(uint8_t *out) {
    /* PS SM5.0 with 2 inputs (SV_Position v0, COLOR v1) -> mov o0, v1; ret */
    uint8_t isgn[80] = {0};
    wr32(isgn, 2); wr32(isgn + 4, 8);
    uint32_t s0 = 8 + 48, s1 = s0 + 12;
    wr32(isgn + 8, s0); wr32(isgn + 16, 1); wr32(isgn + 20, 3); wr32(isgn + 24, 0); isgn[28] = 0x0f; isgn[29] = 0x0f;
    wr32(isgn + 32, s1); wr32(isgn + 44, 3); wr32(isgn + 48, 1); isgn[52] = 0x0f; isgn[53] = 0x0f;
    memcpy(isgn + s0, "SV_Position\0", 12);
    memcpy(isgn + s1, "COLOR\0\0\0\0\0\0\0", 12);

    uint8_t osgn[44] = {0};
    wr32(osgn, 1); wr32(osgn + 4, 8); wr32(osgn + 8, 32); wr32(osgn + 20, 3); osgn[28] = 0x0f; osgn[29] = 0x0f;
    memcpy(osgn + 32, "SV_Target\0\0\0", 12);

    uint32_t shex_w[10];
    shex_w[0] = (0u << 16) | (5u << 4);
    shex_w[1] = 10;
    shex_w[2] = (2u << 24) | 104u; shex_w[3] = 2;
    shex_w[4] = (5u << 24) | 54u; /* mov o0, v1 */
    shex_w[5] = 2u | (0xfu << 4) | (2u << 12) | (1u << 20); shex_w[6] = 0;
    shex_w[7] = 2u | (1u << 2) | (0xe4u << 4) | (1u << 12) | (1u << 20); shex_w[8] = 1;
    shex_w[9] = (1u << 24) | 62u;

    uint32_t off0 = 44, off1 = off0 + 8 + sizeof(isgn), off2 = off1 + 8 + sizeof(osgn);
    uint32_t total = off2 + 8 + sizeof(shex_w);
    memset(out, 0, total);
    memcpy(out, "DXBC", 4); wr32(out + 20, 1); wr32(out + 24, total); wr32(out + 28, 3);
    wr32(out + 32, off0); wr32(out + 36, off1); wr32(out + 40, off2);
    memcpy(out + off0, "ISGN", 4); wr32(out + off0 + 4, sizeof(isgn)); memcpy(out + off0 + 8, isgn, sizeof(isgn));
    memcpy(out + off1, "OSGN", 4); wr32(out + off1 + 4, sizeof(osgn)); memcpy(out + off1 + 8, osgn, sizeof(osgn));
    memcpy(out + off2, "SHEX", 4); wr32(out + off2 + 4, sizeof(shex_w)); memcpy(out + off2 + 8, shex_w, sizeof(shex_w));
    return total;
}

static size_t build_dxbc_compute_cs(uint8_t *out) {
    /* CS SM5.0: mov o0, float4(1.0, 2.0, 3.0, 4.0); ret -> writes into uav0[tid.x] */
    uint32_t shex_w[13];
    shex_w[0] = (5u << 16) | (5u << 4);
    shex_w[1] = 13;
    shex_w[2] = (2u << 24) | 104u; shex_w[3] = 2;
    shex_w[4] = (8u << 24) | 54u; /* mov o0, imm4 */
    shex_w[5] = 2u | (0xfu << 4) | (2u << 12) | (1u << 20); shex_w[6] = 0;
    shex_w[7] = 2u | (4u << 12); /* OPERAND_IMM32, 4-comp */
    float vals[4] = { 1.0f, 2.0f, 3.0f, 4.0f };
    memcpy(&shex_w[8], vals, 16);
    shex_w[12] = (1u << 24) | 62u;

    uint32_t off0 = 36;
    uint32_t total = off0 + 8 + sizeof(shex_w);
    memset(out, 0, total);
    memcpy(out, "DXBC", 4); wr32(out + 20, 1); wr32(out + 24, total); wr32(out + 28, 1);
    wr32(out + 32, off0);
    memcpy(out + off0, "SHEX", 4); wr32(out + off0 + 4, sizeof(shex_w)); memcpy(out + off0 + 8, shex_w, sizeof(shex_w));
    return total;
}

static size_t build_dxbc_mrt_ps(uint8_t *out) {
    /* PS SM5.0 Deferred PBR G-Buffer MRT:
     *   o0 (SV_Target0 Albedo) = v1
     *   o1 (SV_Target1 Normal) = float4(0.5, 0.5, 1.0, 1.0) */
    uint8_t isgn[80] = {0};
    wr32(isgn, 2); wr32(isgn + 4, 8);
    uint32_t s0 = 8 + 48, s1 = s0 + 12;
    wr32(isgn + 8, s0); wr32(isgn + 16, 1); wr32(isgn + 20, 3); wr32(isgn + 24, 0); isgn[28] = 0x0f; isgn[29] = 0x0f;
    wr32(isgn + 32, s1); wr32(isgn + 44, 3); wr32(isgn + 48, 1); isgn[52] = 0x0f; isgn[53] = 0x0f;
    memcpy(isgn + s0, "SV_Position\0", 12);
    memcpy(isgn + s1, "COLOR\0\0\0\0\0\0\0", 12);

    uint8_t osgn[68] = {0};
    wr32(osgn, 2); wr32(osgn + 4, 8);
    uint32_t os0 = 8 + 48;
    wr32(osgn + 8, os0);  wr32(osgn + 12, 0); wr32(osgn + 20, 3); wr32(osgn + 24, 0); osgn[28] = 0x0f; osgn[29] = 0x0f;
    wr32(osgn + 32, os0); wr32(osgn + 36, 1); wr32(osgn + 44, 3); wr32(osgn + 48, 1); osgn[52] = 0x0f; osgn[53] = 0x0f;
    memcpy(osgn + os0, "SV_Target\0\0\0", 12);

    uint32_t shex_w[18];
    shex_w[0] = (0u << 16) | (5u << 4);
    shex_w[1] = 18;
    shex_w[2] = (2u << 24) | 104u; shex_w[3] = 2;
    /* mov o0, v1 */
    shex_w[4] = (5u << 24) | 54u;
    shex_w[5] = 2u | (0xfu << 4) | (2u << 12) | (1u << 20); shex_w[6] = 0;
    shex_w[7] = 2u | (1u << 2) | (0xe4u << 4) | (1u << 12) | (1u << 20); shex_w[8] = 1;
    /* mov o1, float4(0.5, 0.5, 1.0, 1.0) */
    shex_w[9] = (8u << 24) | 54u;
    shex_w[10] = 2u | (0xfu << 4) | (2u << 12) | (1u << 20); shex_w[11] = 1;
    shex_w[12] = 2u | (4u << 12);
    float nrm[4] = { 0.5f, 0.5f, 1.0f, 1.0f };
    memcpy(&shex_w[13], nrm, 16);
    shex_w[17] = (1u << 24) | 62u;

    uint32_t off0 = 44, off1 = off0 + 8 + sizeof(isgn), off2 = off1 + 8 + sizeof(osgn);
    uint32_t total = off2 + 8 + sizeof(shex_w);
    memset(out, 0, total);
    memcpy(out, "DXBC", 4); wr32(out + 20, 1); wr32(out + 24, total); wr32(out + 28, 3);
    wr32(out + 32, off0); wr32(out + 36, off1); wr32(out + 40, off2);
    memcpy(out + off0, "ISGN", 4); wr32(out + off0 + 4, sizeof(isgn)); memcpy(out + off0 + 8, isgn, sizeof(isgn));
    memcpy(out + off1, "OSGN", 4); wr32(out + off1 + 4, sizeof(osgn)); memcpy(out + off1 + 8, osgn, sizeof(osgn));
    memcpy(out + off2, "SHEX", 4); wr32(out + off2 + 4, sizeof(shex_w)); memcpy(out + off2 + 8, shex_w, sizeof(shex_w));
    return total;
}

static void test_havok_frame_pacer(void) {
    printf("[test] Unified Havok High-FPS Frame Pacer (60 Hz & 120 Hz ProMotion)...\n");
    F4PacingConfig c60 = { F4_PACING_HAVOK_60, 60, 60, 1, 1 };
    F4PacingPlan p60 = f4_pacing_compute_plan(&c60);
    assert(p60.owner == F4_PACE_OWNER_METAL_VSYNC);
    assert(p60.target_fps == 60);
    assert(fabsf(p60.havok_max_time - (1.0f / 60.0f)) < 0.0001f);

    F4PacingConfig c120 = { F4_PACING_PROMOTION_120, 120, 120, 1, 1 };
    F4PacingPlan p120 = f4_pacing_compute_plan(&c120);
    assert(p120.owner == F4_PACE_OWNER_METAL_VSYNC);
    assert(p120.target_fps == 120);
    assert(fabsf(p120.havok_max_time - (1.0f / 120.0f)) < 0.0001f);

    F4PacingConfig c90 = { F4_PACING_PROMOTION_120, 90, 120, 1, 1 };
    F4PacingPlan p90 = f4_pacing_compute_plan(&c90);
    assert(p90.owner == F4_PACE_OWNER_CPU_HYBRID);
    assert(p90.target_fps == 90);

    assert(fabsf(f4_pacing_clamp_havok_dt(0.0001f, &p120) - p120.min_dt_sec) < 1e-6f);
    assert(fabsf(f4_pacing_clamp_havok_dt(0.5000f, &p120) - p120.max_dt_sec) < 1e-6f);
    assert(fabsf(f4_pacing_clamp_havok_dt(0.0083f, &p120) - 0.0083f) < 1e-6f);

    F4FramePacer pacer;
    F4PacingConfig cfast = { F4_PACING_UNLIMITED, 0, 120, 0, 1 };
    f4_pacer_init(&pacer, &cfast);
    f4_pacer_begin_frame(&pacer);
    float dt = f4_pacer_wait_present(&pacer);
    assert(dt >= pacer.plan.min_dt_sec && dt <= pacer.plan.max_dt_sec);
    assert(pacer.frame_index == 1);
    printf("  PASS (60Hz fMaxTime=%.4f, 120Hz ProMotion fMaxTime=%.4f, single-owner & delta clamp)\n",
           p60.havok_max_time, p120.havok_max_time);
}

static void test_xaudio2_com_and_mixer(void) {
    printf("[test] COM-ABI XAudio2 + X3DAudio + Real-Time Stereo PCM Mixer...\n");
    setenv("MACFO4_HEADLESS_AUDIO", "1", 1);
    float pk_l = 0.0f, pk_r = 0.0f;
    uint32_t mixed = 0;
    int rc = f4_xaudio2_render_mix_test(&pk_l, &pk_r, &mixed);
    assert(rc == 0);
    assert(mixed == 256);
    assert(pk_r > pk_l && pk_r > 0.2f);
    printf("  PASS (COM IXAudio2SourceVoice mixed %u stereo frames, peak L=%.3f R=%.3f)\n", mixed, pk_l, pk_r);
}

static void test_bink2_and_avfoundation_video(void) {
    printf("[test] Bink2 (KB2i) header parser + AVFoundation hardware BGRA32 video decode...\n");
    char tmpdir[] = "/tmp/macfo4_bink_test_XXXXXX";
    assert(mkdtemp(tmpdir) != NULL);

    /* 1) Real Bink2 KB2i header parsing */
    char bk2_path[512];
    snprintf(bk2_path, sizeof(bk2_path), "%s/intro.bk2", tmpdir);
    uint8_t hdr[44] = {0};
    memcpy(hdr, "KB2i", 4);
    wr32(hdr + 4, 1024);
    wr32(hdr + 8, 600);   /* frames */
    wr32(hdr + 20, 1280); /* width */
    wr32(hdr + 24, 720);  /* height */
    wr32(hdr + 28, 30);   /* fps_num */
    wr32(hdr + 32, 1);    /* fps_den */
    FILE *fb = fopen(bk2_path, "wb");
    assert(fb != NULL);
    fwrite(hdr, 1, sizeof(hdr), fb);
    fclose(fb);

    void *bh = f4_shim_BinkOpen(bk2_path, 0);
    assert(bh != NULL);
    uint32_t bw = 0, bhh = 0, bfr = 0, bfn = 0, bfd = 0;
    int bhw = 0;
    assert(f4_bink_get_info(bh, &bw, &bhh, &bfr, &bfn, &bfd, &bhw) == 0);
    assert(bw == 1280 && bhh == 720 && bfr == 600 && bfn == 30 && bfd == 1);
    f4_shim_BinkClose(bh);

    /* 2) Real AVFoundation AVAssetReader BGRA32 decode using a live-generated 64x64 .mov */
    int av_decoded_ok = 0;
    @autoreleasepool {
        NSString *movPath = [NSString stringWithFormat:@"%s/test_av.mov", tmpdir];
        NSURL *movUrl = [NSURL fileURLWithPath:movPath];
        NSError *werr = nil;
        AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:movUrl fileType:AVFileTypeQuickTimeMovie error:&werr];
        if (writer && !werr) {
            NSDictionary *vset = @{
                AVVideoCodecKey: AVVideoCodecTypeJPEG,
                AVVideoWidthKey: @64,
                AVVideoHeightKey: @64,
            };
            AVAssetWriterInput *win = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:vset];
            NSDictionary *pba = @{
                (NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
                (NSString *)kCVPixelBufferWidthKey: @64,
                (NSString *)kCVPixelBufferHeightKey: @64,
            };
            AVAssetWriterInputPixelBufferAdaptor *adaptor =
                [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:win sourcePixelBufferAttributes:pba];
            if ([writer canAddInput:win]) {
                [writer addInput:win];
                if ([writer startWriting]) {
                    [writer startSessionAtSourceTime:kCMTimeZero];
                    CVPixelBufferRef pb = NULL;
                    CVPixelBufferPoolCreatePixelBuffer(NULL, adaptor.pixelBufferPool, &pb);
                    if (pb) {
                        CVPixelBufferLockBaseAddress(pb, 0);
                        uint8_t *base = (uint8_t *)CVPixelBufferGetBaseAddress(pb);
                        size_t bpr = CVPixelBufferGetBytesPerRow(pb);
                        for (int y = 0; y < 64; ++y) {
                            for (int x = 0; x < 64; ++x) {
                                uint8_t *px = base + y * bpr + x * 4;
                                px[0] = 32;  /* B */
                                px[1] = 220; /* G */
                                px[2] = 64;  /* R */
                                px[3] = 255; /* A */
                            }
                        }
                        CVPixelBufferUnlockBaseAddress(pb, 0);
                        [adaptor appendPixelBuffer:pb withPresentationTime:kCMTimeZero];
                        CVPixelBufferRelease(pb);
                    }
                    [win markAsFinished];
                    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
                    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(sem); }];
                    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
                    if (writer.status == AVAssetWriterStatusCompleted) {
                        void *vh = f4_shim_BinkOpen(movPath.UTF8String, 0);
                        assert(vh != NULL);
                        uint32_t vw = 0, vh_out = 0;
                        int vhw = 0;
                        assert(f4_bink_get_info(vh, &vw, &vh_out, NULL, NULL, NULL, &vhw) == 0);
                        assert(vhw == 1 && vw == 64 && vh_out == 64);
                        f4_shim_BinkDoFrame(vh);
                        uint8_t out_buf[64 * 64 * 4] = {0};
                        f4_shim_BinkCopyToBufferRect(vh, out_buf, 64 * 4, 64, 0, 0, 0, 0, 64, 64, 0);
                        uint8_t *center = out_buf + (32 * 64 + 32) * 4;
                        assert(center[1] >= 180 && center[3] >= 250);
                        f4_shim_BinkClose(vh);
                        av_decoded_ok = 1;
                    }
                }
            }
        }
    }

    char rm_cmd[600];
    snprintf(rm_cmd, sizeof(rm_cmd), "rm -rf '%s'", tmpdir);
    system(rm_cmd);
    printf("  PASS (KB2i 1280x720@30 header parsed; AVFoundation BGRA32 live decode=%s)\n",
           av_decoded_ok ? "VERIFIED" : "sandbox-skipped");
}

static void test_live_metal_gpu_dxbc_pipeline(void) {
    printf("[test] Apple Silicon Metal 3 D3D11 Deferred Draw + MRT G-Buffer + MetalFX + Compute...\n");
    uint8_t vs_dxbc[512], ps_dxbc[512], mrt_ps_dxbc[512], cs_dxbc[512];
    size_t vs_len = build_dxbc_passthru_vs(vs_dxbc);
    size_t ps_len = build_dxbc_color_ps(ps_dxbc);
    size_t mrt_len = build_dxbc_mrt_ps(mrt_ps_dxbc);
    size_t cs_len = build_dxbc_compute_cs(cs_dxbc);

    char *vs_msl = NULL, *ps_msl = NULL, *mrt_msl = NULL, *cs_msl = NULL;
    size_t vs_msl_len = 0, ps_msl_len = 0, mrt_msl_len = 0, cs_msl_len = 0;
    F4DxbcShaderInfo vs_info, ps_info, mrt_info, cs_info;
    assert(f4_dxbc_translate_to_msl_rust(vs_dxbc, vs_len, NULL, &vs_msl, &vs_msl_len, &vs_info) == 0);
    assert(f4_dxbc_translate_to_msl_rust(ps_dxbc, ps_len, NULL, &ps_msl, &ps_msl_len, &ps_info) == 0);
    assert(f4_dxbc_translate_to_msl_rust(mrt_ps_dxbc, mrt_len, NULL, &mrt_msl, &mrt_msl_len, &mrt_info) == 0);
    assert(f4_dxbc_translate_to_msl_rust(cs_dxbc, cs_len, NULL, &cs_msl, &cs_msl_len, &cs_info) == 0);
    assert(vs_info.stage == 1 && strstr(vs_msl, "vertex VSOut f4_vs_main") != NULL);
    assert(ps_info.stage == 0 && strstr(ps_msl, "fragment float4 f4_ps_main") != NULL);
    assert(mrt_info.stage == 0 && mrt_info.output_count == 2 && strstr(mrt_msl, "[[color(1)]]") != NULL);
    assert(cs_info.stage == 5 && strstr(cs_msl, "kernel void f4_cs_main") != NULL);
    f4_rust_free_string(vs_msl);
    f4_rust_free_string(ps_msl);
    f4_rust_free_string(mrt_msl);
    f4_rust_free_string(cs_msl);

    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    if (!dev) {
        printf("  PASS (DXBC SM5.0 VS/PS/MRT/CS -> MSL verified; live Metal GPU skipped in sandboxed runner)\n");
        return;
    }
    printf("  GPU: %s (MetalFX available=%d)\n", dev.name.UTF8String, f4_d3d11_metalfx_available());

    uint8_t px[4] = {0};
    float cs_out[4] = {0};
    int rc = f4_metal_render_pipeline_smoke(vs_dxbc, vs_len, ps_dxbc, ps_len, cs_dxbc, cs_len, px, cs_out);
    if (rc != 0) {
        fprintf(stderr, "f4_metal_render_pipeline_smoke failed: %d\n", rc);
        abort();
    }
    /* Expected Pip-Boy green pixel (0.25, 1.0, 0.5, 1.0) -> ~(64, 255, 128, 255) */
    assert(px[0] >= 60 && px[0] <= 68);
    assert(px[1] >= 250);
    assert(px[2] >= 124 && px[2] <= 132);
    assert(px[3] >= 250);
    /* Expected compute shader UAV output (1.0, 2.0, 3.0, 4.0) */
    assert(fabsf(cs_out[0] - 1.0f) < 0.01f && fabsf(cs_out[3] - 4.0f) < 0.01f);

    /* Live 2-target Deferred PBR MRT G-Buffer + Depth + MetalFX Spatial Scaler (16x16 -> 32x32) */
    uint8_t alb[4] = {0}, nrm[4] = {0}, ups[4] = {0};
    int mfx_used = 0;
    int mrc = f4_metal_mrt_and_metalfx_smoke(vs_dxbc, vs_len, mrt_ps_dxbc, mrt_len, alb, nrm, ups, &mfx_used);
    if (mrc != 0) {
        fprintf(stderr, "f4_metal_mrt_and_metalfx_smoke failed: %d\n", mrc);
        abort();
    }
    /* Expected Albedo ~(204, 102, 51, 255), Normal ~(128, 128, 255, 255) */
    assert(alb[0] >= 198 && alb[0] <= 210 && alb[1] >= 96 && alb[1] <= 108 && alb[2] >= 46 && alb[2] <= 56);
    assert(nrm[0] >= 124 && nrm[0] <= 132 && nrm[1] >= 124 && nrm[1] <= 132 && nrm[2] >= 250);
    assert(mfx_used == 1);
    assert(ups[0] >= 190 && ups[0] <= 220 && ups[1] >= 88 && ups[1] <= 116 && ups[2] >= 40 && ups[2] <= 64);

    printf("  PASS (Deferred RGBA=[%u,%u,%u,%u], Compute=[%.0f,%.0f,%.0f,%.0f], MRT Albedo=[%u,%u,%u,%u] Normal=[%u,%u,%u,%u], MetalFX 32x32=[%u,%u,%u,%u] on %s!)\n",
           px[0], px[1], px[2], px[3], cs_out[0], cs_out[1], cs_out[2], cs_out[3],
           alb[0], alb[1], alb[2], alb[3], nrm[0], nrm[1], nrm[2], nrm[3],
           ups[0], ups[1], ups[2], ups[3], dev.name.UTF8String);
}

static int g_initterm_ctor_ran = 0;
static void test_initterm_native_ctor(void) { g_initterm_ctor_ran++; }

static void test_win32_user_dxgi_and_pe_addressing(void) {
    printf("[test] Win32 User32/INI/Registry + safe _initterm + DXGI Adapter/Output COM vtables...\n");
    void *hwnd = f4_shim_CreateWindowExA(0, "Fallout4", "Fallout4", 0, 0, 0, 1920, 1080, NULL, NULL, NULL, NULL);
    assert(hwnd != NULL);
    assert(f4_shim_GetActiveWindow() == hwnd);
    assert(f4_shim_FindWindowA("Fallout4", "Fallout4") == NULL);
    assert(f4_shim_NvAPI_Initialize() == -1);

    /* Test DXGI Factory -> Adapter -> GetDesc -> Output -> GetDisplayModeList */
    void *factory = NULL, *adapter = NULL, *output = NULL;
    assert(f4_shim_CreateDXGIFactory(NULL, &factory) == 0 && factory != NULL);
    void **fvt = *(void ***)factory;
    typedef int32_t (*EnumFn)(void *, uint32_t, void **);
    assert(((EnumFn)fvt[7])(factory, 0, &adapter) == 0 && adapter != NULL);
    assert(((EnumFn)fvt[7])(factory, 1, &output) == (int32_t)0x887A0002u);

    void **avt = *(void ***)adapter;
    struct {
        uint16_t desc[128];
        uint32_t vid, did, subsys, rev;
        size_t vram, sram, shram;
        uint32_t luid_lo; int32_t luid_hi;
    } adesc;
    memset(&adesc, 0, sizeof(adesc));
    assert(((int32_t (*)(void *, void *))avt[8])(adapter, &adesc) == 0);
    assert(adesc.vid == 0x106Bu && adesc.vram >= (1ULL << 30));
    assert(((EnumFn)avt[7])(adapter, 0, &output) == 0 && output != NULL);

    void **ovt = *(void ***)output;
    uint32_t nmodes = 0;
    typedef int32_t (*ModesFn)(void *, uint32_t, uint32_t, uint32_t *, void *);
    assert(((ModesFn)ovt[8])(output, 28, 0, &nmodes, NULL) == 0 && nmodes >= 4);
    uint32_t modes_buf[16 * 7] = {0};
    assert(((ModesFn)ovt[8])(output, 28, 0, &nmodes, modes_buf) == 0 && modes_buf[0] == 1280 && modes_buf[1] == 720);

    typedef uint32_t (*RelFn)(void *);
    ((RelFn)ovt[2])(output);
    ((RelFn)avt[2])(adapter);
    ((RelFn)fvt[2])(factory);

    /* Test safe _initterm skipping uncompiled PE .text pointers while running native ARM64 ctors */
    g_initterm_ctor_ran = 0;
    void (*ctors[3])(void) = { NULL, test_initterm_native_ctor, NULL };
    f4_shim__initterm(ctors, ctors + 3);
    assert(g_initterm_ctor_ran == 1);
    printf("  PASS (User32 HWND, DXGI Apple Metal 3 Adapter/Output modes=%u, safe _initterm)\n", nmodes);
}

int main(void) {
    @autoreleasepool {
        printf("=== MacFO4 Native Apple Silicon Runtime Test Suite (v0.8.0) ===\n");
        printf("Core: %s\n", f4_rust_core_version());
        test_pe_loader_data_binding_and_eh();
        test_win32_user_dxgi_and_pe_addressing();
        test_kernel_vfs_optional_dlcs_and_f4se();
        test_havok_frame_pacer();
        test_xaudio2_com_and_mixer();
        test_bink2_and_avfoundation_video();
        test_live_metal_gpu_dxbc_pipeline();
        printf("=== ALL RUNTIME, PACER, XAUDIO2, BINK2, F4SE, OPTIONAL-DLC & METAL GPU TESTS PASSED ===\n");
    }
    return 0;
}
