#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" { uintptr_t _beginthreadex(void*, unsigned, unsigned(__stdcall*)(void*), void*, unsigned, unsigned*); void _endthreadex(unsigned); int _getpid(void); }
#endif
