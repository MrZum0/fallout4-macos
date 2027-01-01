#pragma once
#include <stdint.h>
#ifndef _WINT_T_DEFINED
#define _WINT_T_DEFINED
typedef uint16_t wint_t;
#endif
#ifdef __cplusplus
extern "C" {
#endif
int isalpha(int c); int isdigit(int c); int isalnum(int c); int isspace(int c);
int isupper(int c); int islower(int c); int isxdigit(int c); int isprint(int c);
int ispunct(int c); int iscntrl(int c); int toupper(int c); int tolower(int c);
wint_t towlower(wint_t c); wint_t towupper(wint_t c);
int iswspace(wint_t c); int iswdigit(wint_t c); int iswalpha(wint_t c);
#ifdef __cplusplus
}
#endif
