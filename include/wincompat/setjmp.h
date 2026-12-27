#pragma once
#include <stdint.h>
typedef uint64_t jmp_buf[32];
#ifdef __cplusplus
extern "C" { int _setjmp(jmp_buf); void longjmp(jmp_buf, int); }
#endif
#define setjmp(b) _setjmp(b)
