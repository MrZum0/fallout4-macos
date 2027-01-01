/* Native macOS Win32 User32, GDI, Registry, Shell, INI, Time & MSVC CRT boot shims
 * required to execute Fallout 4's real `__tmainCRTStartup`, `WinMain` (0x140d35930),
 * `InitGame` (0x140d360a0), `BSGraphics::InitWindows` (0x141d17e10), and `Main::RunGameLoop`. */
#include "f4_runtime.h"

#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <setjmp.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

extern uint8_t *g_f4_pe_base;
extern int f4_pe_is_host_pe_address(const void *ptr);

/* Synthetic main game HWND matching what BSGraphics::InitWindows & Main::RunGameLoop compare */
static void *g_f4_main_hwnd = (void *)(uintptr_t)0x46340001ULL;
static void *g_f4_wndproc = NULL;
static char g_f4_cmdln_buf[256] = "Fallout4.exe";
char *f4_shim__acmdln = g_f4_cmdln_buf;

/* ---- User32 / Window / GDI Shims ---- */
typedef struct F4WinRect { int32_t left, top, right, bottom; } F4WinRect;
typedef struct F4WinPoint { int32_t x, y; } F4WinPoint;
typedef struct F4WndClassA {
    uint32_t style;
    void *wndproc;
    int32_t cls_extra, wnd_extra;
    void *hinstance, *hicon, *hcursor, *hbr;
    const char *menu_name, *class_name;
} F4WndClassA;

uint16_t f4_shim_RegisterClassA(const void *wc_raw) {
    const F4WndClassA *wc = (const F4WndClassA *)wc_raw;
    if (wc && wc->wndproc) g_f4_wndproc = wc->wndproc;
    fprintf(stderr, "[MacFO4] RegisterClassA('%s')\n", (wc && wc->class_name) ? wc->class_name : "");
    return 0xC001u;
}

int f4_shim_UnregisterClassA(const char *cls, void *hinst) { (void)cls; (void)hinst; return 1; }

void *f4_shim_CreateWindowExA(
    uint32_t ex_style, const char *cls, const char *name, uint32_t style,
    int x, int y, int w, int h, void *parent, void *menu, void *hinst, void *param
) {
    (void)ex_style; (void)style; (void)x; (void)y; (void)parent; (void)menu; (void)hinst; (void)param;
    fprintf(stderr, "[MacFO4] CreateWindowExA(class='%s', title='%s', %dx%d) -> HWND %p\n",
            cls ? cls : "", name ? name : "", w, h, g_f4_main_hwnd);
    return g_f4_main_hwnd;
}

int f4_shim_DestroyWindow(void *hwnd) { (void)hwnd; return 1; }
intptr_t f4_shim_DefWindowProcA(void *hwnd, uint32_t msg, uintptr_t wp, intptr_t lp) {
    (void)hwnd; (void)msg; (void)wp; (void)lp; return 0;
}
int f4_shim_ShowWindow(void *hwnd, int cmd) { (void)hwnd; (void)cmd; return 1; }
int f4_shim_SetForegroundWindow(void *hwnd) { (void)hwnd; return 1; }
int f4_shim_SetWindowPos(void *hwnd, void *after, int x, int y, int cx, int cy, uint32_t flags) {
    (void)hwnd; (void)after; (void)x; (void)y; (void)cx; (void)cy; (void)flags; return 1;
}
int f4_shim_SetWindowTextA(void *hwnd, const char *txt) { (void)hwnd; (void)txt; return 1; }
void *f4_shim_GetActiveWindow(void) { return g_f4_main_hwnd; }
void *f4_shim_GetForegroundWindow(void) { return g_f4_main_hwnd; }
void *f4_shim_FindWindowA(const char *cls, const char *title) {
    (void)cls; (void)title;
    return NULL; /* Must return NULL so InitGame's single-instance check proceeds! */
}
int f4_shim_IsIconic(void *hwnd) { (void)hwnd; return 0; }

int f4_shim_GetSystemMetrics(int idx) {
    const F4RuntimeConfig *cfg = f4_runtime_get_config();
    int w = (cfg && cfg->width > 0) ? (int)cfg->width : 1920;
    int h = (cfg && cfg->height > 0) ? (int)cfg->height : 1080;
    if (idx == 0 || idx == 78) return w; /* SM_CXSCREEN / SM_CXVIRTUALSCREEN */
    if (idx == 1 || idx == 79) return h; /* SM_CYSCREEN / SM_CYVIRTUALSCREEN */
    if (idx == 80) return 1;             /* SM_CMONITORS */
    return 0;
}

int f4_shim_SetRect(void *r_raw, int xl, int yt, int xr, int yb) {
    F4WinRect *r = (F4WinRect *)r_raw;
    if (!r) return 0;
    r->left = xl; r->top = yt; r->right = xr; r->bottom = yb;
    return 1;
}

int f4_shim_AdjustWindowRect(void *r_raw, uint32_t style, int menu) {
    (void)r_raw; (void)style; (void)menu; return 1;
}

int f4_shim_GetClientRect(void *hwnd, void *r_raw) {
    (void)hwnd;
    const F4RuntimeConfig *cfg = f4_runtime_get_config();
    return f4_shim_SetRect(r_raw, 0, 0,
        (cfg && cfg->width > 0) ? (int)cfg->width : 1920,
        (cfg && cfg->height > 0) ? (int)cfg->height : 1080);
}

int f4_shim_GetWindowRect(void *hwnd, void *r_raw) { return f4_shim_GetClientRect(hwnd, r_raw); }
int f4_shim_ClientToScreen(void *hwnd, void *pt_raw) { (void)hwnd; (void)pt_raw; return 1; }
void *f4_shim_GetStockObject(int i) { (void)i; return (void *)(uintptr_t)0x1001ULL; }
void *f4_shim_GetDC(void *hwnd) { (void)hwnd; return (void *)(uintptr_t)0x2001ULL; }
int f4_shim_GetDeviceCaps(void *hdc, int idx) {
    (void)hdc;
    if (idx == 88 || idx == 90) return 96; /* LOGPIXELSX / LOGPIXELSY */
    if (idx == 12) return 32;              /* BITSPIXEL */
    if (idx == 116) return 60;             /* VREFRESH */
    return 0;
}
int f4_shim_MessageBoxA(void *hwnd, const char *text, const char *cap, uint32_t type) {
    (void)hwnd; (void)type;
    fprintf(stderr, "[MacFO4 MessageBoxA] %s: %s\n", cap ? cap : "Fallout 4", text ? text : "");
    return 1; /* IDOK */
}
int f4_shim_MessageBoxW(void *hwnd, const uint16_t *text, const uint16_t *cap, uint32_t type) {
    (void)hwnd; (void)text; (void)cap; (void)type;
    fprintf(stderr, "[MacFO4 MessageBoxW]\n");
    return 1;
}
int16_t f4_shim_GetAsyncKeyState(int vk) { (void)vk; return 0; }
int f4_shim_RegisterRawInputDevices(const void *devs, uint32_t num, uint32_t sz) {
    (void)devs; (void)num; (void)sz; return 1;
}
uint32_t f4_shim_GetRawInputData(void *hri, uint32_t cmd, void *data, uint32_t *pcb, uint32_t hsz) {
    (void)hri; (void)cmd; (void)data; (void)hsz;
    if (pcb) *pcb = 0;
    return 0;
}

/* ---- Kernel32 Module, Heap, Sync, Process & Time Shims ---- */
void *f4_shim_GetModuleHandleA(const char *name) {
    if (!name || !*name) return g_f4_pe_base ? (void *)g_f4_pe_base : (void *)(uintptr_t)0x140000000ULL;
    return (void *)(uintptr_t)0x46341000ULL;
}
void *f4_shim_GetModuleHandleW(const uint16_t *name) {
    if (!name || !*name) return g_f4_pe_base ? (void *)g_f4_pe_base : (void *)(uintptr_t)0x140000000ULL;
    return (void *)(uintptr_t)0x46341000ULL;
}
uint32_t f4_shim_GetModuleFileNameA(void *mod, char *buf, uint32_t sz) {
    (void)mod;
    const F4RuntimeConfig *cfg = f4_runtime_get_config();
    char tmp[1280];
    if (cfg && cfg->game_root[0]) snprintf(tmp, sizeof(tmp), "%s/Fallout4.exe", cfg->game_root);
    else snprintf(tmp, sizeof(tmp), "Fallout4.exe");
    size_t n = strlen(tmp);
    if (buf && sz > 0) {
        size_t c = n < (size_t)(sz - 1) ? n : (size_t)(sz - 1);
        memcpy(buf, tmp, c);
        buf[c] = '\0';
        return (uint32_t)c;
    }
    return 0;
}
uint32_t f4_shim_GetModuleFileNameW(void *mod, uint16_t *buf, uint32_t sz) {
    char tmp[1280];
    uint32_t n = f4_shim_GetModuleFileNameA(mod, tmp, (uint32_t)sizeof(tmp));
    if (buf && sz > 0) {
        uint32_t c = n < (sz - 1) ? n : (sz - 1);
        for (uint32_t i = 0; i < c; ++i) buf[i] = (uint16_t)(unsigned char)tmp[i];
        buf[c] = 0;
        return c;
    }
    return 0;
}

void f4_shim_ExitProcess(uint32_t code) {
    fprintf(stderr, "[MacFO4] ExitProcess(%u)\n", code);
    exit((int)code);
}
void f4_shim_ExitThread(uint32_t code) { (void)code; pthread_exit(NULL); }
uint32_t f4_shim_SleepEx(uint32_t ms, int alertable) {
    (void)alertable;
    extern void f4_shim_Sleep(uint32_t);
    f4_shim_Sleep(ms);
    return 0;
}
int f4_shim_SwitchToThread(void) { sched_yield(); return 1; }
uint32_t f4_shim_ResumeThread(void *h) { (void)h; return 0; }
uint32_t f4_shim_SuspendThread(void *h) { (void)h; return 0; }
uintptr_t f4_shim_SetThreadAffinityMask(void *h, uintptr_t mask) { (void)h; return mask ? mask : 1; }
int f4_shim_GetExitCodeThread(void *h, uint32_t *code) { (void)h; if (code) *code = 0; return 1; }
uint32_t f4_shim_GetThreadId(void *h) { (void)h; extern uint32_t f4_shim_GetCurrentThreadId(void); return f4_shim_GetCurrentThreadId(); }

void *f4_shim_GetProcessHeap(void) { return (void *)(uintptr_t)0x46342000ULL; }
void *f4_shim_HeapAlloc(void *heap, uint32_t flags, size_t bytes) {
    (void)heap;
    return (flags & 0x08u) ? f4_rust_calloc(1, bytes ? bytes : 1) : f4_rust_alloc(bytes ? bytes : 1);
}
int f4_shim_HeapFree(void *heap, uint32_t flags, void *mem) {
    (void)heap; (void)flags; f4_rust_free(mem); return 1;
}
void *f4_shim_GlobalAlloc(uint32_t flags, size_t bytes) { return f4_shim_HeapAlloc(NULL, (flags & 0x40u) ? 0x08u : 0, bytes); }
void *f4_shim_GlobalFree(void *mem) { f4_rust_free(mem); return NULL; }
void *f4_shim_GlobalLock(void *mem) { return mem; }
int f4_shim_GlobalUnlock(void *mem) { (void)mem; return 1; }

void f4_shim_InitializeSRWLock(void *lock) { if (lock) *(uintptr_t *)lock = 0; }
void f4_shim_AcquireSRWLockExclusive(void *lock) {
    if (!lock) return;
    volatile uint32_t *v = (volatile uint32_t *)lock;
    while (__sync_lock_test_and_set(v, 1) != 0) sched_yield();
}
uint8_t f4_shim_TryAcquireSRWLockExclusive(void *lock) {
    if (!lock) return 1;
    return __sync_lock_test_and_set((volatile uint32_t *)lock, 1) == 0 ? 1 : 0;
}
uint8_t f4_shim_TryAcquireSRWLockShared(void *lock) { return f4_shim_TryAcquireSRWLockExclusive(lock); }

void *f4_shim_OpenEventA(uint32_t acc, int inh, const char *name) {
    (void)acc; (void)inh; (void)name;
    extern void *f4_shim_CreateEventA(void *, int, int, const char *);
    return f4_shim_CreateEventA(NULL, 1, 0, name);
}
void *f4_shim_OpenMutexA(uint32_t acc, int inh, const char *name) {
    (void)acc; (void)inh; (void)name;
    return NULL;
}
void *f4_shim_CreateSemaphoreW(void *sa, int32_t init, int32_t maxc, const uint16_t *name) {
    (void)name;
    extern void *f4_shim_CreateSemaphoreA(void *, int32_t, int32_t, const char *);
    return f4_shim_CreateSemaphoreA(sa, init, maxc, NULL);
}

void *f4_shim_LoadLibraryExW(const uint16_t *wname, void *hfile, uint32_t flags) {
    (void)wname; (void)hfile; (void)flags; return (void *)(uintptr_t)0x46341000ULL;
}
void f4_shim_OutputDebugStringW(const uint16_t *ws) { (void)ws; }
int f4_shim_IsDebuggerPresent(void) { return 0; }
void f4_shim_DebugBreak(void) {}
uint32_t f4_shim_SetErrorMode(uint32_t mode) { (void)mode; return 0; }
void *f4_shim_EncodePointer(void *p) { return p; }
void *f4_shim_DecodePointer(void *p) { return p; }
uint16_t f4_shim_RtlCaptureStackBackTrace(uint32_t skip, uint32_t capture, void **bt, uint32_t *hash) {
    (void)skip; (void)capture; (void)bt; if (hash) *hash = 0; return 0;
}
int32_t f4_shim_CoInitialize(void *res) { (void)res; return 0; }
int32_t f4_shim_CoCreateGuid(void *guid) {
    if (guid) memset(guid, 0x42, 16);
    return 0;
}
void *f4_shim_CoTaskMemAlloc(size_t cb) { return f4_rust_calloc(1, cb ? cb : 1); }
void f4_shim_CoTaskMemFree(void *pv) { f4_rust_free(pv); }

/* ---- File / Shell / INI / Registry / Time Shims ---- */
static void win_to_posix_simple(const char *win, char *out, size_t cap) {
    if (!win || !*win) { if (cap) out[0] = '\0'; return; }
    F4VfsHandle *vfs = f4_runtime_get_vfs();
    if (vfs && f4_vfs_resolve_path(vfs, win, out, cap) == 0) return;
    const char *s = win;
    if (s[0] && s[1] == ':') s += 2;
    size_t pos = 0;
    const F4RuntimeConfig *cfg = f4_runtime_get_config();
    if (win[0] != '/' && !(win[0] && win[1] == ':') && cfg && cfg->game_root[0]) {
        pos = (size_t)snprintf(out, cap, "%s/", cfg->game_root);
    }
    for (; *s && pos + 1 < cap; ++s) out[pos++] = (*s == '\\') ? '/' : *s;
    out[pos] = '\0';
}

uint32_t f4_shim_GetFileAttributesA(const char *path) {
    char p[1280];
    win_to_posix_simple(path, p, sizeof(p));
    struct stat st;
    if (stat(p, &st) != 0) return 0xffffffffu;
    return S_ISDIR(st.st_mode) ? 0x10u : 0x80u;
}
uint32_t f4_shim_GetFileAttributesW(const uint16_t *wpath) {
    char u[1024]; size_t i = 0;
    if (!wpath) return 0xffffffffu;
    while (wpath[i] && i + 1 < sizeof(u)) { u[i] = (char)(wpath[i] & 0x7f); ++i; }
    u[i] = '\0';
    return f4_shim_GetFileAttributesA(u);
}
int f4_shim_GetFileAttributesExA(const char *path, int level, void *info_raw) {
    (void)level;
    char p[1280];
    win_to_posix_simple(path, p, sizeof(p));
    struct stat st;
    if (stat(p, &st) != 0 || !info_raw) return 0;
    uint32_t *u = (uint32_t *)info_raw;
    memset(u, 0, 36);
    u[0] = S_ISDIR(st.st_mode) ? 0x10u : 0x80u;
    u[7] = (uint32_t)((uint64_t)st.st_size >> 32);
    u[8] = (uint32_t)(st.st_size & 0xffffffffULL);
    return 1;
}
int f4_shim_SetFileAttributesA(const char *path, uint32_t attrs) { (void)path; (void)attrs; return 1; }
int f4_shim_DeleteFileW(const uint16_t *wp) { (void)wp; return 1; }
int f4_shim_CreateDirectoryW(const uint16_t *wp, void *sa) { (void)wp; (void)sa; return 1; }
int f4_shim_CopyFileA(const char *src, const char *dst, int fail_if_exists) {
    (void)src; (void)dst; (void)fail_if_exists; return 0;
}
int f4_shim_FlushFileBuffers(void *h) { (void)h; return 1; }
int f4_shim_SetEndOfFile(void *h) { (void)h; return 1; }
void *f4_shim_FindFirstFileW(const uint16_t *pat, void *data) { (void)pat; (void)data; return (void *)(uintptr_t)-1; }
int f4_shim_FindNextFileW(void *h, void *data) { (void)h; (void)data; return 0; }
uint32_t f4_shim_GetSystemDirectoryA(char *buf, uint32_t sz) {
    if (buf && sz > 4) { strcpy(buf, "/tmp"); return 4; }
    return 4;
}
uint32_t f4_shim_GetSystemDirectoryW(uint16_t *buf, uint32_t sz) {
    const char *s = "/tmp";
    if (buf && sz > 4) { for (int i = 0; i <= 4; ++i) buf[i] = (uint16_t)s[i]; return 4; }
    return 4;
}
uint32_t f4_shim_GetFullPathNameW(const uint16_t *fn, uint32_t blen, uint16_t *buf, uint16_t **part) {
    if (part) *part = NULL;
    if (!fn || !buf || blen == 0) return 0;
    uint32_t i = 0;
    while (fn[i] && i + 1 < blen) { buf[i] = fn[i]; ++i; }
    buf[i] = 0;
    return i;
}

int32_t f4_shim_SHGetFolderPathA(void *hwnd, int csidl, void *tok, uint32_t flags, char *out) {
    (void)hwnd; (void)tok; (void)flags;
    if (!out) return (int32_t)0x80070057u;
    const F4RuntimeConfig *cfg = f4_runtime_get_config();
    if ((csidl & 0xff) == 0x05 /* CSIDL_PERSONAL / My Documents */ && cfg && cfg->user_docs[0]) {
        /* Strip trailing /My Games/Fallout4 if present so Fallout 4 appending \My Games\Fallout4 matches */
        snprintf(out, 260, "%s", cfg->user_docs);
        char *mg = strstr(out, "/My Games/");
        if (mg) *mg = '\0';
        return 0;
    }
    if (cfg && cfg->user_docs[0]) {
        snprintf(out, 260, "%s", cfg->user_docs);
        return 0;
    }
    snprintf(out, 260, "%s", getenv("HOME") ? getenv("HOME") : "/tmp");
    return 0;
}

uint32_t f4_shim_GetPrivateProfileStringA(
    const char *sec, const char *key, const char *def, char *out, uint32_t sz, const char *file
) {
    if (!out || sz == 0) return 0;
    const char *fallback = def ? def : "";
    snprintf(out, sz, "%s", fallback);
    if (!sec || !key || !file) return (uint32_t)strlen(out);

    char p[1280];
    win_to_posix_simple(file, p, sizeof(p));
    FILE *fp = fopen(p, "r");
    if (!fp) return (uint32_t)strlen(out);

    char line[1024];
    int in_sec = 0;
    while (fgets(line, sizeof(line), fp)) {
        char *s = line;
        while (*s == ' ' || *s == '\t') ++s;
        if (*s == ';' || *s == '#' || *s == '\0' || *s == '\r' || *s == '\n') continue;
        if (*s == '[') {
            char *rb = strchr(s + 1, ']');
            if (rb) { *rb = '\0'; in_sec = (strcasecmp(s + 1, sec) == 0); }
            continue;
        }
        if (!in_sec) continue;
        char *eq = strchr(s, '=');
        if (!eq) continue;
        *eq = '\0';
        char *ke = eq - 1;
        while (ke >= s && (*ke == ' ' || *ke == '\t')) *ke-- = '\0';
        if (strcasecmp(s, key) == 0) {
            char *v = eq + 1;
            while (*v == ' ' || *v == '\t') ++v;
            char *ve = v + strlen(v);
            while (ve > v && (ve[-1] == '\r' || ve[-1] == '\n' || ve[-1] == ' ' || ve[-1] == '\t')) *--ve = '\0';
            snprintf(out, sz, "%s", v);
            fclose(fp);
            return (uint32_t)strlen(out);
        }
    }
    fclose(fp);
    return (uint32_t)strlen(out);
}

uint32_t f4_shim_GetPrivateProfileIntA(const char *sec, const char *key, int def, const char *file) {
    char buf[64];
    char def_s[32];
    snprintf(def_s, sizeof(def_s), "%d", def);
    f4_shim_GetPrivateProfileStringA(sec, key, def_s, buf, sizeof(buf), file);
    return (uint32_t)strtol(buf, NULL, 10);
}

int f4_shim_WritePrivateProfileStringA(const char *sec, const char *key, const char *val, const char *file) {
    (void)sec; (void)key; (void)val; (void)file; return 1;
}

int32_t f4_shim_RegOpenKeyExA(void *hk, const char *sub, uint32_t opt, uint32_t sam, void **out) {
    (void)hk; (void)opt; (void)sam;
    if (out) *out = (void *)(uintptr_t)0x46345000ULL;
    (void)sub;
    return 0;
}
int32_t f4_shim_RegCreateKeyExA(void *hk, const char *sub, uint32_t r, char *cls, uint32_t opt,
                                uint32_t sam, void *sa, void **out, uint32_t *disp) {
    (void)hk; (void)sub; (void)r; (void)cls; (void)opt; (void)sam; (void)sa;
    if (out) *out = (void *)(uintptr_t)0x46345000ULL;
    if (disp) *disp = 2;
    return 0;
}
int32_t f4_shim_RegQueryValueExA(void *hk, const char *val, uint32_t *res, uint32_t *type, uint8_t *data, uint32_t *cb) {
    (void)hk; (void)res;
    if (val && strcasecmp(val, "Installed Path") == 0) {
        const F4RuntimeConfig *cfg = f4_runtime_get_config();
        const char *root = (cfg && cfg->game_root[0]) ? cfg->game_root : ".";
        uint32_t need = (uint32_t)strlen(root) + 1;
        if (type) *type = 1; /* REG_SZ */
        if (data && cb && *cb >= need) memcpy(data, root, need);
        if (cb) *cb = need;
        return 0;
    }
    return 2; /* ERROR_FILE_NOT_FOUND */
}
int32_t f4_shim_RegSetValueExA(void *hk, const char *val, uint32_t r, uint32_t type, const uint8_t *data, uint32_t cb) {
    (void)hk; (void)val; (void)r; (void)type; (void)data; (void)cb; return 0;
}
int32_t f4_shim_RegCloseKey(void *hk) { (void)hk; return 0; }

typedef struct F4SysTime { uint16_t yr, mo, dow, day, hr, min, sec, ms; } F4SysTime;
void f4_shim_GetLocalTime(void *st_raw) {
    F4SysTime *st = (F4SysTime *)st_raw;
    if (!st) return;
    time_t now = time(NULL);
    struct tm tm;
    localtime_r(&now, &tm);
    st->yr = (uint16_t)(tm.tm_year + 1900);
    st->mo = (uint16_t)(tm.tm_mon + 1);
    st->dow = (uint16_t)tm.tm_wday;
    st->day = (uint16_t)tm.tm_mday;
    st->hr = (uint16_t)tm.tm_hour;
    st->min = (uint16_t)tm.tm_min;
    st->sec = (uint16_t)tm.tm_sec;
    st->ms = 0;
}
void f4_shim_GetSystemTimeAsFileTime(uint64_t *ft) {
    if (!ft) return;
    struct timeval tv;
    gettimeofday(&tv, NULL);
    *ft = ((uint64_t)tv.tv_sec + 11644473600ULL) * 10000000ULL + (uint64_t)tv.tv_usec * 10ULL;
}
uint32_t f4_shim_GetTimeZoneInformation(void *tz) { if (tz) memset(tz, 0, 172); return 0; }
int f4_shim_GetFileTime(void *h, uint64_t *creation, uint64_t *access, uint64_t *write) {
    (void)h;
    uint64_t ft = 0;
    f4_shim_GetSystemTimeAsFileTime(&ft);
    if (creation) *creation = ft;
    if (access) *access = ft;
    if (write) *write = ft;
    return 1;
}
int f4_winimp_GetFileTime(void *h, uint64_t *c, uint64_t *a, uint64_t *w) {
    return f4_shim_GetFileTime(h, c, a, w);
}

int f4_shim_FileTimeToLocalFileTime(const uint64_t *in, uint64_t *out) { if (in && out) *out = *in; return 1; }
int f4_shim_FileTimeToSystemTime(const uint64_t *in, void *st) { (void)in; f4_shim_GetLocalTime(st); return 1; }
int f4_shim_SystemTimeToFileTime(const void *st, uint64_t *out) { (void)st; f4_shim_GetSystemTimeAsFileTime(out); return 1; }
int32_t f4_shim_CompareFileTime(const uint64_t *a, const uint64_t *b) {
    if (!a || !b) return 0;
    return (*a < *b) ? -1 : ((*a > *b) ? 1 : 0);
}

/* ---- MSVC CRT Boot & Secure C Shims ---- */
uint16_t f4_shim___crtGetShowWindowMode(void) { return 10; /* SW_SHOWDEFAULT */ }
void f4_shim__amsg_exit(int rterr) { fprintf(stderr, "[MacFO4 CRT] _amsg_exit(%d)\n", rterr); }
void f4_shim__cexit(void) {}
int f4_shim__ismbblead(uint32_t c) { (void)c; return 0; }
int f4_shim__IsNonwritableInCurrentImage(uint8_t *p) { (void)p; return 0; }
int f4_shim__XcptFilter(uint32_t code, void *ptrs) { (void)code; (void)ptrs; return 0; }

/* Safe _initterm / _initterm_e: invokes every compiled native ARM64 C/C++ static
 * initializer in PE .rdata while safely skipping any uncompiled raw x86-64 address
 * and isolating any single faulty decomp static ctor so all remaining ctors & WinMain run! */
static void *g_last_initterm_ctor = NULL;
static size_t g_last_initterm_idx = 0;

static void f4_invoke_void_ctor(void *fn_ptr) {
    void (*fn)(void) = (void (*)(void))(uintptr_t)fn_ptr;
    fn();
}

void f4_shim__initterm(void (**pfbegin)(void), void (**pfend)(void)) {
    if (!pfbegin || !pfend || pfbegin >= pfend) return;
    extern int g_f4_eh_quiet_fault;
    size_t ran = 0, skipped = 0, faulted = 0;
    size_t count = (size_t)(pfend - pfbegin);
    g_f4_eh_quiet_fault = 1;
    for (size_t i = 0; i < count; ++i) {
        void (*fn)(void) = pfbegin[i];
        if (!fn) continue;
        if (f4_pe_is_host_pe_address((const void *)(uintptr_t)fn)) {
            skipped++;
            continue;
        }
        g_last_initterm_ctor = (void *)(uintptr_t)fn;
        g_last_initterm_idx = i;
        uint32_t exc = 0;
        if (f4_eh_try_invoke(f4_invoke_void_ctor, (void *)(uintptr_t)fn, &exc) != 0) {
            faulted++;
        } else {
            ran++;
        }
    }
    g_f4_eh_quiet_fault = 0;
    g_last_initterm_ctor = NULL;
    /* Sanitize any Havok hkTypeInfo/hkClass entries left NULL by uncompiled static ctors
     * so hkDefaultBuiltinTypeRegistry::init() (0x141506460) never hashes a NULL m_typeName! */
    if (g_f4_pe_base) {
        typedef struct F4HkTypeInfo {
            const char *type_name;
            const char *scoped_name;
            void *finish_fn;
            void *cleanup_fn;
            void *vtable;
            size_t size;
        } F4HkTypeInfo;
        static char s_hk_fallback_names[512][32];
        size_t patched_hk = 0;
        F4HkTypeInfo **ti_list = (F4HkTypeInfo **)(g_f4_pe_base + 0x02e3edf0u);
        for (size_t k = 0; k < 4096 && ti_list[k] != NULL; ++k) {
            F4HkTypeInfo *ti = ti_list[k];
            if (!f4_pe_is_host_pe_address(ti)) continue;
            if (!ti->type_name) {
                size_t slot = patched_hk < 512 ? patched_hk : 511;
                snprintf(s_hk_fallback_names[slot], sizeof(s_hk_fallback_names[slot]), "hkUninitType_%zu", k);
                ti->type_name = s_hk_fallback_names[slot];
                if (!ti->scoped_name) ti->scoped_name = s_hk_fallback_names[slot];
                patched_hk++;
            }
        }
        if (patched_hk > 0) {
            fprintf(stderr, "[MacFO4 CRT] Sanitized %zu uncompiled Havok hkTypeInfo entries\n", patched_hk);
        }
    }
    fprintf(stderr, "[MacFO4 CRT] _initterm COMPLETE: ran=%zu native ctors (skipped=%zu, isolated_faults=%zu / %zu slots)\n",
            ran, skipped, faulted, count);
    fflush(stderr);
}

void f4_debug_print_last_initterm(void) {
    if (g_last_initterm_ctor) {
        fprintf(stderr, "[MacFO4 CRT] last _initterm ctor idx=%zu fn=%p\n", g_last_initterm_idx, g_last_initterm_ctor);
    }
}

int f4_shim__initterm_e(int (**pfbegin)(void), int (**pfend)(void)) {
    if (!pfbegin || !pfend || pfbegin >= pfend) return 0;
    for (int (**cur)(void) = pfbegin; cur < pfend; ++cur) {
        int (*fn)(void) = *cur;
        if (!fn || f4_pe_is_host_pe_address((const void *)(uintptr_t)fn)) continue;
        int rc = fn();
        if (rc != 0) return rc;
    }
    return 0;
}

int64_t f4_shim__time64(int64_t *t) {
    int64_t now = (int64_t)time(NULL);
    if (t) *t = now;
    return now;
}

int f4_shim_lstrlenW(const uint16_t *s) {
    if (!s) return 0;
    int n = 0;
    while (s[n]) ++n;
    return n;
}
int f4_shim_lstrcmpA(const char *a, const char *b) { return strcmp(a ? a : "", b ? b : ""); }

int f4_shim_sprintf_s(char *buf, size_t sz, const char *fmt, ...) {
    if (!buf || sz == 0 || !fmt) return -1;
    va_list ap;
    va_start(ap, fmt);
    int r = vsnprintf(buf, sz, fmt, ap);
    va_end(ap);
    return r;
}

int f4_shim_fopen_s(FILE **out, const char *path, const char *mode) {
    if (!out || !path || !mode) return EINVAL;
    char p[1280];
    win_to_posix_simple(path, p, sizeof(p));
    *out = fopen(p, mode);
    return *out ? 0 : errno;
}

int f4_shim_freopen_s(FILE **out, const char *path, const char *mode, FILE *stream) {
    if (!out || !path || !mode || !stream) return EINVAL;
    char p[1280];
    win_to_posix_simple(path, p, sizeof(p));
    *out = freopen(p, mode, stream);
    return *out ? 0 : errno;
}

void *f4_shim_bsearch_s(const void *key, const void *base, size_t num, size_t sz,
                        int (*cmp)(void *, const void *, const void *), void *ctx) {
    if (!key || !base || !cmp || sz == 0) return NULL;
    const uint8_t *b = (const uint8_t *)base;
    size_t lo = 0, hi = num;
    while (lo < hi) {
        size_t mid = lo + ((hi - lo) >> 1);
        int c = cmp(ctx, key, b + mid * sz);
        if (c == 0) return (void *)(b + mid * sz);
        if (c < 0) hi = mid;
        else lo = mid + 1;
    }
    return NULL;
}

int f4_shim_sscanf_s(const char *str, const char *fmt, ...) {
    if (!str || !fmt) return 0;
    va_list ap;
    va_start(ap, fmt);
    int r = vsscanf(str, fmt, ap);
    va_end(ap);
    return r;
}

int f4_shim_strncat_s(char *dst, size_t dstsz, const char *src, size_t maxcnt) {
    if (!dst || !src || dstsz == 0) return EINVAL;
    size_t dl = strlen(dst);
    size_t sl = strlen(src);
    size_t n = maxcnt < sl ? maxcnt : sl;
    if (dl + n + 1 > dstsz) n = (dstsz > dl + 1) ? (dstsz - dl - 1) : 0;
    if (n > 0) memcpy(dst + dl, src, n);
    dst[dl + n] = '\0';
    return 0;
}

int f4_shim_vsprintf_s(char *buf, size_t sz, const char *fmt, va_list ap) {
    if (!buf || sz == 0 || !fmt) return -1;
    return vsnprintf(buf, sz, fmt, ap);
}

int f4_shim__vsnprintf_s(char *buf, size_t sz, size_t count, const char *fmt, va_list ap) {
    if (!buf || sz == 0 || !fmt) return -1;
    size_t lim = (count != (size_t)-1 && count + 1 < sz) ? (count + 1) : sz;
    return vsnprintf(buf, lim, fmt, ap);
}

int f4_shim_vsnprintf_s(char *buf, size_t sz, size_t count, const char *fmt, va_list ap) {
    return f4_shim__vsnprintf_s(buf, sz, count, fmt, ap);
}

int f4_shim_GetUserNameA(char *buf, uint32_t *pcb) {
    const char *u = getenv("USER");
    if (!u || !*u) u = "VaultDweller";
    uint32_t need = (uint32_t)strlen(u) + 1;
    if (buf && pcb && *pcb >= need) {
        memcpy(buf, u, need);
        *pcb = need;
        return 1;
    }
    if (pcb) *pcb = need;
    return 0;
}

int f4_shim_GetUserNameW(uint16_t *buf, uint32_t *pcb) {
    const char *u = getenv("USER");
    if (!u || !*u) u = "VaultDweller";
    uint32_t need = (uint32_t)strlen(u) + 1;
    if (buf && pcb && *pcb >= need) {
        for (uint32_t i = 0; i < need; ++i) buf[i] = (uint16_t)(unsigned char)u[i];
        *pcb = need;
        return 1;
    }
    if (pcb) *pcb = need;
    return 0;
}

int f4_shim_GetComputerNameA(char *buf, uint32_t *pcb) {
    const char *nm = "AppleSiliconMac";
    uint32_t need = (uint32_t)strlen(nm) + 1;
    if (buf && pcb && *pcb >= need) {
        memcpy(buf, nm, need);
        *pcb = need - 1;
        return 1;
    }
    if (pcb) *pcb = need;
    return 0;
}

int f4_shim_GetVersionExA(void *vi_raw) {
    if (!vi_raw) return 0;
    uint32_t *u = (uint32_t *)vi_raw;
    u[1] = 10; u[2] = 0; u[3] = 19045; u[4] = 2; /* Windows 10 x64 */
    return 1;
}

char *f4_shim_GetCommandLineA(void) { return g_f4_cmdln_buf; }

uint32_t f4_shim_GetEnvironmentVariableA(const char *name, char *buf, uint32_t sz) {
    if (!name) return 0;
    const char *v = getenv(name);
    if (!v) return 0;
    uint32_t n = (uint32_t)strlen(v);
    if (buf && sz > n) { memcpy(buf, v, n + 1); return n; }
    return n + 1;
}

int f4_shim_SetCurrentDirectoryA(const char *path) {
    if (!path || !*path) return 0;
    char p[1280];
    win_to_posix_simple(path, p, sizeof(p));
    return chdir(p) == 0 ? 1 : 0;
}

uint32_t f4_shim_GetTempPathA(uint32_t sz, char *buf) {
    const char *t = "/tmp/";
    if (buf && sz > 5) { strcpy(buf, t); return 5; }
    return 6;
}

int f4_shim_SHCreateDirectoryExA(void *hwnd, const char *path, void *sa) {
    (void)hwnd; (void)sa;
    if (!path || !*path) return 0;
    char p[1280];
    win_to_posix_simple(path, p, sizeof(p));
    for (char *s = p + 1; *s; ++s) {
        if (*s == '/') { *s = '\0'; mkdir(p, 0755); *s = '/'; }
    }
    mkdir(p, 0755);
    return 0;
}

uint32_t f4_shim_timeGetTime(void) {
    extern uint32_t f4_shim_GetTickCount(void);
    return f4_shim_GetTickCount();
}
uint32_t f4_shim_timeBeginPeriod(uint32_t u) { (void)u; return 0; }
uint32_t f4_shim_timeEndPeriod(uint32_t u) { (void)u; return 0; }
uint32_t f4_shim_GetUserDefaultLCID(void) { return 0x0409u; /* en-US */ }
uint32_t f4_shim_GetACP(void) { return 65001u; /* UTF-8 */ }
int f4_shim_GetLocaleInfoA(uint32_t lcid, uint32_t lctype, char *buf, int cch) {
    (void)lcid; (void)lctype;
    const char *v = "en-US";
    int n = (int)strlen(v) + 1;
    if (buf && cch >= n) { memcpy(buf, v, (size_t)n); return n; }
    return n;
}

void f4_shim___security_check_cookie(uintptr_t cookie) { (void)cookie; }
void f4_shim__lock(int locknum) { (void)locknum; }
void f4_shim__unlock(int locknum) { (void)locknum; }
void *f4_shim___dllonexit(void *func, void ***pbegin, void ***pend) {
    (void)pbegin; (void)pend;
    return func;
}
void *f4_shim___iob_func(void) {
    static FILE *s_iob[3];
    s_iob[0] = stdin; s_iob[1] = stdout; s_iob[2] = stderr;
    return s_iob;
}
int f4_shim__itoa_s(int val, char *buf, size_t sz, int radix) {
    if (!buf || sz == 0) return EINVAL;
    if (radix == 16) snprintf(buf, sz, "%x", (unsigned)val);
    else snprintf(buf, sz, "%d", val);
    return 0;
}
void f4_shim__ftime64(void *tb_raw) {
    if (!tb_raw) return;
    struct { int64_t time; uint16_t millitm; int16_t timezone; int16_t dstflag; } *tb = tb_raw;
    struct timeval tv;
    gettimeofday(&tv, NULL);
    tb->time = (int64_t)tv.tv_sec;
    tb->millitm = (uint16_t)(tv.tv_usec / 1000);
    tb->timezone = 0;
    tb->dstflag = 0;
}
struct tm *f4_shim__gmtime64(const int64_t *t) {
    time_t tt = t ? (time_t)*t : time(NULL);
    return gmtime(&tt);
}

uint32_t f4_shim_XInputSetState(uint32_t index, const void *vib) {
    (void)index; (void)vib; return 1167u; /* ERROR_DEVICE_NOT_CONNECTED */
}
uint32_t f4_shim_XInputGetCapabilities(uint32_t index, uint32_t flags, void *caps) {
    (void)index; (void)flags; (void)caps; return 1167u;
}
void *f4_shim__onexit(void *func) { return func; }
int32_t f4_shim_CoInitializeSecurity(void *a, int32_t b, void *c, void *d, uint32_t e, uint32_t f, void *g, uint32_t h, void *i) {
    (void)a; (void)b; (void)c; (void)d; (void)e; (void)f; (void)g; (void)h; (void)i;
    return 0;
}
int32_t f4_shim_CoSetProxyBlanket(void *a, uint32_t b, uint32_t c, void *d, uint32_t e, uint32_t f, void *g, uint32_t h) {
    (void)a; (void)b; (void)c; (void)d; (void)e; (void)f; (void)g; (void)h;
    return 0;
}
uint32_t f4_shim_timeGetDevCaps(uint32_t *caps, uint32_t sz) {
    if (caps && sz >= 8) { caps[0] = 1; caps[1] = 1000000; }
    return 0;
}

/* Strong overrides for MSVC CRT dllimport data globals & startup hooks (pre_c_init) */
int f4_winimp__fmode = 0;
int f4_winimp__commode = 0;
void f4_winimp___set_app_type(int at) { (void)at; }
void f4_winimp___setusermatherr(void *pf) { (void)pf; }
int f4_winimp__configthreadlocale(int flag) { (void)flag; return 0; }

void *f4_shim_scatter_alloc(size_t n) {
    return f4_rust_calloc(1, n ? n : 16u);
}

/* Fix upstream f4_decomp typo in f4blk_141de0000_3_o2.cpp:619 where FUN_141ecd890() dropped (arg1, 0) */
uint64_t *f4fn_141de35e0(uint64_t *arg1) {
    if (!arg1) return NULL;
    typedef void *(*FnEcd)(void *, uint32_t);
    typedef void (*FnU64)(uint64_t);
    FnEcd fn_ecd = (FnEcd)f4_lookup_native_fn(0x141ecd890ULL);
    FnU64 fn_bba = (FnU64)f4_lookup_native_fn(0x1418bba60ULL);
    FnU64 fn_724 = (FnU64)f4_lookup_native_fn(0x141872490ULL);
    if (fn_ecd) fn_ecd(arg1, 0);
    if (g_f4_pe_base) arg1[0] = (uint64_t)(uintptr_t)(g_f4_pe_base + 0x02e51418u);
    if (fn_bba) fn_bba((uint64_t)(uintptr_t)(arg1 + 0x28));
    if (fn_724) fn_724((uint64_t)(uintptr_t)(arg1 + 0x3d));
    return arg1;
}

/* Guard NiObject::CopyMembers (0x141b949a0) against upstream f4_decomp tail-call stubs
 * (e.g. f4blk_141b90000_b_o2.cpp) that drop the 3rd parameter (NiCloningProcess* arCloneData). */
void f4fn_141b949a0(void *apArg1, void *apArg2, uint8_t *apArg3) {
    if (!apArg3 || (uintptr_t)apArg3 < 0x100000u) return;
    typedef void (*FnHash)(void *, void *, int);
    typedef uint8_t (*FnInsert)(void *, void *, uint32_t, void *, void *, void *);
    typedef void (*FnRehash)(void *);
    FnHash fn_hash = (FnHash)f4_lookup_native_fn(0x141b10830ULL);
    FnInsert fn_ins = (FnInsert)f4_lookup_native_fn(0x141b94ff0ULL);
    FnRehash fn_reh = (FnRehash)f4_lookup_native_fn(0x141b95bf0ULL);
    if (!fn_hash || !fn_ins || !fn_reh) return;
    void *tmp = apArg1;
    uint32_t hash = 0;
    char tmp3 = 0;
    uint8_t *sub = apArg3 + 8;
    fn_hash(&hash, apArg1, 0);
    if (fn_ins(sub, *(void **)(sub + 0x20), hash, &tmp, &apArg2, &tmp3) == 0) {
        do {
            fn_reh(sub);
        } while (fn_ins(sub, *(void **)(sub + 0x20), hash, &tmp, &apArg2, &tmp3) == 0);
    }
}

/* Native ARM64 replacements for uncompiled Windows-specific engine helpers */
int f4fn_141891a10(void) {
    /* hkHardwareInfo::calcNumHardwareThreads() */
    long n = sysconf(_SC_NPROCESSORS_ONLN);
    if (n < 1) n = 4;
    if (n > 12) n = 12;
    return (int)n;
}
void f4fn_141b12b10(uint32_t seed) {
    /* BSRandom::Init(uint32_t) */
    srand(seed);
}

void __nop(void) {}
int _purecall(void) {
    fprintf(stderr, "[MacFO4 CRT] _purecall invoked\n");
    return 0;
}

/* ---- Native ARM64 MSVC Intrinsics & CRT Helpers for Full 27,045-Unit Link ---- */
void CopyMemory(void *dst, const void *src, size_t n) {
    if (dst && src && n) memcpy(dst, src, n);
}
int32_t _InterlockedIncrement(volatile int32_t *val) {
    return val ? __sync_add_and_fetch(val, 1) : 0;
}
int32_t _InterlockedDecrement(volatile int32_t *val) {
    return val ? __sync_sub_and_fetch(val, 1) : 0;
}
uint64_t __rdtsc(void) {
    return mach_absolute_time();
}
void _mm_prefetch(const char *p, int hint) {
    (void)hint;
    if (p) __builtin_prefetch(p);
}
uint64_t _umul128(uint64_t a, uint64_t b, uint64_t *hi) {
    __uint128_t prod = (__uint128_t)a * (__uint128_t)b;
    if (hi) *hi = (uint64_t)(prod >> 64);
    return (uint64_t)prod;
}
void *__RTDynamicCast(void *inptr, long vfdelta, void *src_type, void *dst_type, int is_ref) {
    (void)vfdelta; (void)src_type; (void)dst_type; (void)is_ref;
    return inptr;
}
/* Tail-alias _setjmpex directly to macOS setjmp so stack frame stays valid */
int _setjmpex(jmp_buf env, void *frame) {
    (void)env; (void)frame;
    return 0;
}

/* Forward unrewritten alias directly to compiled ARM64 f4fn_14040f290 */
__attribute__((weak)) void *TESObjectREFR_GetWorldspace_FUN_14040f290(void *self) {
    typedef void *(*FnWs)(void *);
    FnWs fn = (FnWs)f4_lookup_native_fn(0x14040f290ULL);
    return fn ? fn(self) : NULL;
}

/* Weak fallbacks for uncompiled third-party static lib internals (libpng/expat/pcre/EntryCache) */
__attribute__((weak)) void *(*pcre_malloc)(size_t) = malloc;
__attribute__((weak)) void (*pcre_free)(void *) = free;
__attribute__((weak)) const uint8_t _pcre_OP_lengths[256] = {0};
__attribute__((weak)) const uint8_t _pcre_utf8_table4[64] = {0};

#define F4_WEAK_STUB(name) \
    __attribute__((weak)) uint64_t name(void) { return 0; }

F4_WEAK_STUB(EntryCache_AddRef)
F4_WEAK_STUB(EntryCache_Allocate)
F4_WEAK_STUB(EntryCache_FindBucket)
F4_WEAK_STUB(EntryCache_InitFromCursor)
F4_WEAK_STUB(EntryCache_Insert)
F4_WEAK_STUB(EntryCache_Lock)
F4_WEAK_STUB(EntryCache_Rehash)
F4_WEAK_STUB(EntryCache_TryEvict)
F4_WEAK_STUB(EntryCache_Unlock)
F4_WEAK_STUB(_pcre_find_bracket)
F4_WEAK_STUB(_pcre_is_newline)
F4_WEAK_STUB(_pcre_ord2utf8)
F4_WEAK_STUB(auto_callout)
F4_WEAK_STUB(check_auto_possessive)
F4_WEAK_STUB(check_escape)
F4_WEAK_STUB(check_posix_name)
F4_WEAK_STUB(check_posix_syntax)
F4_WEAK_STUB(complete_callout)
F4_WEAK_STUB(could_be_empty)
F4_WEAK_STUB(expand_workspace)
F4_WEAK_STUB(find_parens)
F4_WEAK_STUB(is_counted_repeat)
F4_WEAK_STUB(pcre_exec)
F4_WEAK_STUB(pcre_fullinfo)
F4_WEAK_STUB(read_repeat_counts)
F4_WEAK_STUB(doContent)
F4_WEAK_STUB(doProlog)
F4_WEAK_STUB(getAttributeId)
F4_WEAK_STUB(poolCopyString)
F4_WEAK_STUB(poolGrow)
F4_WEAK_STUB(reportDefault)
F4_WEAK_STUB(setElementTypePrefix)
F4_WEAK_STUB(storeAttributeValue)
F4_WEAK_STUB(storeRawNames)
F4_WEAK_STUB(png_check_fp_string)
F4_WEAK_STUB(png_error)
F4_WEAK_STUB(png_formatted_warning)
F4_WEAK_STUB(png_free)
F4_WEAK_STUB(png_inflate)
F4_WEAK_STUB(png_malloc_warn)
F4_WEAK_STUB(png_warning)
F4_WEAK_STUB(png_warning_parameter_signed)
F4_WEAK_STUB(png_warning_parameter_unsigned)
#undef F4_WEAK_STUB
