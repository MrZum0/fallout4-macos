#include "f4_runtime.h"

#include <arpa/inet.h>
#include <ctype.h>
#include <errno.h>
#include <math.h>
#include <netinet/in.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

/* ---- MSVC Secure CRT & Rust-backed Aligned Allocators ---- */
int f4_shim_memcpy_s(void *dst, size_t dstsz, const void *src, size_t n) {
    if (!dst || !src || n > dstsz) return EINVAL;
    if (n > 0) memcpy(dst, src, n);
    return 0;
}

int f4_shim_memmove_s(void *dst, size_t dstsz, const void *src, size_t n) {
    if (!dst || !src || n > dstsz) return EINVAL;
    if (n > 0) memmove(dst, src, n);
    return 0;
}

int f4_shim_strcpy_s(char *dst, size_t dstsz, const char *src) {
    if (!dst || !src || dstsz == 0) return EINVAL;
    size_t n = strlen(src);
    if (n + 1 > dstsz) { dst[0] = '\0'; return ERANGE; }
    memcpy(dst, src, n + 1);
    return 0;
}

int f4_shim_strncpy_s(char *dst, size_t dstsz, const char *src, size_t n) {
    if (!dst || !src || dstsz == 0) return EINVAL;
    size_t slen = strlen(src);
    size_t copy = n < slen ? n : slen;
    if (copy >= dstsz) copy = dstsz - 1;
    memcpy(dst, src, copy);
    dst[copy] = '\0';
    return 0;
}

int f4_shim_strcat_s(char *dst, size_t dstsz, const char *src) {
    if (!dst || !src || dstsz == 0) return EINVAL;
    size_t dl = strlen(dst), sl = strlen(src);
    if (dl + sl + 1 > dstsz) return ERANGE;
    memcpy(dst + dl, src, sl + 1);
    return 0;
}

char *f4_shim_strtok_s(char *s, const char *delim, char **ctx) {
    return strtok_r(s, delim, ctx);
}

int f4_shim__stricmp(const char *a, const char *b) { return strcasecmp(a ? a : "", b ? b : ""); }
int f4_shim__strnicmp(const char *a, const char *b, size_t n) { return strncasecmp(a ? a : "", b ? b : "", n); }

int f4_shim__strlwr_s(char *s, size_t sz) {
    if (!s) return EINVAL;
    for (size_t i = 0; i < sz && s[i]; ++i) s[i] = (char)tolower((unsigned char)s[i]);
    return 0;
}

int f4_shim__strupr_s(char *s, size_t sz) {
    if (!s) return EINVAL;
    for (size_t i = 0; i < sz && s[i]; ++i) s[i] = (char)toupper((unsigned char)s[i]);
    return 0;
}

int f4_shim_lstrlenA(const char *s) { return s ? (int)strlen(s) : 0; }
int f4_shim__finite(double x) { return isfinite(x) ? 1 : 0; }
int f4_shim__isnan(double x) { return isnan(x) ? 1 : 0; }
int *f4_shim__errno(void) { return &errno; }
int f4_shim__access(const char *path, int mode) { return access(path ? path : "", mode); }

void *f4_shim__aligned_malloc(size_t sz, size_t align) { return f4_rust_aligned_alloc(sz, align); }
void f4_shim__aligned_free(void *p) { f4_rust_free(p); }

long long f4_shim__Xtime_get_ticks(void) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (long long)tv.tv_sec * 10000000LL + (long long)tv.tv_usec * 10LL;
}

void f4_shim__wassert(const uint16_t *expr, const uint16_t *file, unsigned line) {
    (void)expr; (void)file;
    fprintf(stderr, "[f4_assert] assertion triggered at line %u\n", line);
}

int f4_shim__splitpath_s(const char *path, char *drv, size_t dsz, char *dir, size_t dirsz,
                         char *fname, size_t fsz, char *ext, size_t esz) {
    if (drv && dsz) drv[0] = '\0';
    if (dir && dirsz) dir[0] = '\0';
    if (fname && fsz) fname[0] = '\0';
    if (ext && esz) ext[0] = '\0';
    if (!path) return EINVAL;
    const char *slash = strrchr(path, '/');
    const char *bslash = strrchr(path, '\\');
    const char *sep = (bslash > slash) ? bslash : slash;
    const char *base = sep ? sep + 1 : path;
    if (sep && dir && dirsz) {
        size_t n = (size_t)(sep - path + 1);
        if (n >= dirsz) n = dirsz - 1;
        memcpy(dir, path, n);
        dir[n] = '\0';
    }
    const char *dot = strrchr(base, '.');
    if (dot && fname && fsz) {
        size_t n = (size_t)(dot - base);
        if (n >= fsz) n = fsz - 1;
        memcpy(fname, base, n);
        fname[n] = '\0';
        if (ext && esz) snprintf(ext, esz, "%s", dot);
    } else if (fname && fsz) {
        snprintf(fname, fsz, "%s", base);
    }
    return 0;
}

int f4_shim_MultiByteToWideChar(uint32_t cp, uint32_t flags, const char *src, int src_len, uint16_t *dst, int dst_len) {
    (void)cp; (void)flags;
    if (!src) return 0;
    int len = (src_len < 0) ? (int)strlen(src) + 1 : src_len;
    if (!dst || dst_len == 0) return len;
    int n = len < dst_len ? len : dst_len;
    for (int i = 0; i < n; ++i) dst[i] = (uint16_t)(unsigned char)src[i];
    return n;
}

int f4_shim_WideCharToMultiByte(uint32_t cp, uint32_t flags, const uint16_t *src, int src_len,
                                char *dst, int dst_len, const char *def_ch, int *used_def) {
    (void)cp; (void)flags; (void)def_ch;
    if (used_def) *used_def = 0;
    if (!src) return 0;
    int len = 0;
    if (src_len < 0) { while (src[len]) ++len; ++len; }
    else len = src_len;
    if (!dst || dst_len == 0) return len;
    int n = len < dst_len ? len : dst_len;
    for (int i = 0; i < n; ++i) dst[i] = (char)(src[i] & 0x7f);
    return n;
}

/* ---- Winsock / WinHTTP / UI shims ---- */
int f4_shim_WSAStartup(uint16_t ver, void *data) { (void)ver; (void)data; return 0; }
int f4_shim_WSACleanup(void) { return 0; }
int f4_shim_WSAGetLastError(void) { return errno; }
int f4_shim_closesocket(int s) { return close(s); }
uint16_t f4_shim_htons(uint16_t v) { return htons(v); }
int f4_shim_PeekMessageA(void *msg, void *hwnd, uint32_t minf, uint32_t maxf, uint32_t rem) {
    (void)msg; (void)hwnd; (void)minf; (void)maxf; (void)rem; return 0;
}
int f4_shim_TranslateMessage(const void *msg) { (void)msg; return 1; }
intptr_t f4_shim_DispatchMessageA(const void *msg) { (void)msg; return 0; }
int f4_shim_ShowCursor(int show) { return show ? 0 : -1; }
int f4_shim_GetCursorPos(int32_t *pt) { if (pt) { pt[0] = 0; pt[1] = 0; } return 1; }
int f4_shim_SetCursorPos(int x, int y) { (void)x; (void)y; return 1; }
int f4_shim_ClipCursor(const void *r) { (void)r; return 1; }
int f4_shim_GetClipCursor(void *r) { if (r) memset(r, 0, 16); return 1; }
void *f4_shim_SetFocus(void *hwnd) { return hwnd; }

/* ---- Forward declarations of shims in other runtime TUs for the master IAT table ---- */
extern void f4_shim_Sleep(uint32_t);
extern uint32_t f4_shim_GetLastError(void);
extern void f4_shim_SetLastError(uint32_t);
extern uint32_t f4_shim_GetCurrentThreadId(void);
extern void *f4_shim_GetCurrentThread(void);
extern void *f4_shim_GetCurrentProcess(void);
extern uint32_t f4_shim_GetCurrentProcessId(void);
extern uint32_t f4_shim_GetTickCount(void);
extern uint64_t f4_shim_GetTickCount64(void);
extern int f4_shim_QueryPerformanceCounter(int64_t *);
extern int f4_shim_QueryPerformanceFrequency(int64_t *);
extern void f4_shim_InitializeCriticalSection(void *);
extern int f4_shim_InitializeCriticalSectionAndSpinCount(void *, uint32_t);
extern void f4_shim_EnterCriticalSection(void *);
extern int f4_shim_TryEnterCriticalSection(void *);
extern void f4_shim_LeaveCriticalSection(void *);
extern void f4_shim_DeleteCriticalSection(void *);
extern uint32_t f4_shim_TlsAlloc(void);
extern void *f4_shim_TlsGetValue(uint32_t);
extern int f4_shim_TlsSetValue(uint32_t, void *);
extern int f4_shim_TlsFree(uint32_t);
extern void *f4_shim_CreateEventA(void *, int, int, const char *);
extern int f4_shim_SetEvent(void *);
extern int f4_shim_ResetEvent(void *);
extern void *f4_shim_CreateSemaphoreA(void *, int32_t, int32_t, const char *);
extern int f4_shim_ReleaseSemaphore(void *, int32_t, int32_t *);
extern void *f4_shim_CreateMutexA(void *, int, const char *);
extern int f4_shim_ReleaseMutex(void *);
extern uint32_t f4_shim_WaitForSingleObject(void *, uint32_t);
extern uint32_t f4_shim_WaitForSingleObjectEx(void *, uint32_t, int);
extern uint32_t f4_shim_WaitForMultipleObjects(uint32_t, void *const *, int, uint32_t);
extern int f4_shim_CloseHandle(void *);
extern void *f4_shim_VirtualAlloc(void *, size_t, uint32_t, uint32_t);
extern int f4_shim_VirtualFree(void *, size_t, uint32_t);
extern int f4_shim_VirtualProtect(void *, size_t, uint32_t, uint32_t *);
extern void *f4_shim_LocalAlloc(uint32_t, size_t);
extern void *f4_shim_LocalFree(void *);
extern void *f4_shim_CreateThread(void *, size_t, uint32_t (*)(void *), void *, uint32_t, uint32_t *);
extern int f4_shim_SetThreadPriority(void *, int);
extern int f4_shim_TerminateThread(void *, uint32_t);
extern void *f4_shim_LoadLibraryA(const char *);
extern void *f4_shim_GetProcAddress(void *, const char *);
extern int f4_shim_FreeLibrary(void *);
extern void f4_shim_OutputDebugStringA(const char *);
extern void f4_shim_GetSystemInfo(void *);
extern int f4_shim_GlobalMemoryStatusEx(void *);
extern int f4_shim_CoInitializeEx(void *, uint32_t);
extern void f4_shim_CoUninitialize(void);
extern int f4_shim_CoCreateInstance(const void *, void *, uint32_t, const void *, void **);
extern void *f4_shim_CreateFileA(const char *, uint32_t, uint32_t, void *, uint32_t, uint32_t, void *);
extern void *f4_shim_CreateFileW(const uint16_t *, uint32_t, uint32_t, void *, uint32_t, uint32_t, void *);
extern int f4_shim_ReadFile(void *, void *, uint32_t, uint32_t *, void *);
extern int f4_shim_WriteFile(void *, const void *, uint32_t, uint32_t *, void *);
extern int f4_shim_DeleteFileA(const char *);
extern int f4_shim_CreateDirectoryA(const char *, void *);
extern void *f4_shim_FindFirstFileA(const char *, void *);
extern int f4_shim_FindNextFileA(void *, void *);
extern int f4_shim_FindClose(void *);
extern uint32_t f4_shim_GetCurrentDirectoryA(uint32_t, char *);
extern uint32_t f4_shim_GetCurrentDirectoryW(uint32_t, uint16_t *);
extern int32_t f4_shim_CreateDXGIFactory(const void *, void **);
extern int32_t f4_shim_CreateDXGIFactory1(const void *, void **);
extern int32_t f4_shim_D3D11CreateDevice(void *, int, void *, uint32_t, const int *, uint32_t, uint32_t, void **, int *, void **);
extern int32_t f4_shim_D3D11CreateDeviceAndSwapChain(void *, int, void *, uint32_t, const int *, uint32_t, uint32_t, const void *, void **, void **, int *, void **);
extern bool f4_shim_SteamAPI_Init(void);
extern void f4_shim_SteamAPI_Shutdown(void);
extern void f4_shim_SteamAPI_RunCallbacks(void);
extern void f4_shim_SteamAPI_RegisterCallback(void *, int32_t);
extern void f4_shim_SteamAPI_UnregisterCallback(void *);
extern void f4_shim_SteamAPI_RegisterCallResult(void *, uint64_t);
extern void f4_shim_SteamAPI_UnregisterCallResult(void *, uint64_t);
extern void *f4_shim_SteamUser(void);
extern void *f4_shim_SteamFriends(void);
extern void *f4_shim_SteamUserStats(void);
extern void *f4_shim_SteamApps(void);
extern void *f4_shim_SteamUtils(void);
extern void *f4_shim_BinkOpen(const char *, uint32_t);
extern void f4_shim_BinkClose(void *);
extern int f4_shim_BinkDoFrame(void *);
extern void f4_shim_BinkNextFrame(void *);
extern int f4_shim_BinkWait(void *);
extern int f4_shim_BinkCopyToBufferRect(void *, void *, int32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t);
extern int f4_shim_BinkPause(void *, int);
extern int f4_shim_BinkShouldSkip(void *);
extern void f4_shim_BinkSetSoundTrack(uint32_t, uint32_t *);
extern void f4_shim_BinkSetVolume(void *, uint32_t, int32_t);
extern void *f4_shim_BinkOpenDirectSound(uintptr_t);
extern int f4_shim_BinkSetSoundSystem(void *, uintptr_t);
extern int32_t f4_shim_X3DAudioInitialize(uint32_t, float, uint8_t *);
extern void f4_shim_X3DAudioCalculate(const uint8_t *, const void *, const void *, uint32_t, void *);
extern int32_t f4_shim_XAudio2Create(void **, uint32_t, uint32_t);
extern int f4_shim_GFSDK_SSAO_CreateContext_D3D11(void *, void **, const void *, uint64_t);
extern void f4_shim_RaiseException(uint32_t, uint32_t, uint32_t, const uintptr_t *);
extern void f4_shim__CxxThrowException(void *, const void *);
extern int32_t f4_shim___CxxFrameHandler3(void *, void *, void *, void *);
extern int32_t f4_shim___C_specific_handler(void *, void *, void *, void *);
extern void *f4_shim_RtlLookupFunctionEntry(uint64_t, uint64_t *, void *);
extern void *f4_shim_RtlVirtualUnwind(uint32_t, uint64_t, uint64_t, void *, void *, void **, uint64_t *, void *);
extern void f4_shim_RtlUnwindEx(void *, void *, void *, void *, void *, void *);
extern void *f4_shim_SetUnhandledExceptionFilter(void *);
extern void f4_shim__Xbad_function_call(void);
extern void f4_shim__Xlength_error(const char *);
extern void f4_shim__Xout_of_range(const char *);
extern void f4_shim__Xinvalid_argument(const char *);
extern void f4_shim__Xoverflow_error(const char *);
extern void f4_shim__Xruntime_error(const char *);

#define SHIM(n) { #n, (void *)(uintptr_t)&f4_shim_##n }

static const F4IatShimEntry kIatShims[] = {
    SHIM(Sleep), SHIM(GetLastError), SHIM(SetLastError),
    SHIM(GetCurrentThreadId), SHIM(GetCurrentThread), SHIM(GetCurrentProcess), SHIM(GetCurrentProcessId),
    SHIM(GetTickCount), SHIM(GetTickCount64), SHIM(QueryPerformanceCounter), SHIM(QueryPerformanceFrequency),
    SHIM(InitializeCriticalSection), SHIM(InitializeCriticalSectionAndSpinCount),
    SHIM(EnterCriticalSection), SHIM(TryEnterCriticalSection), SHIM(LeaveCriticalSection), SHIM(DeleteCriticalSection),
    SHIM(TlsAlloc), SHIM(TlsGetValue), SHIM(TlsSetValue), SHIM(TlsFree),
    SHIM(CreateEventA), SHIM(SetEvent), SHIM(ResetEvent),
    SHIM(CreateSemaphoreA), SHIM(ReleaseSemaphore), SHIM(CreateMutexA), SHIM(ReleaseMutex),
    SHIM(WaitForSingleObject), SHIM(WaitForSingleObjectEx), SHIM(WaitForMultipleObjects), SHIM(CloseHandle),
    SHIM(VirtualAlloc), SHIM(VirtualFree), SHIM(VirtualProtect), SHIM(LocalAlloc), SHIM(LocalFree),
    SHIM(CreateThread), SHIM(SetThreadPriority), SHIM(TerminateThread),
    SHIM(LoadLibraryA), SHIM(GetProcAddress), SHIM(FreeLibrary), SHIM(OutputDebugStringA),
    SHIM(GetSystemInfo), SHIM(GlobalMemoryStatusEx),
    SHIM(CoInitializeEx), SHIM(CoUninitialize), SHIM(CoCreateInstance),
    SHIM(CreateFileA), SHIM(CreateFileW), SHIM(ReadFile), SHIM(WriteFile),
    SHIM(DeleteFileA), SHIM(CreateDirectoryA), SHIM(FindFirstFileA), SHIM(FindNextFileA), SHIM(FindClose),
    SHIM(GetCurrentDirectoryA), SHIM(GetCurrentDirectoryW),
    SHIM(MultiByteToWideChar), SHIM(WideCharToMultiByte),
    SHIM(PeekMessageA), SHIM(TranslateMessage), SHIM(DispatchMessageA),
    SHIM(ShowCursor), SHIM(GetCursorPos), SHIM(SetCursorPos), SHIM(ClipCursor), SHIM(GetClipCursor), SHIM(SetFocus),
    SHIM(WSAStartup), SHIM(WSACleanup), SHIM(WSAGetLastError), SHIM(closesocket), SHIM(htons),
    SHIM(memcpy_s), SHIM(memmove_s), SHIM(strcpy_s), SHIM(strncpy_s), SHIM(strcat_s), SHIM(strtok_s),
    SHIM(_stricmp), SHIM(_strnicmp), SHIM(_strlwr_s), SHIM(_strupr_s), SHIM(lstrlenA),
    SHIM(_finite), SHIM(_isnan), SHIM(_errno), SHIM(_access), SHIM(_aligned_malloc), SHIM(_aligned_free),
    SHIM(_Xtime_get_ticks), SHIM(_wassert), SHIM(_splitpath_s),
    SHIM(CreateDXGIFactory), SHIM(CreateDXGIFactory1),
    SHIM(D3D11CreateDevice), SHIM(D3D11CreateDeviceAndSwapChain),
    SHIM(SteamAPI_Init), SHIM(SteamAPI_Shutdown), SHIM(SteamAPI_RunCallbacks),
    SHIM(SteamAPI_RegisterCallback), SHIM(SteamAPI_UnregisterCallback),
    SHIM(SteamAPI_RegisterCallResult), SHIM(SteamAPI_UnregisterCallResult),
    SHIM(SteamUser), SHIM(SteamFriends), SHIM(SteamUserStats), SHIM(SteamApps), SHIM(SteamUtils),
    SHIM(BinkOpen), SHIM(BinkClose), SHIM(BinkDoFrame), SHIM(BinkNextFrame), SHIM(BinkWait),
    SHIM(BinkCopyToBufferRect), SHIM(BinkPause), SHIM(BinkShouldSkip),
    SHIM(BinkSetSoundTrack), SHIM(BinkSetVolume), SHIM(BinkOpenDirectSound), SHIM(BinkSetSoundSystem),
    SHIM(X3DAudioInitialize), SHIM(X3DAudioCalculate), SHIM(XAudio2Create),
    SHIM(GFSDK_SSAO_CreateContext_D3D11),
    SHIM(RaiseException), SHIM(_CxxThrowException), SHIM(__CxxFrameHandler3), SHIM(__C_specific_handler),
    SHIM(RtlLookupFunctionEntry), SHIM(RtlVirtualUnwind), SHIM(RtlUnwindEx), SHIM(SetUnhandledExceptionFilter),
    SHIM(_Xbad_function_call), SHIM(_Xlength_error), SHIM(_Xout_of_range),
    SHIM(_Xinvalid_argument), SHIM(_Xoverflow_error), SHIM(_Xruntime_error),
};

const F4IatShimEntry *f4_get_iat_shims(size_t *out_count) {
    if (out_count) *out_count = sizeof(kIatShims) / sizeof(kIatShims[0]);
    return kIatShims;
}

void *f4_lookup_iat_shim_by_name(const char *name) {
    if (!name) return NULL;
    size_t n = sizeof(kIatShims) / sizeof(kIatShims[0]);
    for (size_t i = 0; i < n; ++i) {
        if (strcmp(kIatShims[i].name, name) == 0) return kIatShims[i].fn;
    }
    return NULL;
}
