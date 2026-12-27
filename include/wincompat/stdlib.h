#pragma once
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
