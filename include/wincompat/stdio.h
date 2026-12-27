#pragma once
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
