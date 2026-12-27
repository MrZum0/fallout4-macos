#pragma once
#include <stddef.h>
#ifdef __cplusplus
extern "C" { int _access(const char*, int); int _open(const char*, int, ...); int _close(int); int _read(int, void*, unsigned); int _write(int, const void*, unsigned); }
#endif
