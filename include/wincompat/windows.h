#pragma once
/* Complete Win32 LLP64 header for Apple Silicon f4_decomp ARM64 compilation. */
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifndef WINAPI
#define WINAPI
#endif
#ifndef APIENTRY
#define APIENTRY
#endif
#ifndef CALLBACK
#define CALLBACK
#endif
#ifndef STDMETHODCALLTYPE
#define STDMETHODCALLTYPE __stdcall
#endif
#ifndef MAX_PATH
#define MAX_PATH 260
#endif
#ifndef TRUE
#define TRUE 1
#endif
#ifndef FALSE
#define FALSE 0
#endif

#define PM_NOREMOVE 0x0000u
#define PM_REMOVE 0x0001u
#define PM_NOYIELD 0x0002u
#define MB_OK 0x00000000u
#define MB_OKCANCEL 0x00000001u
#define MB_ABORTRETRYIGNORE 0x00000002u
#define MB_YESNOCANCEL 0x00000003u
#define MB_YESNO 0x00000004u
#define MB_ICONHAND 0x00000010u
#define MB_ICONERROR 0x00000010u
#define MB_ICONSTOP 0x00000010u
#define MB_ICONQUESTION 0x00000020u
#define MB_ICONEXCLAMATION 0x00000030u
#define MB_ICONWARNING 0x00000030u
#define MB_ICONASTERISK 0x00000040u
#define MB_ICONINFORMATION 0x00000040u
#define WM_DESTROY 0x0002u
#define WM_SIZE 0x0005u
#define WM_ACTIVATE 0x0006u
#define WM_CLOSE 0x0010u
#define WM_QUIT 0x0012u
#define WM_INPUT 0x00FFu
#define WM_KEYDOWN 0x0100u
#define WM_KEYUP 0x0101u
#define WM_CHAR 0x0102u
#define WM_SYSKEYDOWN 0x0104u
#define SW_HIDE 0
#define SW_SHOWNORMAL 1
#define SW_SHOW 5
#define SW_SHOWDEFAULT 10
#define WS_OVERLAPPED 0x00000000u
#define WS_POPUP 0x80000000u
#define WS_VISIBLE 0x10000000u
#define WS_CAPTION 0x00C00000u
#define WS_SYSMENU 0x00080000u
#define WS_THICKFRAME 0x00040000u
#define WS_MINIMIZEBOX 0x00020000u
#define WS_MAXIMIZEBOX 0x00010000u
#define WS_OVERLAPPEDWINDOW (WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX)
#define CS_VREDRAW 0x0001u
#define CS_HREDRAW 0x0002u
#define CS_OWNDC 0x0020u

typedef int BOOL;
typedef unsigned char BYTE, UCHAR, *PBYTE, *LPBYTE;
typedef unsigned short WORD, USHORT, *PWORD, *LPWORD;
typedef unsigned long DWORD, ULONG, *PDWORD, *LPDWORD;
typedef unsigned int UINT, *PUINT;
typedef int INT, *PINT;
typedef long LONG, *PLONG;
typedef short SHORT;
typedef char CHAR, *LPSTR, *PSTR;
typedef const char *LPCSTR, *PCSTR;
typedef float FLOAT;
typedef double DOUBLE;
typedef void VOID, *PVOID, *LPVOID;
typedef const void *LPCVOID;
typedef long long LONGLONG, INT64, LONG64, *PLONG64;
typedef unsigned long long ULONGLONG, UINT64, DWORD64, ULONG64, *PULONG64;
#ifndef WAIT_ABANDONED
#define WAIT_ABANDONED 0x00000080UL
#endif
#ifndef WAIT_FAILED
#define WAIT_FAILED 0xFFFFFFFFUL
#endif
typedef signed char INT8;
typedef unsigned char UINT8;
typedef short INT16;
typedef unsigned short UINT16;
typedef int INT32;
typedef unsigned int UINT32;
typedef uintptr_t UINT_PTR, ULONG_PTR, DWORD_PTR, WPARAM;
typedef intptr_t INT_PTR, LONG_PTR, LPARAM, LRESULT;
typedef size_t SIZE_T;
typedef LONG HRESULT, NTSTATUS;

#ifdef __cplusplus
typedef wchar_t WCHAR;
#else
typedef unsigned short WCHAR;
#endif
typedef WCHAR *LPWSTR, *PWSTR;
typedef const WCHAR *LPCWSTR, *PCWSTR;

struct HWND__ { int unused; };
struct HINSTANCE__ { int unused; };
struct HDC__ { int unused; };
struct HKEY__ { int unused; };
struct HMODULE__ { int unused; };
struct HMONITOR__ { int unused; };
typedef void *HANDLE, *HMODULE, *HINSTANCE, *HWND, *HDC, *HGLRC, *HKEY, *HICON, *HCURSOR, *HBRUSH, *HMENU, *HRSRC, *HGLOBAL, *HLOCAL, *HMONITOR;

#define INVALID_HANDLE_VALUE ((HANDLE)(intptr_t)-1)
#define INVALID_FILE_ATTRIBUTES ((DWORD)0xFFFFFFFFu)
#define S_OK ((HRESULT)0)
#define S_FALSE ((HRESULT)1)
#define E_FAIL ((HRESULT)0x80004005u)
#define E_INVALIDARG ((HRESULT)0x80070057u)
#define E_OUTOFMEMORY ((HRESULT)0x8007000Eu)
#define E_NOINTERFACE ((HRESULT)0x80004002u)
#define E_NOTIMPL ((HRESULT)0x80004001u)
#define SUCCEEDED(hr) (((HRESULT)(hr)) >= 0)
#define FAILED(hr) (((HRESULT)(hr)) < 0)

#define INFINITE 0xFFFFFFFFu
#define WAIT_OBJECT_0 0u
#define WAIT_TIMEOUT 258u
#define WAIT_FAILED 0xFFFFFFFFu

#define GENERIC_READ 0x80000000u
#define GENERIC_WRITE 0x40000000u
#define FILE_SHARE_READ 0x00000001u
#define FILE_SHARE_WRITE 0x00000002u
#define CREATE_NEW 1u
#define CREATE_ALWAYS 2u
#define OPEN_EXISTING 3u
#define OPEN_ALWAYS 4u
#define TRUNCATE_EXISTING 5u
#define FILE_ATTRIBUTE_READONLY 0x00000001u
#define FILE_ATTRIBUTE_HIDDEN 0x00000002u
#define FILE_ATTRIBUTE_SYSTEM 0x00000004u
#define FILE_ATTRIBUTE_DIRECTORY 0x00000010u
#define FILE_ATTRIBUTE_ARCHIVE 0x00000020u
#define FILE_ATTRIBUTE_DEVICE 0x00000040u
#define FILE_ATTRIBUTE_NORMAL 0x00000080u
#define FILE_ATTRIBUTE_TEMPORARY 0x00000100u
#define FILE_ATTRIBUTE_SPARSE_FILE 0x00000200u
#define FILE_ATTRIBUTE_REPARSE_POINT 0x00000400u
#define FILE_ATTRIBUTE_COMPRESSED 0x00000800u
#define FILE_ATTRIBUTE_OFFLINE 0x00001000u
#define FILE_ATTRIBUTE_NOT_CONTENT_INDEXED 0x00002000u
#define FILE_ATTRIBUTE_ENCRYPTED 0x00004000u
#define FILE_BEGIN 0u
#define FILE_CURRENT 1u
#define FILE_END 2u

#define MEM_COMMIT 0x00001000u
#define MEM_RESERVE 0x00002000u
#define MEM_DECOMMIT 0x00004000u
#define MEM_RELEASE 0x00008000u
#define PAGE_NOACCESS 0x01u
#define PAGE_READONLY 0x02u
#define PAGE_READWRITE 0x04u
#define PAGE_EXECUTE_READ 0x20u
#define PAGE_EXECUTE_READWRITE 0x40u

typedef struct _GUID {
    unsigned long Data1;
    unsigned short Data2;
    unsigned short Data3;
    unsigned char Data4[8];
} GUID, IID, CLSID;
typedef struct _LUID {
    DWORD LowPart;
    LONG HighPart;
} LUID, *PLUID;
#ifdef __cplusplus
typedef const GUID &REFGUID;
typedef const IID &REFIID;
typedef const CLSID &REFCLSID;
#else
typedef const GUID *REFGUID;
typedef const IID *REFIID;
typedef const CLSID *REFCLSID;
#endif

#ifndef HKEY_LOCAL_MACHINE
typedef HANDLE HKEY;
typedef HKEY *PHKEY;
typedef DWORD REGSAM;
#define HKEY_CLASSES_ROOT   ((HKEY)(uintptr_t)0x80000000ULL)
#define HKEY_CURRENT_USER   ((HKEY)(uintptr_t)0x80000001ULL)
#define HKEY_LOCAL_MACHINE  ((HKEY)(uintptr_t)0x80000002ULL)
#define HKEY_USERS          ((HKEY)(uintptr_t)0x80000003ULL)
#define KEY_QUERY_VALUE     0x0001u
#define KEY_SET_VALUE       0x0002u
#define KEY_CREATE_SUB_KEY  0x0004u
#define KEY_ENUMERATE_SUB_KEYS 0x0008u
#define KEY_READ            0x20019u
#define KEY_WRITE           0x20006u
#define KEY_ALL_ACCESS      0xF003Fu
#define REG_NONE            0u
#define REG_SZ              1u
#define REG_EXPAND_SZ       2u
#define REG_BINARY          3u
#define REG_DWORD           4u
#define REG_QWORD           11u
#endif

#ifndef FILE_FLAG_WRITE_THROUGH
#define FILE_FLAG_WRITE_THROUGH       0x80000000u
#define FILE_FLAG_OVERLAPPED          0x40000000u
#define FILE_FLAG_NO_BUFFERING        0x20000000u
#define FILE_FLAG_RANDOM_ACCESS       0x10000000u
#define FILE_FLAG_SEQUENTIAL_SCAN     0x08000000u
#define FILE_FLAG_DELETE_ON_CLOSE     0x04000000u
#define FILE_FLAG_BACKUP_SEMANTICS    0x02000000u
#define FILE_FLAG_POSIX_SEMANTICS     0x01000000u
#endif

typedef struct _FILETIME {
    DWORD dwLowDateTime;
    DWORD dwHighDateTime;
} FILETIME, *PFILETIME, *LPFILETIME;

typedef struct _SYSTEMTIME {
    WORD wYear, wMonth, wDayOfWeek, wDay, wHour, wMinute, wSecond, wMilliseconds;
} SYSTEMTIME, *PSYSTEMTIME, *LPSYSTEMTIME;

typedef struct _WIN32_FIND_DATAA {
    DWORD dwFileAttributes;
    FILETIME ftCreationTime;
    FILETIME ftLastAccessTime;
    FILETIME ftLastWriteTime;
    DWORD nFileSizeHigh;
    DWORD nFileSizeLow;
    DWORD dwReserved0;
    DWORD dwReserved1;
    CHAR cFileName[MAX_PATH];
    CHAR cAlternateFileName[14];
} WIN32_FIND_DATAA, *PWIN32_FIND_DATAA, *LPWIN32_FIND_DATAA;

typedef struct _WIN32_FIND_DATAW {
    DWORD dwFileAttributes;
    FILETIME ftCreationTime;
    FILETIME ftLastAccessTime;
    FILETIME ftLastWriteTime;
    DWORD nFileSizeHigh;
    DWORD nFileSizeLow;
    DWORD dwReserved0;
    DWORD dwReserved1;
    WCHAR cFileName[MAX_PATH];
    WCHAR cAlternateFileName[14];
} WIN32_FIND_DATAW, *PWIN32_FIND_DATAW, *LPWIN32_FIND_DATAW;

typedef union _LARGE_INTEGER {
    struct { DWORD LowPart; LONG HighPart; };
    struct { DWORD LowPart; LONG HighPart; } u;
    LONGLONG QuadPart;
} LARGE_INTEGER, *PLARGE_INTEGER;

typedef union _ULARGE_INTEGER {
    struct { DWORD LowPart; DWORD HighPart; };
    struct { DWORD LowPart; DWORD HighPart; } u;
    ULONGLONG QuadPart;
} ULARGE_INTEGER, *PULARGE_INTEGER;

typedef struct _RTL_CRITICAL_SECTION {
    void *DebugInfo;
    LONG LockCount;
    LONG RecursionCount;
    HANDLE OwningThread;
    HANDLE LockSemaphore;
    ULONG_PTR SpinCount;
} CRITICAL_SECTION, *PCRITICAL_SECTION, *LPCRITICAL_SECTION;

typedef struct _SECURITY_ATTRIBUTES {
    DWORD nLength;
    LPVOID lpSecurityDescriptor;
    BOOL bInheritHandle;
} SECURITY_ATTRIBUTES, *LPSECURITY_ATTRIBUTES;

typedef struct _OVERLAPPED {
    ULONG_PTR Internal;
    ULONG_PTR InternalHigh;
    union {
        struct { DWORD Offset; DWORD OffsetHigh; };
        PVOID Pointer;
    };
    HANDLE hEvent;
} OVERLAPPED, *LPOVERLAPPED;

typedef struct tagRECT { LONG left, top, right, bottom; } RECT, *PRECT, *LPRECT;
typedef struct tagPOINT { LONG x, y; } POINT, *PPOINT, *LPPOINT;
typedef struct tagSIZE { LONG cx, cy; } SIZE, *PSIZE, *LPSIZE;
typedef struct tagMSG {
    HWND hwnd;
    UINT message;
    WPARAM wParam;
    LPARAM lParam;
    DWORD time;
    POINT pt;
} MSG, *PMSG, *LPMSG;

typedef struct _SYSTEM_INFO {
    DWORD dwOemId;
    DWORD dwPageSize;
    LPVOID lpMinimumApplicationAddress;
    LPVOID lpMaximumApplicationAddress;
    DWORD_PTR dwActiveProcessorMask;
    DWORD dwNumberOfProcessors;
    DWORD dwProcessorType;
    DWORD dwAllocationGranularity;
    WORD wProcessorLevel;
    WORD wProcessorRevision;
} SYSTEM_INFO, *LPSYSTEM_INFO;

typedef struct _MEMORYSTATUSEX {
    DWORD dwLength;
    DWORD dwMemoryLoad;
    DWORD64 ullTotalPhys;
    DWORD64 ullAvailPhys;
    DWORD64 ullTotalPageFile;
    DWORD64 ullAvailPageFile;
    DWORD64 ullTotalVirtual;
    DWORD64 ullAvailVirtual;
    DWORD64 ullAvailExtendedVirtual;
} MEMORYSTATUSEX, *LPMEMORYSTATUSEX;

typedef struct _EXCEPTION_RECORD {
    DWORD ExceptionCode;
    DWORD ExceptionFlags;
    struct _EXCEPTION_RECORD *ExceptionRecord;
    PVOID ExceptionAddress;
    DWORD NumberParameters;
    ULONG_PTR ExceptionInformation[15];
} EXCEPTION_RECORD, *PEXCEPTION_RECORD;

typedef struct _EXCEPTION_POINTERS {
    PEXCEPTION_RECORD ExceptionRecord;
    void *ContextRecord;
} EXCEPTION_POINTERS, *PEXCEPTION_POINTERS;

typedef DWORD (WINAPI *LPTHREAD_START_ROUTINE)(LPVOID lpThreadParameter);

#ifdef __cplusplus
extern "C" {
#endif
void WINAPI Sleep(DWORD ms);
DWORD WINAPI GetLastError(void);
void WINAPI SetLastError(DWORD err);
DWORD WINAPI GetCurrentThreadId(void);
HANDLE WINAPI GetCurrentThread(void);
HANDLE WINAPI GetCurrentProcess(void);
DWORD WINAPI GetCurrentProcessId(void);
DWORD WINAPI GetTickCount(void);
ULONGLONG WINAPI GetTickCount64(void);
BOOL WINAPI QueryPerformanceCounter(LARGE_INTEGER *out);
BOOL WINAPI QueryPerformanceFrequency(LARGE_INTEGER *out);
void WINAPI InitializeCriticalSection(LPCRITICAL_SECTION cs);
BOOL WINAPI InitializeCriticalSectionAndSpinCount(LPCRITICAL_SECTION cs, DWORD spin);
void WINAPI EnterCriticalSection(LPCRITICAL_SECTION cs);
BOOL WINAPI TryEnterCriticalSection(LPCRITICAL_SECTION cs);
void WINAPI LeaveCriticalSection(LPCRITICAL_SECTION cs);
void WINAPI DeleteCriticalSection(LPCRITICAL_SECTION cs);
DWORD WINAPI TlsAlloc(void);
LPVOID WINAPI TlsGetValue(DWORD idx);
BOOL WINAPI TlsSetValue(DWORD idx, LPVOID val);
BOOL WINAPI TlsFree(DWORD idx);
HANDLE WINAPI CreateEventA(LPSECURITY_ATTRIBUTES sa, BOOL manual, BOOL init, LPCSTR name);
BOOL WINAPI SetEvent(HANDLE h);
BOOL WINAPI ResetEvent(HANDLE h);
HANDLE WINAPI CreateSemaphoreA(LPSECURITY_ATTRIBUTES sa, LONG init, LONG maxc, LPCSTR name);
BOOL WINAPI ReleaseSemaphore(HANDLE h, LONG rel, PLONG prev);
HANDLE WINAPI CreateMutexA(LPSECURITY_ATTRIBUTES sa, BOOL owner, LPCSTR name);
BOOL WINAPI ReleaseMutex(HANDLE h);
DWORD WINAPI WaitForSingleObject(HANDLE h, DWORD ms);
DWORD WINAPI WaitForSingleObjectEx(HANDLE h, DWORD ms, BOOL alertable);
DWORD WINAPI WaitForMultipleObjects(DWORD cnt, const HANDLE *handles, BOOL waitAll, DWORD ms);
BOOL WINAPI CloseHandle(HANDLE h);
LPVOID WINAPI VirtualAlloc(LPVOID addr, SIZE_T size, DWORD type, DWORD prot);
BOOL WINAPI VirtualFree(LPVOID addr, SIZE_T size, DWORD type);
BOOL WINAPI VirtualProtect(LPVOID addr, SIZE_T size, DWORD prot, PDWORD oldProt);
HLOCAL WINAPI LocalAlloc(UINT uFlags, SIZE_T uBytes);
HLOCAL WINAPI LocalFree(HLOCAL hMem);
HGLOBAL WINAPI GlobalAlloc(UINT uFlags, SIZE_T dwBytes);
HGLOBAL WINAPI GlobalFree(HGLOBAL hMem);
LPVOID WINAPI GlobalLock(HGLOBAL hMem);
BOOL WINAPI GlobalUnlock(HGLOBAL hMem);
HANDLE WINAPI GetProcessHeap(void);
LPVOID WINAPI HeapAlloc(HANDLE hHeap, DWORD dwFlags, SIZE_T dwBytes);
BOOL WINAPI HeapFree(HANDLE hHeap, DWORD dwFlags, LPVOID lpMem);
HANDLE WINAPI CreateFileA(LPCSTR name, DWORD access, DWORD share, LPSECURITY_ATTRIBUTES sa, DWORD disp, DWORD flags, HANDLE tmpl);
HANDLE WINAPI CreateFileW(LPCWSTR name, DWORD access, DWORD share, LPSECURITY_ATTRIBUTES sa, DWORD disp, DWORD flags, HANDLE tmpl);
BOOL WINAPI ReadFile(HANDLE h, LPVOID buf, DWORD n, LPDWORD got, LPOVERLAPPED ov);
BOOL WINAPI WriteFile(HANDLE h, LPCVOID buf, DWORD n, LPDWORD put, LPOVERLAPPED ov);
BOOL WINAPI DeleteFileA(LPCSTR name);
BOOL WINAPI CreateDirectoryA(LPCSTR path, LPSECURITY_ATTRIBUTES sa);
HANDLE WINAPI FindFirstFileA(LPCSTR pat, LPWIN32_FIND_DATAA data);
BOOL WINAPI FindNextFileA(HANDLE h, LPWIN32_FIND_DATAA data);
BOOL WINAPI FindClose(HANDLE h);
DWORD WINAPI GetCurrentDirectoryA(DWORD n, LPSTR buf);
DWORD WINAPI GetCurrentDirectoryW(DWORD n, LPWSTR buf);
HMODULE WINAPI LoadLibraryA(LPCSTR name);
void *WINAPI GetProcAddress(HMODULE mod, LPCSTR name);
BOOL WINAPI FreeLibrary(HMODULE mod);
void WINAPI OutputDebugStringA(LPCSTR s);
void WINAPI GetSystemInfo(LPSYSTEM_INFO si);
BOOL WINAPI GlobalMemoryStatusEx(LPMEMORYSTATUSEX ms);
HANDLE WINAPI CreateThread(LPSECURITY_ATTRIBUTES sa, SIZE_T stack, LPTHREAD_START_ROUTINE fn, LPVOID arg, DWORD flags, LPDWORD tid);
BOOL WINAPI SetThreadPriority(HANDLE h, int prio);
BOOL WINAPI TerminateThread(HANDLE h, DWORD code);
int WINAPI MultiByteToWideChar(UINT cp, DWORD flags, LPCSTR src, int slen, LPWSTR dst, int dlen);
int WINAPI WideCharToMultiByte(UINT cp, DWORD flags, LPCWSTR src, int slen, LPSTR dst, int dlen, LPCSTR defc, BOOL *used);
int WINAPI lstrlenA(LPCSTR s);
BOOL WINAPI PeekMessageA(LPMSG msg, HWND hwnd, UINT minf, UINT maxf, UINT rem);
BOOL WINAPI TranslateMessage(const MSG *msg);
LRESULT WINAPI DispatchMessageA(const MSG *msg);
int WINAPI ShowCursor(BOOL show);
BOOL WINAPI GetCursorPos(LPPOINT pt);
BOOL WINAPI SetCursorPos(int x, int y);
BOOL WINAPI ClipCursor(const RECT *r);
BOOL WINAPI GetClipCursor(LPRECT r);
HWND WINAPI SetFocus(HWND hwnd);
HWND WINAPI GetActiveWindow(void);
HWND WINAPI GetForegroundWindow(void);
BOOL WINAPI SetForegroundWindow(HWND hwnd);
BOOL WINAPI ShowWindow(HWND hwnd, int nCmdShow);
BOOL WINAPI SetWindowPos(HWND hwnd, HWND hAfter, int x, int y, int cx, int cy, UINT flags);
BOOL WINAPI SetWindowTextA(HWND hwnd, LPCSTR text);
HWND WINAPI FindWindowA(LPCSTR cls, LPCSTR title);
BOOL WINAPI IsIconic(HWND hwnd);
BOOL WINAPI GetClientRect(HWND hwnd, LPRECT r);
BOOL WINAPI GetWindowRect(HWND hwnd, LPRECT r);
BOOL WINAPI ClientToScreen(HWND hwnd, LPPOINT pt);
BOOL WINAPI SetRect(LPRECT r, int xL, int yT, int xR, int yB);
BOOL WINAPI AdjustWindowRect(LPRECT r, DWORD style, BOOL menu);
int WINAPI GetSystemMetrics(int idx);
void *WINAPI GetStockObject(int i);
void *WINAPI GetDC(HWND hwnd);
int WINAPI GetDeviceCaps(void *hdc, int idx);
int WINAPI MessageBoxA(HWND hwnd, LPCSTR text, LPCSTR cap, UINT type);
int WINAPI MessageBoxW(HWND hwnd, LPCWSTR text, LPCWSTR cap, UINT type);
short WINAPI GetAsyncKeyState(int vKey);
HMODULE WINAPI GetModuleHandleA(LPCSTR name);
HMODULE WINAPI GetModuleHandleW(LPCWSTR name);
DWORD WINAPI GetModuleFileNameA(HMODULE mod, LPSTR buf, DWORD sz);
DWORD WINAPI GetModuleFileNameW(HMODULE mod, LPWSTR buf, DWORD sz);
void WINAPI ExitProcess(UINT code);
void WINAPI ExitThread(DWORD code);
HANDLE WINAPI GetProcessHeap(void);
LPVOID WINAPI HeapAlloc(HANDLE h, DWORD flags, SIZE_T bytes);
BOOL WINAPI HeapFree(HANDLE h, DWORD flags, LPVOID mem);
DWORD WINAPI SleepEx(DWORD ms, BOOL alertable);
BOOL WINAPI SwitchToThread(void);
DWORD WINAPI ResumeThread(HANDLE h);
DWORD WINAPI SuspendThread(HANDLE h);
DWORD_PTR WINAPI SetThreadAffinityMask(HANDLE h, DWORD_PTR mask);
DWORD WINAPI GetFileAttributesA(LPCSTR path);
typedef int GET_FILEEX_INFO_LEVELS;
enum {
    GetFileExInfoStandard = 0,
    GetFileExMaxInfoLevel = 1
};
typedef struct _WIN32_FILE_ATTRIBUTE_DATA {
    DWORD dwFileAttributes;
    FILETIME ftCreationTime;
    FILETIME ftLastAccessTime;
    FILETIME ftLastWriteTime;
    DWORD nFileSizeHigh;
    DWORD nFileSizeLow;
} WIN32_FILE_ATTRIBUTE_DATA, *LPWIN32_FILE_ATTRIBUTE_DATA;
BOOL WINAPI GetFileAttributesExA(LPCSTR path, GET_FILEEX_INFO_LEVELS infoLevel, LPVOID outInfo);
BOOL WINAPI GetKeyboardLayoutNameA(LPSTR pwszKLID);
#ifndef ERROR_HANDLE_EOF
#define ERROR_HANDLE_EOF 38
#endif
#ifndef ERROR_IO_PENDING
#define ERROR_IO_PENDING 997
#endif
BOOL WINAPI GetOverlappedResult(HANDLE hFile, LPOVERLAPPED lpOverlapped, LPDWORD lpNumberOfBytesTransferred, BOOL bWait);
DWORD WINAPI GetFileSize(HANDLE h, LPDWORD high);
BOOL WINAPI GetFileSizeEx(HANDLE h, LARGE_INTEGER *sz);
DWORD WINAPI SetFilePointer(HANDLE h, LONG dist, LONG *high, DWORD method);
BOOL WINAPI SetFilePointerEx(HANDLE h, LARGE_INTEGER dist, LARGE_INTEGER *out, DWORD method);
BOOL WINAPI SetEndOfFile(HANDLE h);
BOOL WINAPI FlushFileBuffers(HANDLE h);
BOOL WINAPI CopyFileA(LPCSTR src, LPCSTR dst, BOOL failIfExists);
UINT WINAPI GetPrivateProfileIntA(LPCSTR app, LPCSTR key, int def, LPCSTR file);
DWORD WINAPI GetPrivateProfileStringA(LPCSTR app, LPCSTR key, LPCSTR def, LPSTR out, DWORD sz, LPCSTR file);
BOOL WINAPI WritePrivateProfileStringA(LPCSTR app, LPCSTR key, LPCSTR val, LPCSTR file);
BOOL WINAPI IsDebuggerPresent(void);
void WINAPI DebugBreak(void);
UINT WINAPI SetErrorMode(UINT mode);
LONG WINAPI RegOpenKeyExA(HKEY hKey, LPCSTR lpSubKey, DWORD ulOptions, REGSAM samDesired, PHKEY phkResult);
LONG WINAPI RegCreateKeyExA(HKEY hKey, LPCSTR lpSubKey, DWORD Reserved, LPSTR lpClass, DWORD dwOptions, REGSAM samDesired, LPSECURITY_ATTRIBUTES lpSecurityAttributes, PHKEY phkResult, LPDWORD lpdwDisposition);
LONG WINAPI RegQueryValueExA(HKEY hKey, LPCSTR lpValueName, LPDWORD lpReserved, LPDWORD lpType, LPBYTE lpData, LPDWORD lpcbData);
LONG WINAPI RegSetValueExA(HKEY hKey, LPCSTR lpValueName, DWORD Reserved, DWORD dwType, const BYTE *lpData, DWORD cbData);
LONG WINAPI RegCloseKey(HKEY hKey);
typedef enum tagCOINIT {
    COINIT_APARTMENTTHREADED = 0x2,
    COINIT_MULTITHREADED = 0x0,
    COINIT_DISABLE_OLE1DDE = 0x4,
    COINIT_SPEED_OVER_MEMORY = 0x8
} COINIT;
HRESULT WINAPI CoInitializeEx(LPVOID res, DWORD coinit);
void WINAPI CoUninitialize(void);
HRESULT WINAPI CoCreateInstance(REFCLSID rclsid, LPVOID outer, DWORD ctx, REFIID riid, LPVOID *ppv);
void WINAPI RaiseException(DWORD code, DWORD flags, DWORD argc, const ULONG_PTR *argv);
#ifdef __cplusplus
}
/* C++ forwarding overloads when f4_decomp passes opaque/local-struct pointers to Win32 APIs */
inline void InitializeCriticalSection(void *cs) { InitializeCriticalSection((LPCRITICAL_SECTION)cs); }
inline void EnterCriticalSection(void *cs) { EnterCriticalSection((LPCRITICAL_SECTION)cs); }
inline BOOL TryEnterCriticalSection(void *cs) { return TryEnterCriticalSection((LPCRITICAL_SECTION)cs); }
inline void LeaveCriticalSection(void *cs) { LeaveCriticalSection((LPCRITICAL_SECTION)cs); }
inline void DeleteCriticalSection(void *cs) { DeleteCriticalSection((LPCRITICAL_SECTION)cs); }
inline BOOL GetFileSizeEx(HANDLE h, void *sz) { return GetFileSizeEx(h, (LARGE_INTEGER *)sz); }
inline void GetSystemInfo(void *si) { GetSystemInfo((LPSYSTEM_INFO)si); }
/* WinNT fence / no-fence memory accessors */
template <class T> inline T ReadNoFence(const volatile T *p) { return *p; }
template <class T, class U> inline void WriteNoFence(volatile T *p, U v) { *p = (T)v; }
template <class T> inline T ReadAcquire(const volatile T *p) { return __atomic_load_n(p, __ATOMIC_ACQUIRE); }
template <class T, class U> inline void WriteRelease(volatile T *p, U v) { __atomic_store_n(p, (T)v, __ATOMIC_RELEASE); }
template <class T> inline T *ReadPointerNoFence(T *const volatile *p) { return *p; }
template <class T> inline void WritePointerNoFence(T *volatile *p, void *v) { *p = (T *)v; }
inline void WritePointerNoFence(void *volatile *p, void *v) { *p = v; }
template <class T> inline T *ReadPointerAcquire(T *const volatile *p) { return __atomic_load_n(p, __ATOMIC_ACQUIRE); }
template <class T> inline void WritePointerRelease(T *volatile *p, void *v) { __atomic_store_n(p, (T *)v, __ATOMIC_RELEASE); }
inline BOOL GlobalMemoryStatusEx(void *ms) { return GlobalMemoryStatusEx((LPMEMORYSTATUSEX)ms); }
inline BOOL QueryPerformanceCounter(void *out) { return QueryPerformanceCounter((LARGE_INTEGER *)out); }
inline BOOL QueryPerformanceFrequency(void *out) { return QueryPerformanceFrequency((LARGE_INTEGER *)out); }
template <class T> inline T InterlockedIncrement(volatile T *p) { return __atomic_add_fetch(p, (T)1, __ATOMIC_SEQ_CST); }
template <class T> inline T InterlockedDecrement(volatile T *p) { return __atomic_sub_fetch(p, (T)1, __ATOMIC_SEQ_CST); }
template <class T, class U> inline T InterlockedExchange(volatile T *p, U v) { return __atomic_exchange_n(p, (T)v, __ATOMIC_SEQ_CST); }
template <class T, class U> inline T InterlockedExchangeAdd(volatile T *p, U v) { return __atomic_fetch_add(p, (T)v, __ATOMIC_SEQ_CST); }
template <class T, class U> inline T *InterlockedExchangePointer(T *volatile *p, U v) { return __atomic_exchange_n(p, (T *)v, __ATOMIC_SEQ_CST); }
template <class T, class U, class V> inline T *InterlockedCompareExchangePointer(T *volatile *p, U exch, V comp) {
    T *expected = (T *)comp;
    __atomic_compare_exchange_n(p, &expected, (T *)exch, false, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
    return expected;
}
#ifndef _MM_HINT_T0
#define _MM_HINT_T0 1
#define _MM_HINT_T1 2
#define _MM_HINT_T2 3
#define _MM_HINT_NTA 0
#endif
#ifndef _F4_MM_PREFETCH_DEFINED
#define _F4_MM_PREFETCH_DEFINED 1
static inline void _mm_prefetch(const char *p, int i) { (void)i; __builtin_prefetch(p, 0, 3); }
#endif
static inline long long _abs64(long long v) { return v < 0 ? -v : v; }
template <class T, class U, class V> inline T InterlockedCompareExchange(volatile T *p, U exch, V comp) {
    T expected = (T)comp;
    __atomic_compare_exchange_n(p, &expected, (T)exch, false, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
    return expected;
}
#endif
