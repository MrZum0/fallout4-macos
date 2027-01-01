#pragma once
#include <stddef.h>
#include <stdint.h>
#ifndef __cplusplus
typedef unsigned short wchar_t;
#endif
#ifndef _WINT_T_DEFINED
#define _WINT_T_DEFINED
typedef uint16_t wint_t;
#endif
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
wint_t towlower(wint_t c);
wint_t towupper(wint_t c);
int iswspace(wint_t c);
int iswdigit(wint_t c);
int iswalpha(wint_t c);
#ifdef __cplusplus
}
#endif
