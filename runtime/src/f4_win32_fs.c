#include "f4_runtime.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <fnmatch.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define F4_FILE_MAGIC 0x46344648u
#define F4_FIND_MAGIC 0x46344644u

typedef struct F4FileHandle {
    uint32_t magic;
    int fd;
    uint8_t *mem_buf; /* non-NULL when served directly from Rust BA2/VFS cache */
    size_t mem_len;
    size_t mem_pos;
} F4FileHandle;

typedef struct F4FindHandle {
    uint32_t magic;
    DIR *dir;
    char pattern[260];
    char dir_path[1024];
} F4FindHandle;

typedef struct F4Win32FindDataA {
    uint32_t attrs;
    uint32_t ft_c_lo, ft_c_hi, ft_a_lo, ft_a_hi, ft_w_lo, ft_w_hi;
    uint32_t size_hi, size_lo, res0, res1;
    char name[260];
    char alt[14];
} F4Win32FindDataA;

static void resolve_win_to_posix(const char *win_path, char *out, size_t cap) {
    if (!win_path || !*win_path) {
        if (cap) out[0] = '\0';
        return;
    }
    F4VfsHandle *vfs = f4_runtime_get_vfs();
    if (vfs && f4_vfs_resolve_path(vfs, win_path, out, cap) == 0) {
        return;
    }
    const char *src = win_path;
    int is_abs_posix = (src[0] == '/');
    if (src[0] && src[1] == ':') src += 2;
    while (*src == '\\' || *src == '/') src++;

    const F4RuntimeConfig *cfg = f4_runtime_get_config();
    size_t pos = 0;
    if (is_abs_posix) {
        if (pos + 1 < cap) out[pos++] = '/';
    } else if (cfg && cfg->game_root[0]) {
        pos = (size_t)snprintf(out, cap, "%s/", cfg->game_root);
    }
    for (; *src && pos + 1 < cap; ++src) {
        char c = (*src == '\\') ? '/' : *src;
        if (c == '/' && pos > 0 && out[pos - 1] == '/') continue;
        out[pos++] = c;
    }
    out[pos] = '\0';
}

static inline int f4_valid_handle_ptr(void *raw) {
    uintptr_t v = (uintptr_t)raw;
    return v >= 0x10000ULL && v != (uintptr_t)-1;
}

int f4_fs_close_if_file_handle(void *raw) {
    if (!f4_valid_handle_ptr(raw)) return 0;
    F4FileHandle *fh = (F4FileHandle *)raw;
    if (!fh || fh->magic != F4_FILE_MAGIC) return 0;
    fh->magic = 0;
    if (fh->fd >= 0) close(fh->fd);
    if (fh->mem_buf) f4_rust_free_buffer(fh->mem_buf, fh->mem_len);
    f4_rust_free(fh);
    return 1;
}

void *f4_shim_CreateFileA(const char *name, uint32_t access, uint32_t share,
                          void *sa, uint32_t disp, uint32_t flags, void *tmpl) {
    (void)share; (void)sa; (void)flags; (void)tmpl;
    if (!name || !*name) return (void *)(uintptr_t)-1;

    char posix_path[1280];
    resolve_win_to_posix(name, posix_path, sizeof(posix_path));

    int want_write = (access & 0x40000000u) != 0;
    int oflags = want_write ? O_RDWR : O_RDONLY;
    if (disp == 1) oflags |= O_CREAT | O_EXCL;
    else if (disp == 2) oflags |= O_CREAT | O_TRUNC;
    else if (disp == 4) oflags |= O_CREAT;

    int fd = open(posix_path, oflags, 0644);
    if (fd >= 0) {
        F4FileHandle *fh = (F4FileHandle *)f4_rust_calloc(1, sizeof(F4FileHandle));
        fh->magic = F4_FILE_MAGIC;
        fh->fd = fd;
        if (getenv("MACFO4_TRACE_FS"))
            fprintf(stderr, "[FS] CreateFileA OK(fd=%d) '%s' -> '%s' fh=%p\n", fd, name, posix_path, (void *)fh);
        return fh;
    }

    /* Fall back to Rust VFS + BA2 (including Next-Gen v7/v8) for read-only opens */
    if (!want_write) {
        F4VfsHandle *vfs = f4_runtime_get_vfs();
        uint8_t *buf = NULL;
        size_t len = 0;
        if (vfs && f4_vfs_read_file(vfs, name, &buf, &len) == 0) {
            F4FileHandle *fh = (F4FileHandle *)f4_rust_calloc(1, sizeof(F4FileHandle));
            fh->magic = F4_FILE_MAGIC;
            fh->fd = -1;
            fh->mem_buf = buf;
            fh->mem_len = len;
            fh->mem_pos = 0;
            if (getenv("MACFO4_TRACE_FS"))
                fprintf(stderr, "[FS] CreateFileA OK(vfs=%zu) '%s' fh=%p\n", len, name, (void *)fh);
            return fh;
        }
    }
    if (getenv("MACFO4_TRACE_FS"))
        fprintf(stderr, "[FS] CreateFileA FAIL '%s' -> '%s' (errno=%d)\n", name, posix_path, errno);
    return (void *)(uintptr_t)-1;
}

void *f4_shim_CreateFileW(const uint16_t *wname, uint32_t access, uint32_t share,
                          void *sa, uint32_t disp, uint32_t flags, void *tmpl) {
    if (!wname) return (void *)(uintptr_t)-1;
    char utf8[1024];
    size_t i = 0;
    while (wname[i] && i + 1 < sizeof(utf8)) {
        utf8[i] = (char)(wname[i] & 0x7f);
        ++i;
    }
    utf8[i] = '\0';
    return f4_shim_CreateFileA(utf8, access, share, sa, disp, flags, tmpl);
}

typedef struct F4WinOverlapped {
    uintptr_t internal;
    uintptr_t internal_high;
    uint32_t offset;
    uint32_t offset_high;
    void *h_event;
} F4WinOverlapped;

int f4_shim_ReadFile(void *raw, void *buf, uint32_t to_read, uint32_t *bytes_read, void *ov) {
    if (bytes_read) *bytes_read = 0;
    if (!f4_valid_handle_ptr(raw) || !buf) return 0;
    F4FileHandle *fh = (F4FileHandle *)raw;
    if (fh->magic != F4_FILE_MAGIC) return 0;
    if (fh->mem_buf) {
        size_t pos = fh->mem_pos;
        if (ov) {
            const F4WinOverlapped *ol = (const F4WinOverlapped *)ov;
            pos = (size_t)(((uint64_t)ol->offset_high << 32) | ol->offset);
        }
        size_t rem = pos < fh->mem_len ? fh->mem_len - pos : 0;
        size_t n = to_read < rem ? to_read : rem;
        if (n > 0) memcpy(buf, fh->mem_buf + pos, n);
        fh->mem_pos = pos + n;
        if (bytes_read) *bytes_read = (uint32_t)n;
        return 1;
    }
    ssize_t r;
    if (ov) {
        const F4WinOverlapped *ol = (const F4WinOverlapped *)ov;
        off_t off = (off_t)(((uint64_t)ol->offset_high << 32) | ol->offset);
        r = pread(fh->fd, buf, to_read, off);
    } else {
        r = read(fh->fd, buf, to_read);
    }
    if (r < 0) return 0;
    if (bytes_read) *bytes_read = (uint32_t)r;
    return 1;
}

int f4_shim_WriteFile(void *raw, const void *buf, uint32_t to_write, uint32_t *written, void *ov) {
    if (written) *written = 0;
    if (!f4_valid_handle_ptr(raw) || !buf) return 0;
    F4FileHandle *fh = (F4FileHandle *)raw;
    if (fh->magic != F4_FILE_MAGIC || fh->fd < 0) return 0;
    ssize_t w;
    if (ov) {
        const F4WinOverlapped *ol = (const F4WinOverlapped *)ov;
        off_t off = (off_t)(((uint64_t)ol->offset_high << 32) | ol->offset);
        w = pwrite(fh->fd, buf, to_write, off);
    } else {
        w = write(fh->fd, buf, to_write);
    }
    if (w < 0) return 0;
    if (written) *written = (uint32_t)w;
    return 1;
}

int f4_shim_GetOverlappedResult(void *raw, void *ov, uint32_t *transferred, int wait) {
    (void)raw; (void)ov; (void)wait;
    if (transferred) *transferred = 0;
    return 1;
}

uint32_t f4_shim_GetFileSize(void *raw, uint32_t *hi) {
    if (hi) *hi = 0;
    if (!f4_valid_handle_ptr(raw)) return 0xffffffffu;
    F4FileHandle *fh = (F4FileHandle *)raw;
    if (fh->magic != F4_FILE_MAGIC) return 0xffffffffu;
    uint64_t sz = 0;
    if (fh->mem_buf) {
        sz = (uint64_t)fh->mem_len;
    } else if (fh->fd >= 0) {
        struct stat st;
        if (fstat(fh->fd, &st) != 0) return 0xffffffffu;
        sz = (uint64_t)st.st_size;
    }
    if (hi) *hi = (uint32_t)(sz >> 32);
    return (uint32_t)(sz & 0xffffffffULL);
}

int f4_shim_GetFileSizeEx(void *raw, int64_t *out_sz) {
    if (!out_sz || !f4_valid_handle_ptr(raw)) {
        if (getenv("MACFO4_TRACE_FS")) fprintf(stderr, "[FS] GetFileSizeEx FAIL invalid raw=%p\n", raw);
        return 0;
    }
    F4FileHandle *fh = (F4FileHandle *)raw;
    if (fh->magic != F4_FILE_MAGIC) {
        if (getenv("MACFO4_TRACE_FS")) fprintf(stderr, "[FS] GetFileSizeEx FAIL bad magic=0x%x raw=%p\n", fh->magic, raw);
        return 0;
    }
    if (fh->mem_buf) {
        *out_sz = (int64_t)fh->mem_len;
        return 1;
    }
    if (fh->fd >= 0) {
        struct stat st;
        if (fstat(fh->fd, &st) != 0) {
            if (getenv("MACFO4_TRACE_FS")) fprintf(stderr, "[FS] GetFileSizeEx FAIL fstat fd=%d errno=%d\n", fh->fd, errno);
            return 0;
        }
        *out_sz = (int64_t)st.st_size;
        return 1;
    }
    return 0;
}

int f4_shim_SetFilePointerEx(void *raw, int64_t dist, int64_t *new_pos, uint32_t method) {
    if (!f4_valid_handle_ptr(raw)) return 0;
    F4FileHandle *fh = (F4FileHandle *)raw;
    if (fh->magic != F4_FILE_MAGIC) return 0;
    if (fh->mem_buf) {
        int64_t base = (method == 1) ? (int64_t)fh->mem_pos : ((method == 2) ? (int64_t)fh->mem_len : 0);
        int64_t target = base + dist;
        if (target < 0) target = 0;
        if ((size_t)target > fh->mem_len) target = (int64_t)fh->mem_len;
        fh->mem_pos = (size_t)target;
        if (new_pos) *new_pos = target;
        return 1;
    }
    int whence = (method == 1) ? SEEK_CUR : ((method == 2) ? SEEK_END : SEEK_SET);
    off_t r = lseek(fh->fd, (off_t)dist, whence);
    if (r < 0) return 0;
    if (new_pos) *new_pos = (int64_t)r;
    return 1;
}

uint32_t f4_shim_SetFilePointer(void *raw, int32_t dist, int32_t *hi, uint32_t method) {
    int64_t d = hi ? (((int64_t)*hi << 32) | (uint32_t)dist) : (int64_t)dist;
    int64_t np = 0;
    if (!f4_shim_SetFilePointerEx(raw, d, &np, method)) return 0xffffffffu;
    if (hi) *hi = (int32_t)((uint64_t)np >> 32);
    return (uint32_t)((uint64_t)np & 0xffffffffULL);
}

int f4_shim_DeleteFileA(const char *name) {
    char p[1280];
    resolve_win_to_posix(name, p, sizeof(p));
    return unlink(p) == 0 ? 1 : 0;
}

int f4_shim_CreateDirectoryA(const char *path, void *sa) {
    (void)sa;
    char p[1280];
    resolve_win_to_posix(path, p, sizeof(p));
    return (mkdir(p, 0755) == 0 || errno == EEXIST) ? 1 : 0;
}

static int find_next_match(F4FindHandle *fh, F4Win32FindDataA *out) {
    struct dirent *ent;
    while ((ent = readdir(fh->dir)) != NULL) {
        if (fnmatch(fh->pattern, ent->d_name, FNM_CASEFOLD) == 0) {
            memset(out, 0, sizeof(*out));
            snprintf(out->name, sizeof(out->name), "%s", ent->d_name);
            char full[1400];
            snprintf(full, sizeof(full), "%s/%s", fh->dir_path, ent->d_name);
            struct stat st;
            if (stat(full, &st) == 0) {
                out->attrs = S_ISDIR(st.st_mode) ? 0x10u : 0x80u;
                out->size_lo = (uint32_t)(st.st_size & 0xffffffffULL);
                out->size_hi = (uint32_t)((uint64_t)st.st_size >> 32);
            }
            return 1;
        }
    }
    return 0;
}

void *f4_shim_FindFirstFileA(const char *pat, void *out_raw) {
    if (!pat || !out_raw) return (void *)(uintptr_t)-1;
    char p[1280];
    resolve_win_to_posix(pat, p, sizeof(p));
    char *slash = strrchr(p, '/');
    const char *dirp = slash ? p : ".";
    const char *glob = slash ? (slash + 1) : p;
    if (slash) *slash = '\0';

    DIR *d = opendir(dirp);
    if (!d) return (void *)(uintptr_t)-1;
    F4FindHandle *fh = (F4FindHandle *)f4_rust_calloc(1, sizeof(F4FindHandle));
    fh->magic = F4_FIND_MAGIC;
    fh->dir = d;
    snprintf(fh->dir_path, sizeof(fh->dir_path), "%s", dirp);
    snprintf(fh->pattern, sizeof(fh->pattern), "%s", glob);
    if (!find_next_match(fh, (F4Win32FindDataA *)out_raw)) {
        closedir(d);
        f4_rust_free(fh);
        return (void *)(uintptr_t)-1;
    }
    return fh;
}

int f4_shim_FindNextFileA(void *raw, void *out_raw) {
    if (!f4_valid_handle_ptr(raw) || !out_raw) return 0;
    F4FindHandle *fh = (F4FindHandle *)raw;
    if (fh->magic != F4_FIND_MAGIC) return 0;
    return find_next_match(fh, (F4Win32FindDataA *)out_raw);
}

int f4_shim_FindClose(void *raw) {
    if (!f4_valid_handle_ptr(raw)) return 0;
    F4FindHandle *fh = (F4FindHandle *)raw;
    if (fh->magic != F4_FIND_MAGIC) return 0;
    fh->magic = 0;
    if (fh->dir) closedir(fh->dir);
    f4_rust_free(fh);
    return 1;
}

uint32_t f4_shim_GetCurrentDirectoryA(uint32_t len, char *buf) {
    const F4RuntimeConfig *cfg = f4_runtime_get_config();
    const char *dir = (cfg && cfg->game_root[0]) ? cfg->game_root : ".";
    size_t n = strlen(dir);
    if (buf && len > n) {
        memcpy(buf, dir, n + 1);
        return (uint32_t)n;
    }
    return (uint32_t)(n + 1);
}

uint32_t f4_shim_GetCurrentDirectoryW(uint32_t len, uint16_t *buf) {
    char tmp[1024];
    uint32_t n = f4_shim_GetCurrentDirectoryA((uint32_t)sizeof(tmp), tmp);
    if (buf && len > n) {
        for (uint32_t i = 0; i <= n; ++i) buf[i] = (uint16_t)(unsigned char)tmp[i];
        return n;
    }
    return n + 1;
}
