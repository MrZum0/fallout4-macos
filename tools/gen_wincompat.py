#!/usr/bin/env python3
"""Populates the MSVC-2012 LLP64 compatibility header suite in include/wincompat/
covering all 135 angle-bracket includes used across momusdigital/f4_decomp."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / 'include' / 'wincompat'

HEADERS = {
    'Windows.h': '#pragma once\n#include <windows.h>\n',
    'd3d11_1.h': '#pragma once\n#include <d3d11.h>\n',
    'dxgiformat.h': '#pragma once\n#include <d3d11.h>\n',
    'xmmintrin.h': '#pragma once\n#include <intrin.h>\n',
    'emmintrin.h': '#pragma once\n#include <intrin.h>\n',
    'pmmintrin.h': '#pragma once\n#include <intrin.h>\n',
    'tmmintrin.h': '#pragma once\n#include <intrin.h>\n',
    'smmintrin.h': '#pragma once\n#include <intrin.h>\n',
    'nmmintrin.h': '#pragma once\n#include <intrin.h>\n',
    'immintrin.h': '#pragma once\n#include <intrin.h>\n',
    'stdbool.h': '#pragma once\n#ifndef __cplusplus\n#define bool _Bool\n#define true 1\n#define false 0\n#endif\n',
    'stdarg.h': '#pragma once\ntypedef __builtin_va_list va_list;\n#define va_start(ap, param) __builtin_va_start(ap, param)\n#define va_end(ap) __builtin_va_end(ap)\n#define va_arg(ap, type) __builtin_va_arg(ap, type)\n#define va_copy(d, s) __builtin_va_copy(d, s)\n',
    'string.h': r'''#pragma once
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
void *memcpy(void *dst, const void *src, size_t n);
void *memmove(void *dst, const void *src, size_t n);
void *memset(void *dst, int c, size_t n);
int memcmp(const void *a, const void *b, size_t n);
const void *memchr(const void *s, int c, size_t n);
size_t strlen(const char *s);
size_t strnlen(const char *s, size_t maxn);
char *strcpy(char *dst, const char *src);
char *strncpy(char *dst, const char *src, size_t n);
char *strcat(char *dst, const char *src);
char *strncat(char *dst, const char *src, size_t n);
int strcmp(const char *a, const char *b);
int strncmp(const char *a, const char *b, size_t n);
int _stricmp(const char *a, const char *b);
int _strnicmp(const char *a, const char *b, size_t n);
int strcasecmp(const char *a, const char *b);
int strncasecmp(const char *a, const char *b, size_t n);
char *strchr(const char *s, int c);
char *strrchr(const char *s, int c);
char *strstr(const char *h, const char *n);
char *strpbrk(const char *s, const char *accept);
size_t strspn(const char *s, const char *accept);
size_t strcspn(const char *s, const char *reject);
char *strtok(char *s, const char *delim);
char *strtok_s(char *s, const char *delim, char **ctx);
char *_strdup(const char *s);
char *strdup(const char *s);
errno_t memcpy_s(void *dst, size_t dstsz, const void *src, size_t n);
errno_t memmove_s(void *dst, size_t dstsz, const void *src, size_t n);
errno_t strcpy_s(char *dst, size_t dstsz, const char *src);
errno_t strncpy_s(char *dst, size_t dstsz, const char *src, size_t n);
errno_t strcat_s(char *dst, size_t dstsz, const char *src);
errno_t _strlwr_s(char *s, size_t sz);
errno_t _strupr_s(char *s, size_t sz);
#ifdef __cplusplus
}
#endif
''',
    'strings.h': '#pragma once\n#include <string.h>\n',
    'stdlib.h': r'''#pragma once
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
void *malloc(size_t n);
void *calloc(size_t cnt, size_t sz);
void *realloc(void *p, size_t n);
void free(void *p);
void *_aligned_malloc(size_t sz, size_t align);
void _aligned_free(void *p);
int atoi(const char *s);
long atol(const char *s);
long long _atoi64(const char *s);
double atof(const char *s);
long strtol(const char *s, char **end, int base);
unsigned long strtoul(const char *s, char **end, int base);
long long strtoll(const char *s, char **end, int base);
unsigned long long strtoull(const char *s, char **end, int base);
unsigned long long _strtoui64(const char *s, char **end, int base);
long long _strtoi64(const char *s, char **end, int base);
double strtod(const char *s, char **end);
float strtof(const char *s, char **end);
int abs(int x);
long labs(long x);
long long llabs(long long x);
void qsort(void *base, size_t nmemb, size_t size, int (*cmp)(const void*, const void*));
void *bsearch(const void *key, const void *base, size_t nmemb, size_t size, int (*cmp)(const void*, const void*));
int rand(void);
void srand(unsigned int seed);
void abort(void);
void exit(int code);
void _exit(int code);
int atexit(void (*fn)(void));
char *getenv(const char *name);
errno_t _splitpath_s(const char *path, char *drv, size_t dsz, char *dir, size_t dirsz, char *fname, size_t fsz, char *ext, size_t esz);
#ifdef __cplusplus
}
#endif
''',
    'stdio.h': r'''#pragma once
#include <stddef.h>
#include <stdarg.h>
typedef struct _iobuf FILE;
#define EOF (-1)
#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2
#ifdef __cplusplus
extern "C" {
#endif
FILE *fopen(const char *path, const char *mode);
errno_t fopen_s(FILE **fp, const char *path, const char *mode);
int fclose(FILE *f);
size_t fread(void *ptr, size_t sz, size_t cnt, FILE *f);
size_t fwrite(const void *ptr, size_t sz, size_t cnt, FILE *f);
int fseek(FILE *f, long off, int whence);
long ftell(FILE *f);
int _fseeki64(FILE *f, long long off, int whence);
long long _ftelli64(FILE *f);
int fflush(FILE *f);
int feof(FILE *f);
int ferror(FILE *f);
int fgetc(FILE *f);
char *fgets(char *s, int n, FILE *f);
int fputs(const char *s, FILE *f);
int printf(const char *fmt, ...);
int fprintf(FILE *f, const char *fmt, ...);
int sprintf(char *buf, const char *fmt, ...);
int snprintf(char *buf, size_t sz, const char *fmt, ...);
int _snprintf(char *buf, size_t sz, const char *fmt, ...);
int sprintf_s(char *buf, size_t sz, const char *fmt, ...);
int _snprintf_s(char *buf, size_t sz, size_t cnt, const char *fmt, ...);
int vsprintf(char *buf, const char *fmt, va_list ap);
int vsnprintf(char *buf, size_t sz, const char *fmt, va_list ap);
int _vsnprintf(char *buf, size_t sz, const char *fmt, va_list ap);
int vsprintf_s(char *buf, size_t sz, const char *fmt, va_list ap);
int _vsnprintf_s(char *buf, size_t sz, size_t cnt, const char *fmt, va_list ap);
int sscanf(const char *s, const char *fmt, ...);
int sscanf_s(const char *s, const char *fmt, ...);
int remove(const char *path);
int rename(const char *oldp, const char *newp);
#ifdef __cplusplus
}
#endif
''',
    'math.h': r'''#pragma once
#define HUGE_VAL (__builtin_huge_val())
#define INFINITY (__builtin_inff())
#define NAN (__builtin_nanf(""))
#ifdef __cplusplus
extern "C" {
#endif
double sin(double x); double cos(double x); double tan(double x);
double asin(double x); double acos(double x); double atan(double x); double atan2(double y, double x);
double sinh(double x); double cosh(double x); double tanh(double x);
double exp(double x); double log(double x); double log10(double x); double log2(double x);
double pow(double x, double y); double sqrt(double x);
double ceil(double x); double floor(double x); double fabs(double x); double fmod(double x, double y);
double ldexp(double x, int exp); double frexp(double x, int *exp); double modf(double x, double *iptr);
float sinf(float x); float cosf(float x); float tanf(float x);
float asinf(float x); float acosf(float x); float atanf(float x); float atan2f(float y, float x);
float expf(float x); float logf(float x); float log10f(float x); float powf(float x, float y);
float sqrtf(float x); float ceilf(float x); float floorf(float x); float fabsf(float x); float fmodf(float x, float y);
long lrintf(float x);
int _isnan(double x); int _finite(double x); int _fpclass(double x);
#ifdef __cplusplus
}
#endif
''',
    'float.h': r'''#pragma once
#define FLT_RADIX 2
#define FLT_MANT_DIG 24
#define DBL_MANT_DIG 53
#define FLT_DIG 6
#define DBL_DIG 15
#define FLT_EPSILON 1.192092896e-07F
#define DBL_EPSILON 2.2204460492503131e-016
#define FLT_MIN 1.175494351e-38F
#define FLT_MAX 3.402823466e+38F
#define DBL_MIN 2.2250738585072014e-308
#define DBL_MAX 1.7976931348623158e+308
#ifdef __cplusplus
extern "C" {
#endif
int _isnan(double x);
int _finite(double x);
unsigned int _controlfp(unsigned int newv, unsigned int mask);
#ifdef __cplusplus
}
#endif
''',
    'limits.h': r'''#pragma once
#define CHAR_BIT 8
#define SCHAR_MIN (-128)
#define SCHAR_MAX 127
#define UCHAR_MAX 0xff
#define CHAR_MIN SCHAR_MIN
#define CHAR_MAX SCHAR_MAX
#define SHRT_MIN (-32768)
#define SHRT_MAX 32767
#define USHRT_MAX 0xffff
#define INT_MIN (-2147483647 - 1)
#define INT_MAX 2147483647
#define UINT_MAX 0xffffffffU
#define LONG_MIN (-2147483647L - 1)
#define LONG_MAX 2147483647L
#define ULONG_MAX 0xffffffffUL
#define LLONG_MIN (-9223372036854775807LL - 1)
#define LLONG_MAX 9223372036854775807LL
#define ULLONG_MAX 0xffffffffffffffffULL
''',
    'ctype.h': r'''#pragma once
#ifdef __cplusplus
extern "C" {
#endif
int isalpha(int c); int isdigit(int c); int isalnum(int c); int isspace(int c);
int isupper(int c); int islower(int c); int isxdigit(int c); int isprint(int c);
int ispunct(int c); int iscntrl(int c); int toupper(int c); int tolower(int c);
#ifdef __cplusplus
}
#endif
''',
    'wchar.h': r'''#pragma once
#include <stddef.h>
#include <stdint.h>
#ifndef __cplusplus
typedef unsigned short wchar_t;
#endif
typedef uint16_t wint_t;
#define WEOF ((wint_t)0xFFFF)
#ifdef __cplusplus
extern "C" {
#endif
size_t wcslen(const wchar_t *s);
wchar_t *wcscpy(wchar_t *d, const wchar_t *s);
wchar_t *wcsncpy(wchar_t *d, const wchar_t *s, size_t n);
int wcscmp(const wchar_t *a, const wchar_t *b);
int wcsncmp(const wchar_t *a, const wchar_t *b, size_t n);
int _wcsicmp(const wchar_t *a, const wchar_t *b);
wchar_t *wcschr(const wchar_t *s, wchar_t c);
wchar_t *wcsrchr(const wchar_t *s, wchar_t c);
wchar_t *wcsstr(const wchar_t *h, const wchar_t *n);
errno_t wcscpy_s(wchar_t *d, size_t dsz, const wchar_t *s);
errno_t wcsncpy_s(wchar_t *d, size_t dsz, const wchar_t *s, size_t n);
errno_t wcscat_s(wchar_t *d, size_t dsz, const wchar_t *s);
#ifdef __cplusplus
}
#endif
''',
    'wctype.h': '#pragma once\n#include <wchar.h>\nextern "C" { int iswspace(wint_t); int iswalnum(wint_t); wint_t towlower(wint_t); wint_t towupper(wint_t); }\n',
    'assert.h': '#pragma once\n#include <wchar.h>\n#ifdef __cplusplus\nextern "C" { void _wassert(const wchar_t*, const wchar_t*, unsigned); }\n#endif\n#ifdef NDEBUG\n#define assert(e) ((void)0)\n#else\n#define assert(e) ((e) ? (void)0 : _wassert(L#e, L"" __FILE__, __LINE__))\n#endif\n',
    'errno.h': '#pragma once\n#define ENOENT 2\n#define EINTR 4\n#define EIO 5\n#define EBADF 9\n#define ENOMEM 12\n#define EACCES 13\n#define EEXIST 17\n#define EINVAL 22\n#define ERANGE 34\n#ifdef __cplusplus\nextern "C" { int *_errno(void); }\n#define errno (*_errno())\n#endif\n',
    'time.h': '#pragma once\n#include <stddef.h>\nstruct tm { int tm_sec,tm_min,tm_hour,tm_mday,tm_mon,tm_year,tm_wday,tm_yday,tm_isdst; };\ntypedef long clock_t;\n#define CLOCKS_PER_SEC 1000\n#ifdef __cplusplus\nextern "C" { time_t _time64(time_t*); clock_t clock(void); struct tm *_localtime64(const time_t*); size_t strftime(char*,size_t,const char*,const struct tm*); }\n#endif\n',
    'setjmp.h': '#pragma once\n#include <stdint.h>\ntypedef uint64_t jmp_buf[32];\n#ifdef __cplusplus\nextern "C" { int _setjmp(jmp_buf); void longjmp(jmp_buf, int); }\n#endif\n#define setjmp(b) _setjmp(b)\n',
    'inttypes.h': '#pragma once\n#include <stdint.h>\n#define PRId64 "lld"\n#define PRIu64 "llu"\n#define PRIx64 "llx"\n#define PRIX64 "llX"\n',
    'malloc.h': '#pragma once\n#include <stdlib.h>\n#define _alloca(n) __builtin_alloca(n)\n#define alloca(n) __builtin_alloca(n)\n',
    'io.h': '#pragma once\n#include <stddef.h>\n#ifdef __cplusplus\nextern "C" { int _access(const char*, int); int _open(const char*, int, ...); int _close(int); int _read(int, void*, unsigned); int _write(int, const void*, unsigned); }\n#endif\n',
    'process.h': '#pragma once\n#include <stdint.h>\n#ifdef __cplusplus\nextern "C" { uintptr_t _beginthreadex(void*, unsigned, unsigned(__stdcall*)(void*), void*, unsigned, unsigned*); void _endthreadex(unsigned); int _getpid(void); }\n#endif\n',
    'locale.h': '#pragma once\n#define LC_ALL 0\n#define LC_COLLATE 1\n#define LC_CTYPE 2\n#define LC_NUMERIC 4\n#ifdef __cplusplus\nextern "C" { char *setlocale(int, const char*); }\n#endif\n',
    'dos.h': '#pragma once\n',
    'unistd.h': '#pragma once\n#include <io.h>\n',
    'unixio.h': '#pragma once\n#include <io.h>\n',
    'fp.h': '#pragma once\n#include <math.h>\n',
    'm68881.h': '#pragma once\n',
    'expat_config.h': '#pragma once\n#define BYTEORDER 1234\n#define HAVE_MEMMOVE 1\n#define XML_NS 1\n#define XML_DTD 1\n',
    'sys/types.h': '#pragma once\n#include <stddef.h>\ntypedef long off_t;\ntypedef unsigned short mode_t;\n',
    'sys/stat.h': '#pragma once\n#include <sys/types.h>\nstruct _stat64 { unsigned st_dev; unsigned short st_ino, st_mode; short st_nlink, st_uid, st_gid; unsigned st_rdev; long long st_size; long long st_atime, st_mtime, st_ctime; };\nstruct stat { unsigned st_dev; unsigned short st_ino, st_mode; short st_nlink, st_uid, st_gid; unsigned st_rdev; long st_size; long long st_atime, st_mtime, st_ctime; };\n#ifdef __cplusplus\nextern "C" { int _stat64(const char*, struct _stat64*); int stat(const char*, struct stat*); }\n#endif\n',
    'excpt.h': '#pragma once\n#define EXCEPTION_EXECUTE_HANDLER 1\n#define EXCEPTION_CONTINUE_SEARCH 0\n#define EXCEPTION_CONTINUE_EXECUTION (-1)\n',
    'pshpack1.h': '#pragma pack(push, 1)\n',
    'pshpack4.h': '#pragma pack(push, 4)\n',
    'poppack.h': '#pragma pack(pop)\n',
    'yvals.h': '#pragma once\n#define _STD_BEGIN namespace std {\n#define _STD_END }\n#define _STD ::std::\n',
    'new.h': '#pragma once\n#include <new>\n',
    'comdef.h': '#pragma once\n#include <windows.h>\n',
    'wincodec.h': '#pragma once\n#include <windows.h>\n',
    'hidsdi.h': '#pragma once\n#include <windows.h>\ntypedef struct _HIDD_ATTRIBUTES { ULONG Size; USHORT VendorID, ProductID, VersionNumber; } HIDD_ATTRIBUTES;\n',
    'winsock2.h': r'''#pragma once
#include <windows.h>
typedef UINT_PTR SOCKET;
#define INVALID_SOCKET ((SOCKET)(~0))
#define SOCKET_ERROR (-1)
struct sockaddr { USHORT sa_family; CHAR sa_data[14]; };
struct in_addr { union { struct { UCHAR s_b1,s_b2,s_b3,s_b4; } S_un_b; ULONG S_addr; } S_un; };
struct sockaddr_in { SHORT sin_family; USHORT sin_port; struct in_addr sin_addr; CHAR sin_zero[8]; };
typedef struct WSAData { WORD wVersion, wHighVersion; char szDescription[257]; char szSystemStatus[129]; unsigned short iMaxSockets, iMaxUdpDg; char *lpVendorInfo; } WSADATA, *LPWSADATA;
#ifdef __cplusplus
extern "C" {
#endif
__declspec(dllimport) int WINAPI WSAStartup(WORD ver, LPWSADATA data);
__declspec(dllimport) int WINAPI WSACleanup(void);
__declspec(dllimport) int WINAPI WSAGetLastError(void);
__declspec(dllimport) SOCKET WINAPI socket(int af, int type, int proto);
__declspec(dllimport) int WINAPI closesocket(SOCKET s);
__declspec(dllimport) int WINAPI connect(SOCKET s, const struct sockaddr *name, int namelen);
__declspec(dllimport) int WINAPI send(SOCKET s, const char *buf, int len, int flags);
__declspec(dllimport) int WINAPI recv(SOCKET s, char *buf, int len, int flags);
__declspec(dllimport) int WINAPI sendto(SOCKET s, const char *buf, int len, int flags, const struct sockaddr *to, int tolen);
__declspec(dllimport) int WINAPI recvfrom(SOCKET s, char *buf, int len, int flags, struct sockaddr *from, int *fromlen);
__declspec(dllimport) USHORT WINAPI htons(USHORT h);
__declspec(dllimport) ULONG WINAPI inet_addr(const char *cp);
__declspec(dllimport) char *WINAPI inet_ntoa(struct in_addr in);
__declspec(dllimport) int WINAPI ioctlsocket(SOCKET s, LONG cmd, ULONG *argp);
#ifdef __cplusplus
}
#endif
''',
    'ws2tcpip.h': '#pragma once\n#include <winsock2.h>\nstruct addrinfoW { int ai_flags, ai_family, ai_socktype, ai_protocol; size_t ai_addrlen; PWSTR ai_canonname; struct sockaddr *ai_addr; struct addrinfoW *ai_next; };\n',
    'winhttp.h': r'''#pragma once
#include <windows.h>
typedef LPVOID HINTERNET;
#ifdef __cplusplus
extern "C" {
#endif
__declspec(dllimport) HINTERNET WINAPI WinHttpOpen(LPCWSTR agent, DWORD access, LPCWSTR proxy, LPCWSTR bypass, DWORD flags);
__declspec(dllimport) HINTERNET WINAPI WinHttpConnect(HINTERNET sess, LPCWSTR server, WORD port, DWORD res);
__declspec(dllimport) HINTERNET WINAPI WinHttpOpenRequest(HINTERNET conn, LPCWSTR verb, LPCWSTR obj, LPCWSTR ver, LPCWSTR ref, LPCWSTR *accept, DWORD flags);
__declspec(dllimport) BOOL WINAPI WinHttpSendRequest(HINTERNET req, LPCWSTR hdrs, DWORD hlen, LPVOID opt, DWORD olen, DWORD total, DWORD_PTR ctx);
__declspec(dllimport) BOOL WINAPI WinHttpReceiveResponse(HINTERNET req, LPVOID res);
__declspec(dllimport) BOOL WINAPI WinHttpQueryDataAvailable(HINTERNET req, LPDWORD avail);
__declspec(dllimport) BOOL WINAPI WinHttpReadData(HINTERNET req, LPVOID buf, DWORD toRead, LPDWORD read);
__declspec(dllimport) BOOL WINAPI WinHttpWriteData(HINTERNET req, LPCVOID buf, DWORD toWrite, LPDWORD written);
__declspec(dllimport) BOOL WINAPI WinHttpCloseHandle(HINTERNET h);
__declspec(dllimport) BOOL WINAPI WinHttpSetOption(HINTERNET h, DWORD opt, LPVOID buf, DWORD len);
__declspec(dllimport) BOOL WINAPI WinHttpSetTimeouts(HINTERNET h, int res, int conn, int send, int recv);
__declspec(dllimport) BOOL WINAPI WinHttpAddRequestHeaders(HINTERNET req, LPCWSTR hdrs, DWORD len, DWORD mods);
__declspec(dllimport) BOOL WINAPI WinHttpQueryHeaders(HINTERNET req, DWORD level, LPCWSTR name, LPVOID buf, LPDWORD blen, LPDWORD idx);
#ifdef __cplusplus
}
#endif
''',
    'xaudio2.h': r'''#pragma once
#include <windows.h>
typedef struct tWAVEFORMATEX { WORD wFormatTag, nChannels; DWORD nSamplesPerSec, nAvgBytesPerSec; WORD nBlockAlign, wBitsPerSample, cbSize; } WAVEFORMATEX;
typedef struct XAUDIO2_BUFFER { UINT Flags, AudioBytes; const BYTE *pAudioData; UINT PlayBegin, PlayLength, LoopBegin, LoopLength, LoopCount; void *pContext; } XAUDIO2_BUFFER;
typedef struct XAUDIO2_VOICE_STATE { void *pCurrentBufferContext; UINT BuffersQueued; UINT64 SamplesPlayed; } XAUDIO2_VOICE_STATE;
typedef struct IXAudio2 IXAudio2;
typedef struct IXAudio2Voice IXAudio2Voice;
typedef struct IXAudio2SourceVoice IXAudio2SourceVoice;
typedef struct IXAudio2MasteringVoice IXAudio2MasteringVoice;
typedef struct IXAudio2SubmixVoice IXAudio2SubmixVoice;
''',
    'xaudio2fx.h': '#pragma once\n#include <xaudio2.h>\n',
    'xapobase.h': '#pragma once\n#include <xaudio2.h>\n',
    'x3daudio.h': r'''#pragma once
#include <windows.h>
typedef BYTE X3DAUDIO_HANDLE[20];
typedef struct X3DAUDIO_VECTOR { FLOAT x, y, z; } X3DAUDIO_VECTOR;
typedef struct X3DAUDIO_LISTENER { X3DAUDIO_VECTOR OrientFront, OrientTop, Position, Velocity; void *pCone; } X3DAUDIO_LISTENER;
typedef struct X3DAUDIO_EMITTER { void *pCone; X3DAUDIO_VECTOR OrientFront, OrientTop, Position, Velocity; FLOAT InnerRadius, InnerRadiusAngle; UINT ChannelCount; FLOAT ChannelRadius; FLOAT *pChannelAzimuths; void *pVolumeCurve, *pLFECurve, *pLPFDirectCurve, *pLPFReverbCurve, *pReverbCurve; FLOAT CurveDistanceScaler, DopplerScaler; } X3DAUDIO_EMITTER;
typedef struct X3DAUDIO_DSP_SETTINGS { FLOAT *pMatrixCoefficients; FLOAT *pDelayTimes; UINT SrcChannelCount, DstChannelCount; FLOAT LPFDirectCoefficient, LPFReverbCoefficient, ReverbLevel, DopplerFactor, EmitterToListenerAngle, EmitterToListenerDistance, EmitterVelocityComponent, ListenerVelocityComponent; } X3DAUDIO_DSP_SETTINGS;
#ifdef __cplusplus
extern "C" {
__declspec(dllimport) HRESULT WINAPI X3DAudioInitialize(UINT SpeakerChannelMask, FLOAT SpeedOfSound, X3DAUDIO_HANDLE Instance);
__declspec(dllimport) void WINAPI X3DAudioCalculate(const X3DAUDIO_HANDLE Instance, const X3DAUDIO_LISTENER *pListener, const X3DAUDIO_EMITTER *pEmitter, UINT Flags, X3DAUDIO_DSP_SETTINGS *pDSPSettings);
}
#endif
''',
    'DirectXMath.h': r'''#pragma once
#include <intrin.h>
#include <math.h>
namespace DirectX {
typedef __m128 XMVECTOR;
typedef const XMVECTOR FXMVECTOR;
typedef const XMVECTOR GXMVECTOR;
typedef const XMVECTOR HXMVECTOR;
typedef const XMVECTOR &CXMVECTOR;
struct XMFLOAT2 { float x, y; };
struct XMFLOAT3 { float x, y, z; };
struct XMFLOAT4 { float x, y, z, w; };
struct XMFLOAT3X4 { float m[3][4]; };
struct XMFLOAT4X4 { float m[4][4]; };
struct XMMATRIX { XMVECTOR r[4]; };
typedef XMMATRIX FXMMATRIX;
typedef const XMMATRIX &CXMMATRIX;
static inline XMVECTOR XMVectorZero() { return _mm_setzero_ps(); }
static inline XMVECTOR XMVectorSet(float x, float y, float z, float w) { return _mm_setr_ps(x, y, z, w); }
static inline XMVECTOR XMVectorReplicate(float v) { return _mm_set1_ps(v); }
static inline XMVECTOR XMVectorAdd(FXMVECTOR a, FXMVECTOR b) { return _mm_add_ps(a, b); }
static inline XMVECTOR XMVectorSubtract(FXMVECTOR a, FXMVECTOR b) { return _mm_sub_ps(a, b); }
static inline XMVECTOR XMVectorMultiply(FXMVECTOR a, FXMVECTOR b) { return _mm_mul_ps(a, b); }
static inline XMVECTOR XMVectorMultiplyAdd(FXMVECTOR a, FXMVECTOR b, FXMVECTOR c) { return _mm_add_ps(_mm_mul_ps(a, b), c); }
static inline XMVECTOR XMVectorScale(FXMVECTOR v, float s) { return _mm_mul_ps(v, _mm_set1_ps(s)); }
static inline XMVECTOR XMVector3Dot(FXMVECTOR a, FXMVECTOR b) {
    XMVECTOR m = _mm_mul_ps(a, b);
    float d = m.m128_f32[0] + m.m128_f32[1] + m.m128_f32[2];
    return _mm_set1_ps(d);
}
static inline XMVECTOR XMVector4Dot(FXMVECTOR a, FXMVECTOR b) {
    XMVECTOR m = _mm_mul_ps(a, b);
    float d = m.m128_f32[0] + m.m128_f32[1] + m.m128_f32[2] + m.m128_f32[3];
    return _mm_set1_ps(d);
}
static inline XMVECTOR XMVector3Cross(FXMVECTOR a, FXMVECTOR b) {
    return _mm_setr_ps(a.m128_f32[1]*b.m128_f32[2]-a.m128_f32[2]*b.m128_f32[1], a.m128_f32[2]*b.m128_f32[0]-a.m128_f32[0]*b.m128_f32[2], a.m128_f32[0]*b.m128_f32[1]-a.m128_f32[1]*b.m128_f32[0], 0.0f);
}
static inline XMVECTOR XMVector3Normalize(FXMVECTOR v) {
    float len = sqrtf(v.m128_f32[0]*v.m128_f32[0] + v.m128_f32[1]*v.m128_f32[1] + v.m128_f32[2]*v.m128_f32[2]);
    return len > 0.0f ? _mm_div_ps(v, _mm_set1_ps(len)) : _mm_setzero_ps();
}
static inline XMVECTOR XMLoadFloat3(const XMFLOAT3 *p) { return _mm_setr_ps(p->x, p->y, p->z, 0.0f); }
static inline XMVECTOR XMLoadFloat4(const XMFLOAT4 *p) { return _mm_loadu_ps(&p->x); }
static inline void XMStoreFloat3(XMFLOAT3 *p, FXMVECTOR v) { p->x = v.m128_f32[0]; p->y = v.m128_f32[1]; p->z = v.m128_f32[2]; }
static inline void XMStoreFloat4(XMFLOAT4 *p, FXMVECTOR v) { _mm_storeu_ps(&p->x, v); }
static inline float XMVectorGetX(FXMVECTOR v) { return v.m128_f32[0]; }
static inline float XMVectorGetY(FXMVECTOR v) { return v.m128_f32[1]; }
static inline float XMVectorGetZ(FXMVECTOR v) { return v.m128_f32[2]; }
static inline float XMVectorGetW(FXMVECTOR v) { return v.m128_f32[3]; }
}
''',
    'DirectXPackedVector.h': '#pragma once\n#include <DirectXMath.h>\nnamespace DirectX { namespace PackedVector { typedef uint16_t HALF; struct XMHALF2 { HALF x, y; }; struct XMHALF4 { HALF x, y, z, w; }; } }\n',
    'cpptl/config.h': '#pragma once\n#define CPPTL_API\n',
    'cpptl/cpptl_autolink.h': '#pragma once\n',
    'cpptl/forwards.h': '#pragma once\nnamespace CppTL { template <class K, class V> class SmallMap; }\n',
    'cpptl/smallmap.h': '#pragma once\n#include <cpptl/config.h>\n#include <cpptl/forwards.h>\nnamespace CppTL { template <class K, class V> class SmallMap { public: void *data_; unsigned size_; unsigned cap_; }; }\n',
    'thr/xtimec.h': '#pragma once\n#include <stdint.h>\nstruct xtime { long long sec; long nsec; };\nextern "C" { long long _Xtime_get_ticks(void); }\n',
    # C++ standard headers (MSVC-ABI clean stand-ins)
    'cstdint': '#pragma once\n#include <stdint.h>\nnamespace std { using ::int8_t; using ::int16_t; using ::int32_t; using ::int64_t; using ::uint8_t; using ::uint16_t; using ::uint32_t; using ::uint64_t; using ::intptr_t; using ::uintptr_t; }\n',
    'cstddef': '#pragma once\n#include <stddef.h>\nnamespace std { using ::size_t; using ::ptrdiff_t; typedef decltype(nullptr) nullptr_t; }\n',
    'cstring': '#pragma once\n#include <string.h>\nnamespace std { using ::memcpy; using ::memmove; using ::memset; using ::memcmp; using ::strlen; using ::strcmp; using ::strncmp; using ::strcpy; using ::strncpy; using ::strchr; using ::strrchr; using ::strstr; }\n',
    'cstdlib': '#pragma once\n#include <stdlib.h>\nnamespace std { using ::malloc; using ::calloc; using ::realloc; using ::free; using ::abort; using ::exit; using ::abs; using ::qsort; using ::bsearch; using ::atoi; using ::atof; using ::strtol; using ::strtoul; using ::strtod; }\n',
    'cstdio': '#pragma once\n#include <stdio.h>\nnamespace std { using ::FILE; using ::fopen; using ::fclose; using ::fread; using ::fwrite; using ::fseek; using ::ftell; using ::printf; using ::fprintf; using ::sprintf; using ::snprintf; using ::sscanf; }\n',
    'cmath': '#pragma once\n#include <math.h>\nnamespace std { using ::sin; using ::cos; using ::tan; using ::asin; using ::acos; using ::atan; using ::atan2; using ::exp; using ::log; using ::log10; using ::pow; using ::sqrt; using ::ceil; using ::floor; using ::fabs; using ::fmod; using ::sinf; using ::cosf; using ::tanf; using ::sqrtf; using ::fabsf; using ::floorf; using ::ceilf; using ::powf; using ::atan2f; inline float abs(float x){return fabsf(x);} inline double abs(double x){return fabs(x);} }\n',
    'cfloat': '#pragma once\n#include <float.h>\n',
    'cctype': '#pragma once\n#include <ctype.h>\n',
    'climits': '#pragma once\n#include <limits.h>\n',
    'cassert': '#pragma once\n#include <assert.h>\n',
    'cstdarg': '#pragma once\n#include <stdarg.h>\nnamespace std { using ::va_list; }\n',
    'new': r'''#pragma once
#include <stddef.h>
namespace std { struct nothrow_t {}; extern const nothrow_t nothrow; }
void *operator new(size_t sz);
void *operator new[](size_t sz);
void operator delete(void *p) noexcept;
void operator delete[](void *p) noexcept;
inline void *operator new(size_t, void *p) noexcept { return p; }
inline void *operator new[](size_t, void *p) noexcept { return p; }
inline void operator delete(void *, void *) noexcept {}
inline void operator delete[](void *, void *) noexcept {}
''',
    'type_traits': r'''#pragma once
#include <cstddef>
namespace std {
template <class T, T v> struct integral_constant { static constexpr T value = v; typedef T value_type; typedef integral_constant type; };
typedef integral_constant<bool, true> true_type;
typedef integral_constant<bool, false> false_type;
template <bool B, class T = void> struct enable_if {};
template <class T> struct enable_if<true, T> { typedef T type; };
template <bool B, class T, class F> struct conditional { typedef T type; };
template <class T, class F> struct conditional<false, T, F> { typedef F type; };
template <class T> struct remove_const { typedef T type; };
template <class T> struct remove_const<const T> { typedef T type; };
template <class T> struct remove_volatile { typedef T type; };
template <class T> struct remove_volatile<volatile T> { typedef T type; };
template <class T> struct remove_cv { typedef typename remove_volatile<typename remove_const<T>::type>::type type; };
template <class T> struct remove_reference { typedef T type; };
template <class T> struct remove_reference<T&> { typedef T type; };
template <class T> struct remove_reference<T&&> { typedef T type; };
template <class T, class U> struct is_same : false_type {};
template <class T> struct is_same<T, T> : true_type {};
template <class T> struct is_pointer : false_type {};
template <class T> struct is_pointer<T*> : true_type {};
template <class T> struct is_integral : false_type {};
template <> struct is_integral<bool> : true_type {};
template <> struct is_integral<char> : true_type {};
template <> struct is_integral<signed char> : true_type {};
template <> struct is_integral<unsigned char> : true_type {};
template <> struct is_integral<short> : true_type {};
template <> struct is_integral<unsigned short> : true_type {};
template <> struct is_integral<int> : true_type {};
template <> struct is_integral<unsigned int> : true_type {};
template <> struct is_integral<long> : true_type {};
template <> struct is_integral<unsigned long> : true_type {};
template <> struct is_integral<long long> : true_type {};
template <> struct is_integral<unsigned long long> : true_type {};
template <class T> struct is_floating_point : false_type {};
template <> struct is_floating_point<float> : true_type {};
template <> struct is_floating_point<double> : true_type {};
template <class T> struct is_arithmetic : integral_constant<bool, is_integral<T>::value || is_floating_point<T>::value> {};
template <size_t Len, size_t Align = 8> struct aligned_storage { struct type { alignas(Align) unsigned char data[Len]; }; };
}
''',
    'utility': r'''#pragma once
#include <type_traits>
namespace std {
template <class T> constexpr typename remove_reference<T>::type&& move(T&& t) noexcept { return static_cast<typename remove_reference<T>::type&&>(t); }
template <class T> constexpr T&& forward(typename remove_reference<T>::type& t) noexcept { return static_cast<T&&>(t); }
template <class T> void swap(T& a, T& b) { T tmp = move(a); a = move(b); b = move(tmp); }
template <class T1, class T2> struct pair {
    typedef T1 first_type; typedef T2 second_type;
    T1 first; T2 second;
    pair() : first(), second() {}
    pair(const T1& a, const T2& b) : first(a), second(b) {}
};
template <class T1, class T2> pair<T1, T2> make_pair(T1 a, T2 b) { return pair<T1, T2>(a, b); }
}
''',
    'exception': r'''#pragma once
namespace std {
class exception {
    const char *_msg;
    bool _free;
public:
    exception() noexcept : _msg(0), _free(false) {}
    explicit exception(const char *m) noexcept : _msg(m), _free(false) {}
    virtual ~exception() noexcept {}
    virtual const char *what() const noexcept { return _msg ? _msg : "exception"; }
};
class bad_alloc : public exception { public: bad_alloc() noexcept : exception("bad allocation") {} };
void _Xbad_alloc();
void _Xlength_error(const char *);
void _Xout_of_range(const char *);
void _Xbad_function_call();
}
''',
    'stdexcept': '#pragma once\n#include <exception>\nnamespace std { class runtime_error : public exception { public: explicit runtime_error(const char *m) : exception(m) {} }; class logic_error : public exception { public: explicit logic_error(const char *m) : exception(m) {} }; class out_of_range : public logic_error { public: explicit out_of_range(const char *m) : logic_error(m) {} }; class length_error : public logic_error { public: explicit length_error(const char *m) : logic_error(m) {} }; }\n',
    'system_error': '#pragma once\n#include <stdexcept>\nnamespace std { class error_code { public: int val_; const void *cat_; }; class system_error : public runtime_error { public: explicit system_error(const char *m) : runtime_error(m) {} }; }\n',
    'typeinfo': '#pragma once\n#include <exception>\nclass type_info { void *_m_data; char _m_d_name[1]; public: virtual ~type_info(); const char *name() const; bool operator==(const type_info& o) const; };\nnamespace std { using ::type_info; }\n',
    'atomic': r'''#pragma once
#include <stdint.h>
namespace std {
enum memory_order { memory_order_relaxed, memory_order_consume, memory_order_acquire, memory_order_release, memory_order_acq_rel, memory_order_seq_cst };
template <class T> struct atomic {
    volatile T _val;
    atomic() noexcept : _val() {}
    atomic(T v) noexcept : _val(v) {}
    T load(memory_order = memory_order_seq_cst) const noexcept { return __atomic_load_n(&_val, __ATOMIC_SEQ_CST); }
    void store(T v, memory_order = memory_order_seq_cst) noexcept { __atomic_store_n(&_val, v, __ATOMIC_SEQ_CST); }
    T exchange(T v, memory_order = memory_order_seq_cst) noexcept { return __atomic_exchange_n(&_val, v, __ATOMIC_SEQ_CST); }
    T fetch_add(T v, memory_order = memory_order_seq_cst) noexcept { return __atomic_fetch_add(&_val, v, __ATOMIC_SEQ_CST); }
    T fetch_sub(T v, memory_order = memory_order_seq_cst) noexcept { return __atomic_fetch_sub(&_val, v, __ATOMIC_SEQ_CST); }
    bool compare_exchange_strong(T& exp, T des, memory_order = memory_order_seq_cst) noexcept { return __atomic_compare_exchange_n(&_val, &exp, des, false, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST); }
    operator T() const noexcept { return load(); }
};
}
''',
    'iterator': '#pragma once\n#include <cstddef>\nnamespace std { struct input_iterator_tag {}; struct output_iterator_tag {}; struct forward_iterator_tag : input_iterator_tag {}; struct bidirectional_iterator_tag : forward_iterator_tag {}; struct random_access_iterator_tag : bidirectional_iterator_tag {}; template <class It> struct iterator_traits { typedef ptrdiff_t difference_type; }; }\n',
    'algorithm': r'''#pragma once
#include <utility>
namespace std {
template <class T> const T& min(const T& a, const T& b) { return b < a ? b : a; }
template <class T> const T& max(const T& a, const T& b) { return a < b ? b : a; }
template <class It, class T> void fill(It first, It last, const T& val) { for (; first != last; ++first) *first = val; }
template <class In, class Out> Out copy(In first, In last, Out dst) { for (; first != last; ++first, ++dst) *dst = *first; return dst; }
template <class It, class T> It find(It first, It last, const T& val) { for (; first != last; ++first) if (*first == val) return first; return last; }
}
''',
    'memory': r'''#pragma once
#include <cstddef>
#include <new>
#include <utility>
namespace std {
template <class T> struct allocator {
    typedef T value_type; typedef T* pointer; typedef const T* const_pointer; typedef size_t size_type;
    template <class U> struct rebind { typedef allocator<U> other; };
    T* allocate(size_t n) { return static_cast<T*>(::operator new(n * sizeof(T))); }
    void deallocate(T* p, size_t) { ::operator delete(p); }
};
template <class T> struct default_delete { void operator()(T* p) const { delete p; } };
template <class T, class D = default_delete<T>> class unique_ptr {
    T* _p;
public:
    unique_ptr(T* p = 0) : _p(p) {}
    ~unique_ptr() { delete _p; }
    T* get() const { return _p; }
    T* operator->() const { return _p; }
    T& operator*() const { return *_p; }
    explicit operator bool() const { return _p != 0; }
};
template <class T> class shared_ptr {
    T* _ptr; void* _rep;
public:
    shared_ptr() : _ptr(0), _rep(0) {}
    T* get() const { return _ptr; }
    T* operator->() const { return _ptr; }
};
}
''',
    'functional': r'''#pragma once
#include <utility>
namespace std {
template <class T> struct less { bool operator()(const T& a, const T& b) const { return a < b; } };
template <class T> struct equal_to { bool operator()(const T& a, const T& b) const { return a == b; } };
template <class T> struct hash { size_t operator()(const T& v) const { return static_cast<size_t>(v); } };
template <class Sig> class function;
template <class R, class... Args> class function<R(Args...)> {
    void *_storage[5];
public:
    function() { for (int i = 0; i < 5; ++i) _storage[i] = 0; }
    template <class F> function(F&&) { for (int i = 0; i < 5; ++i) _storage[i] = 0; }
    explicit operator bool() const { return _storage[4] != 0; }
};
namespace placeholders {
    struct _Ph1 {}; struct _Ph2 {}; struct _Ph3 {}; struct _Ph4 {};
    static constexpr _Ph1 _1{}; static constexpr _Ph2 _2{}; static constexpr _Ph3 _3{}; static constexpr _Ph4 _4{};
}
template <class F, class... Args> struct _Binder { template <class... CallArgs> void operator()(CallArgs&&...) const {} };
template <class F, class... Args> _Binder<F, Args...> bind(F&&, Args&&...) { return _Binder<F, Args...>{}; }
}
''',
    'array': '#pragma once\n#include <cstddef>\nnamespace std { template <class T, size_t N> struct array { T _elems[N ? N : 1]; T& operator[](size_t i){return _elems[i];} const T& operator[](size_t i) const {return _elems[i];} size_t size() const {return N;} T* data(){return _elems;} T* begin(){return _elems;} T* end(){return _elems+N;} }; }\n',
    'vector': r'''#pragma once
#include <memory>
#include <cstring>
namespace std {
// Exact MSVC 2012 std::vector 24-byte layout: {_Myfirst, _Mylast, _Myend}
template <class T, class Alloc = allocator<T>> class vector {
public:
    T *_Myfirst, *_Mylast, *_Myend;
    typedef T value_type; typedef T* iterator; typedef const T* const_iterator; typedef size_t size_type;
    vector() : _Myfirst(0), _Mylast(0), _Myend(0) {}
    ~vector() { if (_Myfirst) ::operator delete(_Myfirst); }
    size_t size() const { return (size_t)(_Mylast - _Myfirst); }
    size_t capacity() const { return (size_t)(_Myend - _Myfirst); }
    bool empty() const { return _Myfirst == _Mylast; }
    T* data() { return _Myfirst; }
    const T* data() const { return _Myfirst; }
    T* begin() { return _Myfirst; }
    T* end() { return _Mylast; }
    const T* begin() const { return _Myfirst; }
    const T* end() const { return _Mylast; }
    T& operator[](size_t i) { return _Myfirst[i]; }
    const T& operator[](size_t i) const { return _Myfirst[i]; }
    void clear() { _Mylast = _Myfirst; }
    void reserve(size_t n) {
        if (n <= capacity()) return;
        T *nb = static_cast<T*>(::operator new(n * sizeof(T)));
        size_t sz = size();
        if (sz) memcpy(nb, _Myfirst, sz * sizeof(T));
        if (_Myfirst) ::operator delete(_Myfirst);
        _Myfirst = nb; _Mylast = nb + sz; _Myend = nb + n;
    }
    void push_back(const T& v) { if (_Mylast == _Myend) reserve(capacity() ? capacity()*2 : 4); *_Mylast++ = v; }
};
}
''',
    'string': r'''#pragma once
#include <cstddef>
#include <cstring>
#include <memory>
namespace std {
// Exact MSVC 2012 std::basic_string 32-byte SSO layout (16-byte buf + _Mysize + _Myres)
template <class CharT> struct char_traits {
    static size_t length(const CharT* s) { size_t n = 0; while (s && s[n]) ++n; return n; }
};
template <class CharT, class Traits = char_traits<CharT>, class Alloc = allocator<CharT>> class basic_string {
public:
    static constexpr size_t _BUF_SIZE = 16 / sizeof(CharT) < 1 ? 1 : 16 / sizeof(CharT);
    union _Bxty { CharT _Buf[_BUF_SIZE]; CharT *_Ptr; } _Bx;
    size_t _Mysize;
    size_t _Myres;
    static constexpr size_t npos = (size_t)-1;
    basic_string() : _Mysize(0), _Myres(_BUF_SIZE - 1) { _Bx._Buf[0] = 0; }
    basic_string(const CharT *s) : _Mysize(0), _Myres(_BUF_SIZE - 1) {
        _Bx._Buf[0] = 0;
        if (s) assign(s, Traits::length(s));
    }
    ~basic_string() { if (_Myres >= _BUF_SIZE && _Bx._Ptr) ::operator delete(_Bx._Ptr); }
    const CharT *c_str() const { return _Myres >= _BUF_SIZE ? _Bx._Ptr : _Bx._Buf; }
    const CharT *data() const { return c_str(); }
    size_t size() const { return _Mysize; }
    size_t length() const { return _Mysize; }
    bool empty() const { return _Mysize == 0; }
    basic_string& assign(const CharT *s, size_t n) {
        if (n >= _BUF_SIZE) {
            CharT *p = static_cast<CharT*>(::operator new((n + 1) * sizeof(CharT)));
            memcpy(p, s, n * sizeof(CharT)); p[n] = 0;
            if (_Myres >= _BUF_SIZE && _Bx._Ptr) ::operator delete(_Bx._Ptr);
            _Bx._Ptr = p; _Myres = n;
        } else {
            memcpy(_Bx._Buf, s, n * sizeof(CharT)); _Bx._Buf[n] = 0;
        }
        _Mysize = n;
        return *this;
    }
};
typedef basic_string<char> string;
typedef basic_string<wchar_t> wstring;
}
''',
    'deque': '#pragma once\n#include <memory>\nnamespace std { template <class T, class Alloc = allocator<T>> class deque { public: void *_Map; size_t _Mapsize, _Myoff, _Mysize; deque():_Map(0),_Mapsize(0),_Myoff(0),_Mysize(0){} size_t size() const {return _Mysize;} bool empty() const {return _Mysize==0;} }; }\n',
    'list': '#pragma once\n#include <memory>\nnamespace std { template <class T, class Alloc = allocator<T>> class list { public: void *_Myhead; size_t _Mysize; list():_Myhead(0),_Mysize(0){} size_t size() const {return _Mysize;} bool empty() const {return _Mysize==0;} }; }\n',
    'stack': '#pragma once\n#include <deque>\nnamespace std { template <class T, class C = deque<T>> class stack { public: C c; size_t size() const {return c.size();} bool empty() const {return c.empty();} }; }\n',
    'map': '#pragma once\n#include <functional>\n#include <memory>\nnamespace std { template <class K, class V, class Cmp = less<K>, class Alloc = allocator<pair<const K, V>>> class map { public: void *_Myhead; size_t _Mysize; map():_Myhead(0),_Mysize(0){} size_t size() const {return _Mysize;} bool empty() const {return _Mysize==0;} }; template <class K, class V, class Cmp = less<K>, class Alloc = allocator<pair<const K, V>>> class multimap : public map<K,V,Cmp,Alloc> {}; }\n',
    'set': '#pragma once\n#include <functional>\n#include <memory>\nnamespace std { template <class K, class Cmp = less<K>, class Alloc = allocator<K>> class set { public: void *_Myhead; size_t _Mysize; set():_Myhead(0),_Mysize(0){} size_t size() const {return _Mysize;} bool empty() const {return _Mysize==0;} }; }\n',
    'bitset': '#pragma once\n#include <cstddef>\nnamespace std { template <size_t N> class bitset { unsigned long _Array[(N + 31) / 32]; public: bitset(){ for(size_t i=0;i<(N+31)/32;++i) _Array[i]=0; } bool test(size_t p) const { return (_Array[p/32] >> (p%32)) & 1; } void set(size_t p, bool v = true) { if(v) _Array[p/32]|=(1UL<<(p%32)); else _Array[p/32]&=~(1UL<<(p%32)); } }; }\n',
    'iosfwd': '#pragma once\n#include <string>\nnamespace std { class ios_base { public: typedef int fmtflags; typedef int iostate; typedef int openmode; typedef int seekdir; }; template <class C, class T = char_traits<C>> class basic_ios; template <class C, class T = char_traits<C>> class basic_streambuf; template <class C, class T = char_traits<C>> class basic_istream; template <class C, class T = char_traits<C>> class basic_ostream; template <class C, class T = char_traits<C>> class basic_iostream; template <class C, class T = char_traits<C>, class A = allocator<C>> class basic_stringstream; typedef basic_istream<char> istream; typedef basic_ostream<char> ostream; typedef basic_stringstream<char> stringstream; }\n',
    'streambuf': '#pragma once\n#include <iosfwd>\nnamespace std { template <class C, class T> class basic_streambuf { public: virtual ~basic_streambuf() {} }; }\n',
    'istream': '#pragma once\n#include <streambuf>\nnamespace std { template <class C, class T> class basic_ios : public ios_base { public: virtual ~basic_ios() {} }; template <class C, class T> class basic_istream : virtual public basic_ios<C, T> { public: virtual ~basic_istream() {} }; }\n',
    'ostream': '#pragma once\n#include <istream>\nnamespace std { template <class C, class T> class basic_ostream : virtual public basic_ios<C, T> { public: virtual ~basic_ostream() {} basic_ostream& operator<<(const char*) { return *this; } basic_ostream& operator<<(int) { return *this; } }; }\n',
    'iostream': '#pragma once\n#include <ostream>\nnamespace std { extern istream cin; extern ostream cout; extern ostream cerr; }\n',
    'sstream': '#pragma once\n#include <iostream>\nnamespace std { template <class C, class T, class A> class basic_stringstream : public basic_istream<C,T>, public basic_ostream<C,T> { public: basic_string<C,T,A> str() const { return basic_string<C,T,A>(); } }; template <class C, class T = char_traits<C>, class A = allocator<C>> class basic_ostringstream : public basic_ostream<C,T> { public: basic_string<C,T,A> str() const { return basic_string<C,T,A>(); } }; typedef basic_ostringstream<char> ostringstream; }\n',
    'fstream': '#pragma once\n#include <iostream>\nnamespace std { template <class C, class T = char_traits<C>> class basic_ifstream : public basic_istream<C,T> {}; template <class C, class T = char_traits<C>> class basic_ofstream : public basic_ostream<C,T> {}; typedef basic_ifstream<char> ifstream; typedef basic_ofstream<char> ofstream; }\n',
    'iomanip': '#pragma once\n#include <iostream>\n',
    'locale': '#pragma once\n#include <string>\nnamespace std { class locale { public: class facet { public: virtual ~facet() {} }; }; }\n',
    'chrono': '#pragma once\n#include <cstdint>\nnamespace std { namespace chrono { template <class Rep> struct duration { Rep _r; Rep count() const { return _r; } }; typedef duration<int64_t> nanoseconds; typedef duration<int64_t> microseconds; typedef duration<int64_t> milliseconds; typedef duration<int64_t> seconds; } }\n',
    'thread': '#pragma once\n#include <cstdint>\nnamespace std { class thread { public: struct id { uint32_t _id; }; }; }\n',
    'random': '#pragma once\n#include <cstdint>\nnamespace std { class mt19937 { uint32_t _state; public: mt19937(uint32_t s = 5489u) : _state(s) {} uint32_t operator()() { _state = _state * 1664525u + 1013904223u; return _state; } }; }\n',
    'xutility': '#pragma once\n#include <utility>\n#include <iterator>\n',
    'xmemory': '#pragma once\n#include <memory>\n',
    'xmemory0': '#pragma once\n#include <memory>\n',
    'xstring': '#pragma once\n#include <string>\n',
    'xtree': '#pragma once\n#include <map>\n',
    'xlocale': '#pragma once\n#include <locale>\nnamespace std { class _Lockit { int _locktype; public: explicit _Lockit(int t = 0); ~_Lockit(); }; }\n',
}

def main():
    ROOT.mkdir(parents=True, exist_ok=True)
    for rel, content in HEADERS.items():
        dst = ROOT / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_text(content, encoding='utf-8')
    print(f'Generated {len(HEADERS)} wincompat headers in {ROOT}')

if __name__ == '__main__':
    main()
