#pragma once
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
errno_t strncat_s(char *dst, size_t dstsz, const char *src, size_t maxcnt);
errno_t _strlwr_s(char *s, size_t sz);
errno_t _strupr_s(char *s, size_t sz);
#ifdef __cplusplus
}
template <size_t N> inline errno_t strcpy_s(char (&dst)[N], const char *src) { return strcpy_s(dst, N, src); }
template <size_t N> inline errno_t strncpy_s(char (&dst)[N], const char *src, size_t n) { return strncpy_s(dst, N, src, n); }
template <size_t N> inline errno_t strcat_s(char (&dst)[N], const char *src) { return strcat_s(dst, N, src); }
template <size_t N> inline errno_t strncat_s(char (&dst)[N], const char *src, size_t maxcnt) { return strncat_s(dst, N, src, maxcnt); }
template <size_t N> inline errno_t _strlwr_s(char (&s)[N]) { return _strlwr_s(s, N); }
template <size_t N> inline errno_t _strupr_s(char (&s)[N]) { return _strupr_s(s, N); }
#endif
