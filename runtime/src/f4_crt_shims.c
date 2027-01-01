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
extern int f4_shim_NvAPI_Initialize(void);
extern int f4_shim_NvAPI_Unload(void);
extern int f4_shim_NvAPI_EnumPhysicalGPUs(void **, uint32_t *);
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

/* User32 / GDI / Shell / Registry / INI / Time / MSVC CRT shims from f4_win32_user.c */
extern uint16_t f4_shim_RegisterClassA(const void *);
extern int f4_shim_UnregisterClassA(const char *, void *);
extern void *f4_shim_CreateWindowExA(uint32_t, const char *, const char *, uint32_t, int, int, int, int, void *, void *, void *, void *);
extern int f4_shim_DestroyWindow(void *);
extern intptr_t f4_shim_DefWindowProcA(void *, uint32_t, uintptr_t, intptr_t);
extern int f4_shim_ShowWindow(void *, int);
extern int f4_shim_SetForegroundWindow(void *);
extern int f4_shim_SetWindowPos(void *, void *, int, int, int, int, uint32_t);
extern int f4_shim_SetWindowTextA(void *, const char *);
extern void *f4_shim_GetActiveWindow(void);
extern void *f4_shim_GetForegroundWindow(void);
extern void *f4_shim_FindWindowA(const char *, const char *);
extern int f4_shim_IsIconic(void *);
extern int f4_shim_GetSystemMetrics(int);
extern int f4_shim_SetRect(void *, int, int, int, int);
extern int f4_shim_AdjustWindowRect(void *, uint32_t, int);
extern int f4_shim_GetClientRect(void *, void *);
extern int f4_shim_GetWindowRect(void *, void *);
extern int f4_shim_ClientToScreen(void *, void *);
extern void *f4_shim_GetStockObject(int);
extern void *f4_shim_GetDC(void *);
extern int f4_shim_GetDeviceCaps(void *, int);
extern int f4_shim_MessageBoxA(void *, const char *, const char *, uint32_t);
extern int f4_shim_MessageBoxW(void *, const uint16_t *, const uint16_t *, uint32_t);
extern int16_t f4_shim_GetAsyncKeyState(int);
extern int f4_shim_RegisterRawInputDevices(const void *, uint32_t, uint32_t);
extern uint32_t f4_shim_GetRawInputData(void *, uint32_t, void *, uint32_t *, uint32_t);
extern void *f4_shim_GetModuleHandleA(const char *);
extern void *f4_shim_GetModuleHandleW(const uint16_t *);
extern uint32_t f4_shim_GetModuleFileNameA(void *, char *, uint32_t);
extern uint32_t f4_shim_GetModuleFileNameW(void *, uint16_t *, uint32_t);
extern void f4_shim_ExitProcess(uint32_t);
extern void f4_shim_ExitThread(uint32_t);
extern uint32_t f4_shim_SleepEx(uint32_t, int);
extern int f4_shim_SwitchToThread(void);
extern uint32_t f4_shim_ResumeThread(void *);
extern uint32_t f4_shim_SuspendThread(void *);
extern uintptr_t f4_shim_SetThreadAffinityMask(void *, uintptr_t);
extern int f4_shim_GetExitCodeThread(void *, uint32_t *);
extern uint32_t f4_shim_GetThreadId(void *);
extern void *f4_shim_GetProcessHeap(void);
extern void *f4_shim_HeapAlloc(void *, uint32_t, size_t);
extern int f4_shim_HeapFree(void *, uint32_t, void *);
extern void *f4_shim_GlobalAlloc(uint32_t, size_t);
extern void *f4_shim_GlobalFree(void *);
extern void *f4_shim_GlobalLock(void *);
extern int f4_shim_GlobalUnlock(void *);
extern void f4_shim_InitializeSRWLock(void *);
extern void f4_shim_AcquireSRWLockExclusive(void *);
extern uint8_t f4_shim_TryAcquireSRWLockExclusive(void *);
extern uint8_t f4_shim_TryAcquireSRWLockShared(void *);
extern void *f4_shim_OpenEventA(uint32_t, int, const char *);
extern void *f4_shim_OpenMutexA(uint32_t, int, const char *);
extern void *f4_shim_CreateSemaphoreW(void *, int32_t, int32_t, const uint16_t *);
extern void *f4_shim_LoadLibraryExW(const uint16_t *, void *, uint32_t);
extern void f4_shim_OutputDebugStringW(const uint16_t *);
extern int f4_shim_IsDebuggerPresent(void);
extern void f4_shim_DebugBreak(void);
extern uint32_t f4_shim_SetErrorMode(uint32_t);
extern void *f4_shim_EncodePointer(void *);
extern void *f4_shim_DecodePointer(void *);
extern uint16_t f4_shim_RtlCaptureStackBackTrace(uint32_t, uint32_t, void **, uint32_t *);
extern int32_t f4_shim_CoInitialize(void *);
extern int32_t f4_shim_CoCreateGuid(void *);
extern void *f4_shim_CoTaskMemAlloc(size_t);
extern void f4_shim_CoTaskMemFree(void *);
extern uint32_t f4_shim_GetFileAttributesA(const char *);
extern uint32_t f4_shim_GetFileAttributesW(const uint16_t *);
extern int f4_shim_GetFileAttributesExA(const char *, int, void *);
extern int f4_shim_SetFileAttributesA(const char *, uint32_t);
extern int f4_shim_DeleteFileW(const uint16_t *);
extern int f4_shim_CreateDirectoryW(const uint16_t *, void *);
extern int f4_shim_CopyFileA(const char *, const char *, int);
extern int f4_shim_FlushFileBuffers(void *);
extern int f4_shim_SetEndOfFile(void *);
extern uint32_t f4_shim_GetFileSize(void *, uint32_t *);
extern int f4_shim_GetFileSizeEx(void *, int64_t *);
extern uint32_t f4_shim_SetFilePointer(void *, int32_t, int32_t *, uint32_t);
extern int f4_shim_SetFilePointerEx(void *, int64_t, int64_t *, uint32_t);
extern void *f4_shim_FindFirstFileW(const uint16_t *, void *);
extern int f4_shim_FindNextFileW(void *, void *);
extern uint32_t f4_shim_GetSystemDirectoryA(char *, uint32_t);
extern uint32_t f4_shim_GetSystemDirectoryW(uint16_t *, uint32_t);
extern uint32_t f4_shim_GetFullPathNameW(const uint16_t *, uint32_t, uint16_t *, uint16_t **);
extern int32_t f4_shim_SHGetFolderPathA(void *, int, void *, uint32_t, char *);
extern uint32_t f4_shim_GetPrivateProfileStringA(const char *, const char *, const char *, char *, uint32_t, const char *);
extern uint32_t f4_shim_GetPrivateProfileIntA(const char *, const char *, int, const char *);
extern int f4_shim_WritePrivateProfileStringA(const char *, const char *, const char *, const char *);
extern int32_t f4_shim_RegOpenKeyExA(void *, const char *, uint32_t, uint32_t, void **);
extern int32_t f4_shim_RegCreateKeyExA(void *, const char *, uint32_t, char *, uint32_t, uint32_t, void *, void **, uint32_t *);
extern int32_t f4_shim_RegQueryValueExA(void *, const char *, uint32_t *, uint32_t *, uint8_t *, uint32_t *);
extern int32_t f4_shim_RegSetValueExA(void *, const char *, uint32_t, uint32_t, const uint8_t *, uint32_t);
extern int32_t f4_shim_RegCloseKey(void *);
extern void f4_shim_GetLocalTime(void *);
extern void f4_shim_GetSystemTimeAsFileTime(uint64_t *);
extern uint32_t f4_shim_GetTimeZoneInformation(void *);
extern int f4_shim_GetFileTime(void *, uint64_t *, uint64_t *, uint64_t *);
extern int f4_shim_FileTimeToLocalFileTime(const uint64_t *, uint64_t *);
extern int f4_shim_FileTimeToSystemTime(const uint64_t *, void *);
extern int f4_shim_SystemTimeToFileTime(const void *, uint64_t *);
extern int32_t f4_shim_CompareFileTime(const uint64_t *, const uint64_t *);
extern uint16_t f4_shim___crtGetShowWindowMode(void);
extern void f4_shim__amsg_exit(int);
extern void f4_shim__cexit(void);
extern int f4_shim__ismbblead(uint32_t);
extern int f4_shim__IsNonwritableInCurrentImage(uint8_t *);
extern int f4_shim__XcptFilter(uint32_t, void *);
extern void f4_shim__initterm(void (**)(void), void (**)(void));
extern int f4_shim__initterm_e(int (**)(void), int (**)(void));
extern int64_t f4_shim__time64(int64_t *);
extern int f4_shim_lstrlenW(const uint16_t *);
extern int f4_shim_lstrcmpA(const char *, const char *);
extern int f4_shim_sprintf_s(char *, size_t, const char *, ...);
extern int f4_shim_fopen_s(FILE **, const char *, const char *);
extern int f4_shim_freopen_s(FILE **, const char *, const char *, FILE *);
extern void *f4_shim_bsearch_s(const void *, const void *, size_t, size_t, int (*)(void *, const void *, const void *), void *);
extern int f4_shim_sscanf_s(const char *, const char *, ...);
extern int f4_shim_strncat_s(char *, size_t, const char *, size_t);
extern int f4_shim_vsprintf_s(char *, size_t, const char *, void *);
extern int f4_shim__vsnprintf_s(char *, size_t, size_t, const char *, void *);
extern int f4_shim_vsnprintf_s(char *, size_t, size_t, const char *, void *);
extern int f4_shim_GetUserNameA(char *, uint32_t *);
extern int f4_shim_GetUserNameW(uint16_t *, uint32_t *);
extern int f4_shim_GetComputerNameA(char *, uint32_t *);
extern int f4_shim_GetVersionExA(void *);
extern char *f4_shim_GetCommandLineA(void);
extern uint32_t f4_shim_GetEnvironmentVariableA(const char *, char *, uint32_t);
extern int f4_shim_SetCurrentDirectoryA(const char *);
extern uint32_t f4_shim_GetTempPathA(uint32_t, char *);
extern int f4_shim_SHCreateDirectoryExA(void *, const char *, void *);
extern uint32_t f4_shim_timeGetTime(void);
extern uint32_t f4_shim_timeBeginPeriod(uint32_t);
extern uint32_t f4_shim_timeEndPeriod(uint32_t);
extern uint32_t f4_shim_GetUserDefaultLCID(void);
extern uint32_t f4_shim_GetACP(void);
extern int f4_shim_GetLocaleInfoA(uint32_t, uint32_t, char *, int);
extern void *f4_shim__onexit(void *);
extern void f4_shim__lock(int);
extern void f4_shim__unlock(int);
extern void *f4_shim___dllonexit(void *, void ***, void ***);
extern void *f4_shim___iob_func(void);
extern int f4_shim__itoa_s(int, char *, size_t, int);
extern void f4_shim__ftime64(void *);
extern void *f4_shim__gmtime64(const int64_t *);
extern void f4_shim___security_check_cookie(uintptr_t);
extern int32_t f4_shim_CoInitializeSecurity(void *, int32_t, void *, void *, uint32_t, uint32_t, void *, uint32_t, void *);
extern int32_t f4_shim_CoSetProxyBlanket(void *, uint32_t, uint32_t, void *, uint32_t, uint32_t, void *, uint32_t);
extern uint32_t f4_shim_timeGetDevCaps(uint32_t *, uint32_t);
extern void f4_winimp___set_app_type(int);
extern void f4_winimp___setusermatherr(void *);
extern int f4_winimp__configthreadlocale(int);
extern int f4_winimp__fmode;
extern int f4_winimp__commode;
extern char *f4_shim__acmdln;
extern uint32_t f4_shim_XInputGetState(uint32_t, void *);
extern uint32_t f4_shim_XInputSetState(uint32_t, const void *);
extern uint32_t f4_shim_XInputGetCapabilities(uint32_t, uint32_t, void *);

#define SHIM(n) { #n, (void *)(uintptr_t)&f4_shim_##n }
#define LIBC(n) { #n, (void *)(uintptr_t)&n }

uint32_t f4_shim_GetKeyboardLayoutNameA(char *out) {
    if (out) strcpy(out, "00000409");
    return 1;
}

typedef struct F4BeginThreadCtx {
    void (*fn)(void *);
    void *arg;
} F4BeginThreadCtx;

static uint32_t f4_beginthread_wrap(void *raw) {
    F4BeginThreadCtx *c = (F4BeginThreadCtx *)raw;
    void (*fn)(void *) = c->fn;
    void *arg = c->arg;
    free(c);
    if (fn) fn(arg);
    return 0;
}

uintptr_t f4_shim__beginthread(void (*start_address)(void *), uint32_t stack_size, void *arglist) {
    extern void *f4_shim_CreateThread(void *, size_t, uint32_t (*)(void *), void *, uint32_t, uint32_t *);
    F4BeginThreadCtx *c = (F4BeginThreadCtx *)malloc(sizeof(F4BeginThreadCtx));
    if (!c) return (uintptr_t)-1;
    c->fn = start_address;
    c->arg = arglist;
    void *h = f4_shim_CreateThread(NULL, stack_size, f4_beginthread_wrap, c, 0, NULL);
    if (!h) { free(c); return (uintptr_t)-1; }
    return (uintptr_t)h;
}

uintptr_t f4_winimp__beginthread(void (*start_address)(void *), uint32_t stack_size, void *arglist) {
    return f4_shim__beginthread(start_address, stack_size, arglist);
}

uint32_t f4_winimp_timeGetDevCaps(uint32_t *caps, uint32_t sz) {
    extern uint32_t f4_shim_timeGetDevCaps(uint32_t *, uint32_t);
    return f4_shim_timeGetDevCaps(caps, sz);
}

/* ---- Scaleform 4.3 Memory::* & AllocInfo::* dispatchers via Fallout4.exe pGlobalHeap (0x146577eb0) ---- */
extern uintptr_t g_f4_pe_base;
static inline void *f4_sf_global_heap(void) {
    if (!g_f4_pe_base) return NULL;
    return *(void *const *)(g_f4_pe_base + 0x6577eb0ULL);
}

void *f4_sf_alloc_info_ctor(void *self, uint32_t stat_id, const char *file, uint32_t line) {
    (void)file; (void)line;
    if (self) *(uint32_t *)self = stat_id;
    return self;
}

void *f4_sf_alloc(size_t size, const void *info) {
    void *heap = f4_sf_global_heap();
    if (heap) {
        typedef void *(*AllocFn)(void *, size_t, const void *);
        void **vt = *(void ***)heap;
        if (vt && vt[10]) return ((AllocFn)vt[10])(heap, size, info);
    }
    return malloc(size ? size : 16);
}

void *f4_sf_alloc_noinfo(size_t size) {
    return f4_sf_alloc(size, NULL);
}

void *f4_sf_alloc_auto_heap(const void *this_ptr, size_t size, const void *info) {
    void *heap = f4_sf_global_heap();
    if (heap) {
        typedef void *(*AllocAutoFn)(void *, const void *, size_t, const void *);
        void **vt = *(void ***)heap;
        if (vt && vt[14]) return ((AllocAutoFn)vt[14])(heap, this_ptr, size, info);
    }
    return malloc(size ? size : 16);
}

void *f4_sf_alloc_auto_heap_noinfo(const void *this_ptr, size_t size) {
    return f4_sf_alloc_auto_heap(this_ptr, size, NULL);
}

void *f4_sf_alloc_in_heap(void *heap, size_t size, const void *info) {
    if (!heap) heap = f4_sf_global_heap();
    if (heap) {
        typedef void *(*AllocFn)(void *, size_t, const void *);
        void **vt = *(void ***)heap;
        if (vt && vt[10]) return ((AllocFn)vt[10])(heap, size, info);
    }
    return malloc(size ? size : 16);
}

void *f4_sf_alloc_in_heap_noinfo(void *heap, size_t size) {
    return f4_sf_alloc_in_heap(heap, size, NULL);
}

void *f4_sf_realloc(void *old_ptr, size_t new_size) {
    void *heap = f4_sf_global_heap();
    if (heap) {
        typedef void *(*ReallocFn)(void *, void *, size_t);
        void **vt = *(void ***)heap;
        if (vt && vt[11]) return ((ReallocFn)vt[11])(heap, old_ptr, new_size);
    }
    return realloc(old_ptr, new_size ? new_size : 16);
}

void f4_sf_free(void *ptr) {
    if (!ptr) return;
    void *heap = f4_sf_global_heap();
    if (heap) {
        typedef void (*FreeFn)(void *, void *);
        void **vt = *(void ***)heap;
        if (vt && vt[12]) { ((FreeFn)vt[12])(heap, ptr); return; }
    }
    free(ptr);
}

void *f4_sf_alloc_gh(const void *ignored_heap_addr, size_t size) {
    (void)ignored_heap_addr;
    return f4_sf_alloc(size, NULL);
}

int f4_sf_return_true(void) { return 1; }
void f4_sf_noop(void) {}

void f4_sf_resourcelib_pinset_check_expand(void *self, void *pmemAddr) {
    typedef void (*SetCapFn)(void *, void *, size_t);
    SetCapFn fn = (SetCapFn)f4_lookup_native_fn(0x1421294d0ULL);
    if (!self || !fn) return;
    struct { size_t EntryCount; size_t SizeMask; } *tbl = *(void **)self;
    if (!tbl) {
        fn(self, pmemAddr, 8);
    } else if (tbl->EntryCount * 5 > (tbl->SizeMask + 1) * 4) {
        fn(self, pmemAddr, (tbl->SizeMask + 1) * 2);
    }
}

void f4_sf_fontmgr_check_expand(void *self, void *pmemAddr) {
    typedef void (*SetCapFn)(void *, void *, size_t);
    SetCapFn fn = (SetCapFn)f4_lookup_native_fn(0x1422e1bc0ULL);
    if (!self || !fn) return;
    struct { size_t EntryCount; size_t SizeMask; } *tbl = *(void **)self;
    if (!tbl) {
        fn(self, pmemAddr, 8);
    } else if (tbl->EntryCount * 5 > (tbl->SizeMask + 1) * 4) {
        fn(self, pmemAddr, (tbl->SizeMask + 1) * 2);
    }
}

size_t f4_sf_string_get_size(const void *self) {
    if (!self) return 0;
    uintptr_t raw = *(const uintptr_t *)self & ~(uintptr_t)3;
    if (!raw) return 0;
    return (*(const size_t *)raw) & 0x7fffffffffffffffULL;
}

const char *f4_sf_string_to_cstr(const void *self) {
    if (!self) return "";
    uintptr_t raw = *(const uintptr_t *)self & ~(uintptr_t)3;
    if (!raw) return "";
    return (const char *)(raw + 12); /* Size (8) + volatile int32_t RefCount (4) -> Data[] */
}

void *f4_sf_nocasekey_ctor(void *self, const void *str_ref) {
    if (self) *(const void **)self = str_ref;
    return self;
}

int f4_sf_hashset_entry_is_empty(const void *self) {
    return (self && *(const int64_t *)self == -2) ? 1 : 0;
}

void f4_sf_hashset_entry_set_cached_hash(void *self, size_t hash) {
    if (self) *((size_t *)self + 1) = hash;
}

size_t f4_sf_hashset_entry_get_cached_hash(const void *self, size_t mask) {
    return self ? (*((const size_t *)self + 1) & mask) : 0;
}

void f4_sf_hashset_entry_clear(void *self) {
    if (self) *(int64_t *)self = -2;
}

void *f4_sf_entry_data_ctor(void *self, uint32_t type, uint16_t flags) {
    if (self) {
        uint16_t *p = (uint16_t *)((uint8_t *)self + 8);
        p[0] = (uint16_t)type;
        p[1] = flags;
    }
    return self;
}

void *f4_sf_statebag_vcall_get(void *self, int id) {
    if (!self) return NULL;
    void **vt = *(void ***)self;
    if (!vt || !vt[3]) return NULL;
    typedef void *(*GetFn)(void *, int);
    return ((GetFn)vt[3])(self, id);
}

void f4_sf_statebag_vcall_get_states(void *self, void *pstates, const void *types, uint32_t count) {
    if (!self) return;
    void **vt = *(void ***)self;
    if (!vt || !vt[4]) return;
    typedef void (*GetStatesFn)(void *, void *, const void *, uint32_t);
    ((GetStatesFn)vt[4])(self, pstates, types, count);
}

int f4_shim__wcsicmp(const uint16_t *a, const uint16_t *b) {
    if (a == b) return 0;
    if (!a) return -1;
    if (!b) return 1;
    while (*a && *b) {
        uint16_t ca = *a++, cb = *b++;
        if (ca >= 'A' && ca <= 'Z') ca += 32;
        if (cb >= 'A' && cb <= 'Z') cb += 32;
        if (ca != cb) return (int)ca - (int)cb;
    }
    return (int)*a - (int)*b;
}
int f4_winimp__wcsicmp(const uint16_t *a, const uint16_t *b) {
    return f4_shim__wcsicmp(a, b);
}

uint64_t f4_shim__strtoui64(const char *str, char **endptr, int base) {
    return str ? (uint64_t)strtoull(str, endptr, base) : 0ULL;
}
uint64_t f4_winimp__strtoui64(const char *str, char **endptr, int base) {
    return f4_shim__strtoui64(str, endptr, base);
}

/* Safety shims for f4g_141610df0 ClipGeneratorData scrap hash map placeholders */
uint32_t f4_dat_141615900_pow2(uint32_t n) {
    if (n == 0) return 0;
    uint32_t cap = 1;
    for (uint32_t i = 0; i < 31 && cap < n; ++i) cap <<= 1;
    return cap;
}

void *f4_dat_141615900_scrap(void *heap, uint64_t size) {
    typedef void *(*GetScrapFn)(void *);
    typedef void *(*ScrapAllocFn)(void *, uint64_t, uint64_t);
    if (!heap) {
        GetScrapFn get_scrap = (GetScrapFn)f4_lookup_native_fn(0x141b0e470ULL);
        void *mm = f4_pe_va_to_host(0x1438cc980ULL);
        if (get_scrap && mm) heap = get_scrap(mm);
    }
    ScrapAllocFn alloc_fn = (ScrapAllocFn)f4_lookup_native_fn(0x141b13f70ULL);
    if (heap && alloc_fn) return alloc_fn(heap, size, 16);
    return calloc(1, size ? (size_t)size : 16);
}

void f4_dat_141616a60_scrapfree(void *heap, void *ptr) {
    typedef void (*ScrapFreeFn)(void *, void *);
    if (!ptr) return;
    ScrapFreeFn free_fn = (ScrapFreeFn)f4_lookup_native_fn(0x141b14580ULL);
    if (heap && free_fn) { free_fn(heap, ptr); return; }
}

/* ---- Generic BSTArrayAllocatorFunctor runtime handlers (Fallout 4 MemoryManager ABI) ---- */
static void *f4_bst_mm_alloc(size_t bytes) {
    typedef void *(*AllocFn)(size_t);
    if (bytes == 0) bytes = 16;
    AllocFn fn = (AllocFn)f4_lookup_native_fn(0x1400030d0ULL);
    if (fn) return fn(bytes);
    return malloc(bytes);
}

static void f4_bst_mm_free(void *ptr) {
    typedef void (*FreeFn)(void *);
    if (!ptr) return;
    FreeFn fn = (FreeFn)f4_lookup_native_fn(0x140003110ULL);
    if (fn) { fn(ptr); return; }
    free(ptr);
}

static void f4_bst_copy_split(uint8_t *dst, const uint8_t *src,
                              uint32_t curSize, uint32_t frontCopy,
                              uint32_t frontSkip, uint32_t elemSize) {
    if (!dst || !src || curSize == 0 || elemSize == 0) return;
    if (frontCopy > curSize) frontCopy = curSize;
    if (frontCopy > 0) {
        memcpy(dst, src, (size_t)frontCopy * elemSize);
    }
    if (curSize > frontCopy) {
        memcpy(dst + (size_t)(frontCopy + frontSkip) * elemSize,
               src + (size_t)frontCopy * elemSize,
               (size_t)(curSize - frontCopy) * elemSize);
    }
}

typedef struct {
    uint32_t capacity;
    uint32_t pad;
    void *heap;
} F4BSTSmallAlloc;

typedef struct {
    void *data;
    uint32_t capacity;
} F4BSTHeapAlloc;

uint8_t f4_bst_small_alloc(void *functor, uint32_t num, uint32_t elemSize) {
    if (!functor) return 0;
    F4BSTSmallAlloc *a = *(F4BSTSmallAlloc **)((uint8_t *)functor + 8);
    if (!a) return 0;
    uint32_t cap = num ? num : 1u;
    void *buf = f4_bst_mm_alloc((size_t)cap * (elemSize ? elemSize : 1u));
    if (!buf) return 0;
    a->heap = buf;
    a->capacity = cap & 0x7FFFFFFFu;
    return 1;
}

uint8_t f4_bst_small_realloc(void *functor, uint32_t minNewSize, uint32_t curSize,
                             uint32_t frontCopy, uint32_t frontSkip, uint32_t elemSize) {
    if (!functor) return 0;
    F4BSTSmallAlloc *a = *(F4BSTSmallAlloc **)((uint8_t *)functor + 8);
    if (!a) return 0;
    uint32_t oldCap = a->capacity & 0x7FFFFFFFu;
    int wasLocal = (a->capacity & 0x80000000u) != 0;
    uint8_t *oldData = wasLocal ? (uint8_t *)&a->heap : (uint8_t *)a->heap;
    uint32_t newCap = oldCap ? (oldCap * 2u) : 4u;
    if (newCap < minNewSize) newCap = minNewSize;
    uint8_t *newBuf = (uint8_t *)f4_bst_mm_alloc((size_t)newCap * (elemSize ? elemSize : 1u));
    if (!newBuf) return 0;
    f4_bst_copy_split(newBuf, oldData, curSize, frontCopy, frontSkip, elemSize);
    if (!wasLocal && oldData) f4_bst_mm_free(oldData);
    a->heap = newBuf;
    a->capacity = newCap & 0x7FFFFFFFu;
    return 1;
}

void f4_bst_small_dealloc(void *functor) {
    if (!functor) return;
    F4BSTSmallAlloc *a = *(F4BSTSmallAlloc **)((uint8_t *)functor + 8);
    if (!a) return;
    if (!(a->capacity & 0x80000000u) && a->heap) f4_bst_mm_free(a->heap);
    a->heap = NULL;
    a->capacity = 0;
}

uint8_t f4_bst_heap_alloc(void *functor, uint32_t num, uint32_t elemSize) {
    if (!functor) return 0;
    F4BSTHeapAlloc *a = *(F4BSTHeapAlloc **)((uint8_t *)functor + 8);
    if (!a) return 0;
    uint32_t cap = num ? num : 1u;
    void *buf = f4_bst_mm_alloc((size_t)cap * (elemSize ? elemSize : 1u));
    if (!buf) return 0;
    a->data = buf;
    a->capacity = cap;
    return 1;
}

uint8_t f4_bst_heap_realloc(void *functor, uint32_t minNewSize, uint32_t curSize,
                            uint32_t frontCopy, uint32_t frontSkip, uint32_t elemSize) {
    if (!functor) return 0;
    F4BSTHeapAlloc *a = *(F4BSTHeapAlloc **)((uint8_t *)functor + 8);
    if (!a) return 0;
    uint32_t oldCap = a->capacity;
    uint8_t *oldData = (uint8_t *)a->data;
    uint32_t newCap = oldCap ? (oldCap * 2u) : 4u;
    if (newCap < minNewSize) newCap = minNewSize;
    uint8_t *newBuf = (uint8_t *)f4_bst_mm_alloc((size_t)newCap * (elemSize ? elemSize : 1u));
    if (!newBuf) return 0;
    f4_bst_copy_split(newBuf, oldData, curSize, frontCopy, frontSkip, elemSize);
    if (oldData) f4_bst_mm_free(oldData);
    a->data = newBuf;
    a->capacity = newCap;
    return 1;
}

void f4_bst_heap_dealloc(void *functor) {
    if (!functor) return;
    F4BSTHeapAlloc *a = *(F4BSTHeapAlloc **)((uint8_t *)functor + 8);
    if (!a) return;
    if (a->data) f4_bst_mm_free(a->data);
    a->data = NULL;
    a->capacity = 0;
}

extern int f4_shim_GetOverlappedResult(void *, void *, uint32_t *, int);
const F4IatShimEntry *f4_get_iat_shims(size_t *out_count);
static const F4IatShimEntry kIatShims[] = {
    SHIM(Sleep), SHIM(SleepEx), SHIM(SwitchToThread), SHIM(GetLastError), SHIM(SetLastError),
    SHIM(GetCurrentThreadId), SHIM(GetCurrentThread), SHIM(GetCurrentProcess), SHIM(GetCurrentProcessId),
    SHIM(GetTickCount), SHIM(GetTickCount64), SHIM(QueryPerformanceCounter), SHIM(QueryPerformanceFrequency),
    SHIM(InitializeCriticalSection), SHIM(InitializeCriticalSectionAndSpinCount),
    SHIM(EnterCriticalSection), SHIM(TryEnterCriticalSection), SHIM(LeaveCriticalSection), SHIM(DeleteCriticalSection),
    SHIM(InitializeSRWLock), SHIM(AcquireSRWLockExclusive), SHIM(TryAcquireSRWLockExclusive), SHIM(TryAcquireSRWLockShared),
    SHIM(TlsAlloc), SHIM(TlsGetValue), SHIM(TlsSetValue), SHIM(TlsFree),
    SHIM(CreateEventA), SHIM(OpenEventA), SHIM(SetEvent), SHIM(ResetEvent),
    SHIM(CreateSemaphoreA), SHIM(CreateSemaphoreW), SHIM(ReleaseSemaphore),
    SHIM(CreateMutexA), SHIM(OpenMutexA), SHIM(ReleaseMutex),
    SHIM(WaitForSingleObject), SHIM(WaitForSingleObjectEx), SHIM(WaitForMultipleObjects), SHIM(CloseHandle),
    SHIM(VirtualAlloc), SHIM(VirtualFree), SHIM(VirtualProtect), SHIM(LocalAlloc), SHIM(LocalFree),
    SHIM(GetProcessHeap), SHIM(HeapAlloc), SHIM(HeapFree),
    SHIM(GlobalAlloc), SHIM(GlobalFree), SHIM(GlobalLock), SHIM(GlobalUnlock),
    SHIM(CreateThread), SHIM(ResumeThread), SHIM(SuspendThread), SHIM(SetThreadPriority),
    SHIM(SetThreadAffinityMask), SHIM(TerminateThread), SHIM(ExitThread), SHIM(ExitProcess),
    SHIM(GetExitCodeThread), SHIM(GetThreadId),
    SHIM(LoadLibraryA), SHIM(LoadLibraryExW), SHIM(GetProcAddress), SHIM(FreeLibrary),
    SHIM(GetModuleHandleA), SHIM(GetModuleHandleW), SHIM(GetModuleFileNameA), SHIM(GetModuleFileNameW),
    SHIM(OutputDebugStringA), SHIM(OutputDebugStringW), SHIM(IsDebuggerPresent), SHIM(DebugBreak),
    SHIM(SetErrorMode), SHIM(EncodePointer), SHIM(DecodePointer), SHIM(RtlCaptureStackBackTrace),
    SHIM(GetSystemInfo), SHIM(GlobalMemoryStatusEx),
    SHIM(CoInitialize), SHIM(CoInitializeEx), SHIM(CoUninitialize), SHIM(CoCreateInstance),
    SHIM(CoCreateGuid), SHIM(CoTaskMemAlloc), SHIM(CoTaskMemFree),
    SHIM(CreateFileA), SHIM(CreateFileW), SHIM(ReadFile), SHIM(WriteFile),
    SHIM(DeleteFileA), SHIM(DeleteFileW), SHIM(CreateDirectoryA), SHIM(CreateDirectoryW),
    SHIM(CopyFileA), SHIM(FlushFileBuffers), SHIM(SetEndOfFile),
    SHIM(GetFileSize), SHIM(GetFileSizeEx), SHIM(SetFilePointer), SHIM(SetFilePointerEx),
    SHIM(GetFileAttributesA), SHIM(GetFileAttributesW), SHIM(GetFileAttributesExA), SHIM(SetFileAttributesA),
    SHIM(FindFirstFileA), SHIM(FindFirstFileW), SHIM(FindNextFileA), SHIM(FindNextFileW), SHIM(FindClose),
    SHIM(GetCurrentDirectoryA), SHIM(GetCurrentDirectoryW), SHIM(GetSystemDirectoryA), SHIM(GetSystemDirectoryW),
    SHIM(GetFullPathNameW), SHIM(SHGetFolderPathA),
    SHIM(GetPrivateProfileStringA), SHIM(GetPrivateProfileIntA), SHIM(WritePrivateProfileStringA),
    SHIM(RegOpenKeyExA), SHIM(RegCreateKeyExA), SHIM(RegQueryValueExA), SHIM(RegSetValueExA), SHIM(RegCloseKey),
    SHIM(GetLocalTime), SHIM(GetSystemTimeAsFileTime), SHIM(GetTimeZoneInformation),
    SHIM(GetFileTime), SHIM(FileTimeToLocalFileTime), SHIM(FileTimeToSystemTime), SHIM(SystemTimeToFileTime), SHIM(CompareFileTime),
    SHIM(MultiByteToWideChar), SHIM(WideCharToMultiByte),
    SHIM(RegisterClassA), SHIM(UnregisterClassA), SHIM(CreateWindowExA), SHIM(DestroyWindow),
    SHIM(DefWindowProcA), SHIM(ShowWindow), SHIM(SetForegroundWindow), SHIM(SetWindowPos), SHIM(SetWindowTextA),
    SHIM(GetActiveWindow), SHIM(GetForegroundWindow), SHIM(FindWindowA), SHIM(IsIconic),
    SHIM(GetSystemMetrics), SHIM(SetRect), SHIM(AdjustWindowRect), SHIM(GetClientRect), SHIM(GetWindowRect),
    SHIM(ClientToScreen), SHIM(GetStockObject), SHIM(GetDC), SHIM(GetDeviceCaps),
    SHIM(MessageBoxA), SHIM(MessageBoxW), SHIM(GetAsyncKeyState),
    SHIM(RegisterRawInputDevices), SHIM(GetRawInputData),
    SHIM(PeekMessageA), SHIM(TranslateMessage), SHIM(DispatchMessageA),
    SHIM(ShowCursor), SHIM(GetCursorPos), SHIM(SetCursorPos), SHIM(ClipCursor), SHIM(GetClipCursor), SHIM(SetFocus),
    SHIM(WSAStartup), SHIM(WSACleanup), SHIM(WSAGetLastError), SHIM(closesocket), SHIM(htons),
    SHIM(memcpy_s), SHIM(memmove_s), SHIM(strcpy_s), SHIM(strncpy_s), SHIM(strcat_s), SHIM(strncat_s), SHIM(strtok_s),
    SHIM(sprintf_s), SHIM(vsprintf_s), SHIM(_vsnprintf_s), SHIM(vsnprintf_s),
    SHIM(sscanf_s), SHIM(fopen_s), SHIM(freopen_s), SHIM(bsearch_s),
    SHIM(GetUserNameA), SHIM(GetUserNameW), SHIM(GetComputerNameA), SHIM(GetVersionExA),
    SHIM(GetCommandLineA), SHIM(GetEnvironmentVariableA), SHIM(SetCurrentDirectoryA),
    SHIM(GetTempPathA), SHIM(SHCreateDirectoryExA),
    SHIM(timeGetTime), SHIM(timeBeginPeriod), SHIM(timeEndPeriod),
    SHIM(GetUserDefaultLCID), SHIM(GetACP), SHIM(GetLocaleInfoA),
    SHIM(_stricmp), SHIM(_strnicmp), SHIM(_wcsicmp), SHIM(_strtoui64), SHIM(_strlwr_s), SHIM(_strupr_s), SHIM(lstrlenA), SHIM(lstrlenW), SHIM(lstrcmpA),
    SHIM(_finite), SHIM(_isnan), SHIM(_errno), SHIM(_access), SHIM(_aligned_malloc), SHIM(_aligned_free),
    SHIM(_Xtime_get_ticks), SHIM(_wassert), SHIM(_splitpath_s), SHIM(_time64),
    SHIM(__crtGetShowWindowMode), SHIM(_amsg_exit), SHIM(_cexit), SHIM(_ismbblead),
    SHIM(_IsNonwritableInCurrentImage), SHIM(_XcptFilter), SHIM(_initterm), SHIM(_initterm_e),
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
    SHIM(GFSDK_SSAO_CreateContext_D3D11), SHIM(NvAPI_Initialize), SHIM(NvAPI_Unload), SHIM(NvAPI_EnumPhysicalGPUs),
    SHIM(RaiseException), SHIM(_CxxThrowException), SHIM(__CxxFrameHandler3), SHIM(__C_specific_handler),
    SHIM(RtlLookupFunctionEntry), SHIM(RtlVirtualUnwind), SHIM(RtlUnwindEx), SHIM(SetUnhandledExceptionFilter),
    SHIM(_Xbad_function_call), SHIM(_Xlength_error), SHIM(_Xout_of_range),
    SHIM(_Xinvalid_argument), SHIM(_Xoverflow_error), SHIM(_Xruntime_error),
    SHIM(_onexit), SHIM(_lock), SHIM(_unlock), SHIM(__dllonexit), SHIM(__iob_func),
    SHIM(_itoa_s), SHIM(_ftime64), SHIM(_gmtime64), SHIM(__security_check_cookie),
    SHIM(CoInitializeSecurity), SHIM(CoSetProxyBlanket), SHIM(timeGetDevCaps),
    SHIM(_beginthread), SHIM(GetKeyboardLayoutNameA), SHIM(GetOverlappedResult),
    { "__set_app_type", (void *)(uintptr_t)&f4_winimp___set_app_type },
    { "__setusermatherr", (void *)(uintptr_t)&f4_winimp___setusermatherr },
    { "_configthreadlocale", (void *)(uintptr_t)&f4_winimp__configthreadlocale },
    { "_fmode", (void *)&f4_winimp__fmode },
    { "_commode", (void *)&f4_winimp__commode },
    { "_acmdln", (void *)&f4_shim__acmdln },
    SHIM(XInputGetState), SHIM(XInputSetState), SHIM(XInputGetCapabilities),
    LIBC(memset), LIBC(memcpy), LIBC(memmove), LIBC(memcmp), LIBC(malloc), LIBC(free),
    LIBC(strcmp), LIBC(strncmp), LIBC(strchr), LIBC(strrchr), LIBC(strstr), LIBC(strlen),
    LIBC(atoi), LIBC(atof), LIBC(strtod), LIBC(strtol), LIBC(rand), LIBC(srand),
    LIBC(printf), LIBC(fprintf), LIBC(sprintf), LIBC(snprintf), LIBC(vsnprintf),
    LIBC(fread), LIBC(fwrite), LIBC(fseek), LIBC(ftell), LIBC(fflush), LIBC(fopen), LIBC(fclose),
    LIBC(sin), LIBC(cos), LIBC(tan), LIBC(sinf), LIBC(cosf), LIBC(tanf),
    LIBC(asin), LIBC(acos), LIBC(atan), LIBC(atan2), LIBC(asinf), LIBC(acosf), LIBC(atanf), LIBC(atan2f),
    LIBC(sqrt), LIBC(sqrtf), LIBC(pow), LIBC(powf), LIBC(exp), LIBC(expf),
    LIBC(log), LIBC(logf), LIBC(log10f), LIBC(floor), LIBC(floorf), LIBC(ceil), LIBC(ceilf),
    LIBC(fmod), LIBC(fmodf), LIBC(modf), LIBC(fabs), LIBC(fabsf), LIBC(qsort), LIBC(bsearch),
    LIBC(isalpha), LIBC(isdigit), LIBC(isspace), LIBC(isxdigit), LIBC(tolower), LIBC(toupper),
    LIBC(exit), LIBC(_exit),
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
