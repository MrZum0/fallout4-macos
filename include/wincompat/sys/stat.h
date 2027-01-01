#pragma once
#include <sys/types.h>
struct _stat64 { unsigned st_dev; unsigned short st_ino, st_mode; short st_nlink, st_uid, st_gid; unsigned st_rdev; long long st_size; long long st_atime, st_mtime, st_ctime; };
struct _stat64i32 { unsigned st_dev; unsigned short st_ino, st_mode; short st_nlink, st_uid, st_gid; unsigned st_rdev; int st_size; long long st_atime, st_mtime, st_ctime; };
struct stat { unsigned st_dev; unsigned short st_ino, st_mode; short st_nlink, st_uid, st_gid; unsigned st_rdev; long long st_size; long long st_atime, st_mtime, st_ctime; };
#ifdef __cplusplus
extern "C" { int _stat64(const char*, struct _stat64*); int _stat64i32(const char*, struct _stat64i32*); int stat(const char*, struct stat*); }
#endif
