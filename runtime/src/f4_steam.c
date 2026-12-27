/* Native Apple Silicon Steamworks bridge for Fallout 4 (AppID 377160 + all 6 DLCs).
 * Modeled directly after `pedroh77/MacBeth`'s `shims_steam.c`:
 * - Dynamically loads Valve's ARM64 `libsteam_api.dylib` from `Contents/Frameworks/`
 * - Implements all 10 Steamworks imports referenced by `momusdigital/f4_decomp`
 * - Bridges `ISteamApps::BIsDlcInstalled` to BOTH live Steamworks AND our Rust DLC
 *   scanner (`f4_plugins_scan_dlcs`) so Automatron, Wasteland Workshop, Far Harbor,
 *   Contraptions Workshop, Vault-Tec Workshop, Nuka-World, and High-Res work online & offline.
 */
#include "f4_runtime.h"

#include <dlfcn.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define F4_STEAM_APPID "377160"

static pthread_mutex_t g_steam_mu = PTHREAD_MUTEX_INITIALIZER;
static void *g_steam_lib = NULL;
static int g_steam_online = 0;
static int g_steam_tried = 0;

static F4DlcStatus g_scanned_dlcs[32];
static int g_scanned_dlc_count = 0;
static int g_base_only_mode = 0;
static uint32_t g_disabled_dlc_appids[16];
static int g_disabled_dlc_count = 0;
static int g_has_dlclist_filter = 0;
static char g_allowed_dlc_names[16][64];
static int g_allowed_dlc_count = 0;

/* Real Valve ARM64 libsteam_api.dylib symbols */
static bool (*p_SteamAPI_Init)(void);
static void (*p_SteamAPI_Shutdown)(void);
static void (*p_SteamAPI_RunCallbacks)(void);
static void *(*p_SteamUser_v)(void);
static void *(*p_SteamFriends_v)(void);
static void *(*p_SteamUserStats_v)(void);
static void *(*p_SteamApps_v)(void);
static void *(*p_SteamUtils_v)(void);
static bool (*p_ISteamUser_BLoggedOn)(void *);
static bool (*p_ISteamApps_BIsDlcInstalled)(void *, uint32_t);
static bool (*p_ISteamUserStats_RequestCurrentStats)(void *);
static bool (*p_ISteamUserStats_GetAchievement)(void *, const char *, bool *);
static bool (*p_ISteamUserStats_SetAchievement)(void *, const char *);
static bool (*p_ISteamUserStats_ClearAchievement)(void *, const char *);
static bool (*p_ISteamUserStats_StoreStats)(void *);
static uint32_t (*p_ISteamUtils_GetAppID)(void *);

static void *g_real_user = NULL;
static void *g_real_friends = NULL;
static void *g_real_stats = NULL;
static void *g_real_apps = NULL;
static void *g_real_utils = NULL;

static int is_flag_set(const char *name) {
    const char *v = getenv(name);
    return v && *v && strcmp(v, "0") != 0;
}

static int get_exe_dir(char *out, size_t n) {
    char raw[PATH_MAX], realp[PATH_MAX];
    uint32_t sz = sizeof(raw);
    if (_NSGetExecutablePath(raw, &sz) != 0 || !realpath(raw, realp)) return -1;
    char *slash = strrchr(realp, '/');
    if (!slash) return -1;
    *slash = '\0';
    return snprintf(out, n, "%s", realp) >= (int)n ? -1 : 0;
}

static void configure_appid_env(void) {
    if (!getenv("SteamAppId") || !*getenv("SteamAppId")) {
        setenv("SteamAppId", F4_STEAM_APPID, 0);
    }
    if (!getenv("SteamGameId") || !*getenv("SteamGameId")) {
        setenv("SteamGameId", getenv("SteamAppId"), 0);
    }
}

static int try_load_steam_dylib(void) {
    if (g_steam_tried) return g_steam_lib != NULL;
    g_steam_tried = 1;
    if (is_flag_set("MACFO4_STEAM_DISABLE")) return 0;

    const char *override = getenv("MACFO4_STEAM_API_DYLIB");
    if (override && *override) g_steam_lib = dlopen(override, RTLD_NOW | RTLD_LOCAL);
    if (!g_steam_lib) {
        char dir[PATH_MAX], cand[PATH_MAX];
        if (get_exe_dir(dir, sizeof(dir)) == 0) {
            if (snprintf(cand, sizeof(cand), "%s/../Frameworks/libsteam_api.dylib", dir) < (int)sizeof(cand)) {
                g_steam_lib = dlopen(cand, RTLD_NOW | RTLD_LOCAL);
            }
            if (!g_steam_lib && snprintf(cand, sizeof(cand), "%s/libsteam_api.dylib", dir) < (int)sizeof(cand)) {
                g_steam_lib = dlopen(cand, RTLD_NOW | RTLD_LOCAL);
            }
        }
    }
    if (!g_steam_lib) return 0;

#define LOAD_SYM(var, name) (*(void **)(&var) = dlsym(g_steam_lib, name))
    LOAD_SYM(p_SteamAPI_Init, "SteamAPI_Init");
    LOAD_SYM(p_SteamAPI_Shutdown, "SteamAPI_Shutdown");
    LOAD_SYM(p_SteamAPI_RunCallbacks, "SteamAPI_RunCallbacks");
    LOAD_SYM(p_SteamUser_v, "SteamAPI_SteamUser_v021");
    LOAD_SYM(p_SteamFriends_v, "SteamAPI_SteamFriends_v017");
    LOAD_SYM(p_SteamUserStats_v, "SteamAPI_SteamUserStats_v012");
    LOAD_SYM(p_SteamApps_v, "SteamAPI_SteamApps_v008");
    LOAD_SYM(p_SteamUtils_v, "SteamAPI_SteamUtils_v010");
    LOAD_SYM(p_ISteamUser_BLoggedOn, "SteamAPI_ISteamUser_BLoggedOn");
    LOAD_SYM(p_ISteamApps_BIsDlcInstalled, "SteamAPI_ISteamApps_BIsDlcInstalled");
    LOAD_SYM(p_ISteamUserStats_RequestCurrentStats, "SteamAPI_ISteamUserStats_RequestCurrentStats");
    LOAD_SYM(p_ISteamUserStats_GetAchievement, "SteamAPI_ISteamUserStats_GetAchievement");
    LOAD_SYM(p_ISteamUserStats_SetAchievement, "SteamAPI_ISteamUserStats_SetAchievement");
    LOAD_SYM(p_ISteamUserStats_ClearAchievement, "SteamAPI_ISteamUserStats_ClearAchievement");
    LOAD_SYM(p_ISteamUserStats_StoreStats, "SteamAPI_ISteamUserStats_StoreStats");
    LOAD_SYM(p_ISteamUtils_GetAppID, "SteamAPI_ISteamUtils_GetAppID");
#undef LOAD_SYM

    if (!p_SteamAPI_Init) {
        dlclose(g_steam_lib);
        g_steam_lib = NULL;
        return 0;
    }
    return 1;
}

static void load_user_dlc_policy(void) {
    g_base_only_mode = is_flag_set("MACFO4_BASE_ONLY") ? 1 : 0;
    g_disabled_dlc_count = 0;
    g_has_dlclist_filter = 0;
    g_allowed_dlc_count = 0;

    const F4RuntimeConfig *cfg = f4_runtime_get_config();
    if (!cfg || !cfg->user_docs[0]) return;

    char cfg_path[1280];
    snprintf(cfg_path, sizeof(cfg_path), "%s/DLCList.txt", cfg->user_docs);
    FILE *f = fopen(cfg_path, "rb");
    if (!f) return;
    g_has_dlclist_filter = 1;
    char line[128];
    while (fgets(line, sizeof(line), f) && g_allowed_dlc_count < 16) {
        size_t len = strlen(line);
        while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r' || line[len - 1] == ' ')) {
            line[--len] = '\0';
        }
        if (len > 0 && line[0] != '#') {
            snprintf(g_allowed_dlc_names[g_allowed_dlc_count++], 64, "%s", line);
        }
    }
    fclose(f);
}

void f4_steam_set_base_only(int enabled) {
    pthread_mutex_lock(&g_steam_mu);
    g_base_only_mode = enabled ? 1 : 0;
    pthread_mutex_unlock(&g_steam_mu);
}

int f4_steam_is_base_only(void) {
    return g_base_only_mode;
}

int f4_steam_init_runtime(const char *data_dir) {
    pthread_mutex_lock(&g_steam_mu);
    configure_appid_env();
    load_user_dlc_policy();
    if (data_dir && *data_dir) {
        int n = f4_plugins_scan_dlcs(data_dir, g_scanned_dlcs, 32);
        if (n > 0) g_scanned_dlc_count = n;
    }
    if (!g_steam_online && try_load_steam_dylib()) {
        if (p_SteamAPI_Init && p_SteamAPI_Init()) {
            g_steam_online = 1;
            if (p_SteamUser_v) g_real_user = p_SteamUser_v();
            if (p_SteamFriends_v) g_real_friends = p_SteamFriends_v();
            if (p_SteamUserStats_v) g_real_stats = p_SteamUserStats_v();
            if (p_SteamApps_v) g_real_apps = p_SteamApps_v();
            if (p_SteamUtils_v) g_real_utils = p_SteamUtils_v();
            if (g_real_stats && p_ISteamUserStats_RequestCurrentStats) {
                p_ISteamUserStats_RequestCurrentStats(g_real_stats);
            }
        }
    }
    int online = g_steam_online;
    pthread_mutex_unlock(&g_steam_mu);
    return online;
}

void f4_steam_shutdown_runtime(void) {
    pthread_mutex_lock(&g_steam_mu);
    if (g_steam_online && p_SteamAPI_Shutdown) p_SteamAPI_Shutdown();
    g_steam_online = 0;
    g_real_user = g_real_friends = g_real_stats = g_real_apps = g_real_utils = NULL;
    pthread_mutex_unlock(&g_steam_mu);
}

int f4_steam_is_online(void) {
    return g_steam_online;
}

static int is_dlc_allowed_by_policy(uint32_t app_id) {
    if (app_id == 377160u) return 1; /* Base game is always allowed */
    if (g_base_only_mode) return 0;
    for (int i = 0; i < g_disabled_dlc_count; ++i) {
        if (g_disabled_dlc_appids[i] == app_id) return 0;
    }
    if (!g_has_dlclist_filter) return 1;
    /* Find filename corresponding to app_id and check against user's DLCList.txt */
    const char *fname = NULL;
    switch (app_id) {
        case 435870u: fname = "DLCRobot.esm"; break;
        case 435880u: fname = "DLCworkshop01.esm"; break;
        case 435881u: fname = "DLCCoast.esm"; break;
        case 480630u: fname = "DLCworkshop02.esm"; break;
        case 480631u: fname = "DLCworkshop03.esm"; break;
        case 490650u: fname = "DLCNukaWorld.esm"; break;
        case 540810u: fname = "DLCUltraHighResolution.esm"; break;
        default: return 1;
    }
    for (int i = 0; i < g_allowed_dlc_count; ++i) {
        if (strcasecmp(g_allowed_dlc_names[i], fname) == 0) return 1;
    }
    return 0;
}

int f4_steam_is_dlc_installed(uint32_t app_id) {
    if (!is_dlc_allowed_by_policy(app_id)) return 0;
    if (g_steam_online && g_real_apps && p_ISteamApps_BIsDlcInstalled) {
        if (p_ISteamApps_BIsDlcInstalled(g_real_apps, app_id)) return 1;
    }
    for (int i = 0; i < g_scanned_dlc_count; ++i) {
        if (g_scanned_dlcs[i].steam_appid == app_id && g_scanned_dlcs[i].present) return 1;
    }
    return 0;
}

/* ---- C++ vtable proxies for Fallout 4's Steamworks interface pointers ---- */
static bool proxy_logged_on(void *self) {
    (void)self;
    return (g_steam_online && g_real_user && p_ISteamUser_BLoggedOn)
        ? p_ISteamUser_BLoggedOn(g_real_user) : false;
}
static bool proxy_is_dlc(void *self, uint32_t app_id) {
    (void)self;
    return f4_steam_is_dlc_installed(app_id) != 0;
}
static bool proxy_req_stats(void *self) {
    (void)self;
    return (g_steam_online && g_real_stats && p_ISteamUserStats_RequestCurrentStats)
        ? p_ISteamUserStats_RequestCurrentStats(g_real_stats) : true;
}
static bool proxy_get_ach(void *self, const char *name, bool *achieved) {
    (void)self;
    if (achieved) *achieved = false;
    return (g_steam_online && g_real_stats && p_ISteamUserStats_GetAchievement)
        ? p_ISteamUserStats_GetAchievement(g_real_stats, name, achieved) : true;
}
static bool proxy_set_ach(void *self, const char *name) {
    (void)self;
    return (g_steam_online && g_real_stats && p_ISteamUserStats_SetAchievement)
        ? p_ISteamUserStats_SetAchievement(g_real_stats, name) : true;
}
static bool proxy_clear_ach(void *self, const char *name) {
    (void)self;
    return (g_steam_online && g_real_stats && p_ISteamUserStats_ClearAchievement)
        ? p_ISteamUserStats_ClearAchievement(g_real_stats, name) : true;
}
static bool proxy_store_stats(void *self) {
    (void)self;
    return (g_steam_online && g_real_stats && p_ISteamUserStats_StoreStats)
        ? p_ISteamUserStats_StoreStats(g_real_stats) : true;
}
static uint32_t proxy_get_appid(void *self) {
    (void)self;
    if (g_steam_online && g_real_utils && p_ISteamUtils_GetAppID) {
        return p_ISteamUtils_GetAppID(g_real_utils);
    }
    return 377160u;
}
static void *proxy_noop(void *self) { (void)self; return NULL; }

typedef struct F4SteamProxy { void **vtbl; } F4SteamProxy;
static void *g_vt_user[24], *g_vt_friends[32], *g_vt_stats[24], *g_vt_apps[24], *g_vt_utils[24];
static F4SteamProxy g_px_user = { g_vt_user };
static F4SteamProxy g_px_friends = { g_vt_friends };
static F4SteamProxy g_px_stats = { g_vt_stats };
static F4SteamProxy g_px_apps = { g_vt_apps };
static F4SteamProxy g_px_utils = { g_vt_utils };
static int g_px_init = 0;

static void ensure_steam_proxies(void) {
    if (g_px_init) return;
    for (int i = 0; i < 24; ++i) g_vt_user[i] = g_vt_stats[i] = g_vt_apps[i] = g_vt_utils[i] = (void *)proxy_noop;
    for (int i = 0; i < 32; ++i) g_vt_friends[i] = (void *)proxy_noop;
    g_vt_user[1] = (void *)proxy_logged_on;
    g_vt_apps[7] = (void *)proxy_is_dlc;
    g_vt_stats[0] = (void *)proxy_req_stats;
    g_vt_stats[6] = (void *)proxy_get_ach;
    g_vt_stats[7] = (void *)proxy_set_ach;
    g_vt_stats[8] = (void *)proxy_clear_ach;
    g_vt_stats[10] = (void *)proxy_store_stats;
    g_vt_utils[9] = (void *)proxy_get_appid;
    g_px_init = 1;
}

/* ---- All 10 Steamworks imports required by momusdigital/f4_decomp ---- */
bool f4_shim_SteamAPI_Init(void) {
    ensure_steam_proxies();
    const F4RuntimeConfig *cfg = f4_runtime_get_config();
    char data_dir[1152] = {0};
    if (cfg && cfg->game_root[0]) snprintf(data_dir, sizeof(data_dir), "%s/Data", cfg->game_root);
    return f4_steam_init_runtime(data_dir) != 0;
}

void f4_shim_SteamAPI_Shutdown(void) { f4_steam_shutdown_runtime(); }

void f4_shim_SteamAPI_RunCallbacks(void) {
    if (g_steam_online && p_SteamAPI_RunCallbacks) p_SteamAPI_RunCallbacks();
}

void f4_shim_SteamAPI_RegisterCallback(void *cb, int32_t id) { (void)cb; (void)id; }
void f4_shim_SteamAPI_UnregisterCallback(void *cb) { (void)cb; }
void f4_shim_SteamAPI_RegisterCallResult(void *cb, uint64_t call) { (void)cb; (void)call; }
void f4_shim_SteamAPI_UnregisterCallResult(void *cb, uint64_t call) { (void)cb; (void)call; }

void *f4_shim_SteamUser(void) { ensure_steam_proxies(); return &g_px_user; }
void *f4_shim_SteamFriends(void) { ensure_steam_proxies(); return &g_px_friends; }
void *f4_shim_SteamUserStats(void) { ensure_steam_proxies(); return &g_px_stats; }
void *f4_shim_SteamApps(void) { ensure_steam_proxies(); return &g_px_apps; }
void *f4_shim_SteamUtils(void) { ensure_steam_proxies(); return &g_px_utils; }
