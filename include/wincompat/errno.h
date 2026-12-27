#pragma once
#define ENOENT 2
#define EINTR 4
#define EIO 5
#define EBADF 9
#define ENOMEM 12
#define EACCES 13
#define EEXIST 17
#define EINVAL 22
#define ERANGE 34
#ifdef __cplusplus
extern "C" { int *_errno(void); }
#define errno (*_errno())
#endif
