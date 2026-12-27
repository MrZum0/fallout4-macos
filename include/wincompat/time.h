#pragma once
#include <stddef.h>
struct tm { int tm_sec,tm_min,tm_hour,tm_mday,tm_mon,tm_year,tm_wday,tm_yday,tm_isdst; };
typedef long clock_t;
#define CLOCKS_PER_SEC 1000
#ifdef __cplusplus
extern "C" { time_t _time64(time_t*); clock_t clock(void); struct tm *_localtime64(const time_t*); size_t strftime(char*,size_t,const char*,const struct tm*); }
#endif
