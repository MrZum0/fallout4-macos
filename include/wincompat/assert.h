#pragma once
#include <wchar.h>
#ifdef __cplusplus
extern "C" { void _wassert(const wchar_t*, const wchar_t*, unsigned); }
#endif
#ifdef NDEBUG
#define assert(e) ((void)0)
#else
#define assert(e) ((e) ? (void)0 : _wassert(L#e, L"" __FILE__, __LINE__))
#endif
