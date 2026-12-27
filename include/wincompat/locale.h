#pragma once
#define LC_ALL 0
#define LC_COLLATE 1
#define LC_CTYPE 2
#define LC_NUMERIC 4
#ifdef __cplusplus
extern "C" { char *setlocale(int, const char*); }
#endif
