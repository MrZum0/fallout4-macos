#include "f4_runtime.h"

#include <errno.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

/* ---- Thread-Local Win32 LastError & emulated TEB (gs:[0x30]) ---- */
typedef struct F4Teb {
    void *exception_list;
    void *stack_base;
    void *stack_limit;
    void *sub_system_tib;
    void *fiber_data;
    void *arbitrary_user_pointer;
    struct F4Teb *self;
    uint32_t last_error;
    uint32_t thread_id;
} F4Teb;

static _Thread_local F4Teb g_tls_teb;
static _Thread_local int g_tls_teb_init = 0;

void *f4_get_teb(void) {
    if (!g_tls_teb_init) {
        memset(&g_tls_teb, 0, sizeof(g_tls_teb));
        g_tls_teb.self = &g_tls_teb;
        g_tls_teb.stack_base = (void *)&g_tls_teb;
        uint64_t tid = 0;
        pthread_threadid_np(NULL, &tid);
        g_tls_teb.thread_id = (uint32_t)(tid & 0xffffffffu);
        g_tls_teb_init = 1;
    }
    return &g_tls_teb;
}

uint64_t f4_read_gs_qword(uint32_t offset) {
    F4Teb *teb = (F4Teb *)f4_get_teb();
    if (offset == 0x30) return (uint64_t)(uintptr_t)teb;
    if (offset == 0x08) return (uint64_t)(uintptr_t)teb->stack_base;
    if (offset == 0x10) return (uint64_t)(uintptr_t)teb->stack_limit;
    if (offset == 0x48) return (uint64_t)teb->thread_id;
    return 0;
}

/* ---- Waitable Kernel Handle Table (Event / Semaphore / Mutex / Thread) ---- */
typedef enum F4HandleKind {
    F4_HANDLE_EVENT = 1,
    F4_HANDLE_SEMAPHORE = 2,
    F4_HANDLE_MUTEX = 3,
    F4_HANDLE_THREAD = 4
} F4HandleKind;

typedef struct F4WaitHandle {
    uint32_t magic;
    F4HandleKind kind;
    pthread_mutex_t mu;
    pthread_cond_t cv;
    int manual_reset;
    int signaled;
    int32_t count;
    int32_t max_count;
    pthread_t thread;
} F4WaitHandle;

#define F4_WAIT_MAGIC 0x46345748u

static F4WaitHandle *alloc_wait_handle(F4HandleKind kind) {
    F4WaitHandle *h = (F4WaitHandle *)f4_rust_calloc(1, sizeof(F4WaitHandle));
    if (!h) return NULL;
    h->magic = F4_WAIT_MAGIC;
    h->kind = kind;
    pthread_mutex_init(&h->mu, NULL);
    pthread_cond_init(&h->cv, NULL);
    return h;
}

void f4_shim_Sleep(uint32_t ms) {
    if (ms == 0) {
        sched_yield();
        return;
    }
    struct timespec ts;
    ts.tv_sec = (time_t)(ms / 1000u);
    ts.tv_nsec = (long)(ms % 1000u) * 1000000L;
    nanosleep(&ts, NULL);
}

uint32_t f4_shim_GetLastError(void) {
    return ((F4Teb *)f4_get_teb())->last_error;
}

void f4_shim_SetLastError(uint32_t code) {
    ((F4Teb *)f4_get_teb())->last_error = code;
}

uint32_t f4_shim_GetCurrentThreadId(void) {
    return ((F4Teb *)f4_get_teb())->thread_id;
}

void *f4_shim_GetCurrentThread(void) { return (void *)(uintptr_t)-2; }
void *f4_shim_GetCurrentProcess(void) { return (void *)(uintptr_t)-1; }
uint32_t f4_shim_GetCurrentProcessId(void) { return (uint32_t)getpid(); }

static mach_timebase_info_data_t g_tb = {0, 0};

static void ensure_timebase(void) {
    if (g_tb.denom == 0) mach_timebase_info(&g_tb);
}

uint64_t f4_shim_GetTickCount64(void) {
    ensure_timebase();
    uint64_t ns = (mach_absolute_time() * g_tb.numer) / g_tb.denom;
    return ns / 1000000ULL;
}

uint32_t f4_shim_GetTickCount(void) {
    return (uint32_t)(f4_shim_GetTickCount64() & 0xffffffffu);
}

int f4_shim_QueryPerformanceCounter(int64_t *out) {
    if (!out) return 0;
    *out = (int64_t)mach_absolute_time();
    return 1;
}

int f4_shim_QueryPerformanceFrequency(int64_t *out) {
    if (!out) return 0;
    ensure_timebase();
    *out = (int64_t)((1000000000ULL * g_tb.denom) / g_tb.numer);
    return 1;
}

/* ---- Critical Sections (stored via host mutex pointer inside DebugInfo slot) ---- */
typedef struct F4WinCS {
    void *debug_info;
    int32_t lock_count;
    int32_t rec_count;
    void *owner;
    void *sem;
    uintptr_t spin;
} F4WinCS;

static pthread_mutex_t *ensure_cs_mutex(F4WinCS *cs) {
    if (!cs) return NULL;
    pthread_mutex_t *m = (pthread_mutex_t *)__atomic_load_n(&cs->debug_info, __ATOMIC_ACQUIRE);
    if (m) return m;
    pthread_mutex_t *fresh = (pthread_mutex_t *)f4_rust_alloc(sizeof(pthread_mutex_t));
    pthread_mutexattr_t attr;
    pthread_mutexattr_init(&attr);
    pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(fresh, &attr);
    pthread_mutexattr_destroy(&attr);
    void *expected = NULL;
    if (!__atomic_compare_exchange_n(&cs->debug_info, &expected, fresh, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) {
        pthread_mutex_destroy(fresh);
        f4_rust_free(fresh);
        return (pthread_mutex_t *)expected;
    }
    return fresh;
}

void f4_shim_InitializeCriticalSection(void *cs_raw) {
    F4WinCS *cs = (F4WinCS *)cs_raw;
    if (!cs) return;
    memset(cs, 0, sizeof(*cs));
    ensure_cs_mutex(cs);
}

int f4_shim_InitializeCriticalSectionAndSpinCount(void *cs_raw, uint32_t spin) {
    f4_shim_InitializeCriticalSection(cs_raw);
    if (cs_raw) ((F4WinCS *)cs_raw)->spin = spin;
    return 1;
}

void f4_shim_EnterCriticalSection(void *cs_raw) {
    pthread_mutex_t *m = ensure_cs_mutex((F4WinCS *)cs_raw);
    if (m) pthread_mutex_lock(m);
}

int f4_shim_TryEnterCriticalSection(void *cs_raw) {
    pthread_mutex_t *m = ensure_cs_mutex((F4WinCS *)cs_raw);
    return (m && pthread_mutex_trylock(m) == 0) ? 1 : 0;
}

void f4_shim_LeaveCriticalSection(void *cs_raw) {
    F4WinCS *cs = (F4WinCS *)cs_raw;
    if (cs && cs->debug_info) pthread_mutex_unlock((pthread_mutex_t *)cs->debug_info);
}

void f4_shim_DeleteCriticalSection(void *cs_raw) {
    F4WinCS *cs = (F4WinCS *)cs_raw;
    if (cs && cs->debug_info) {
        pthread_mutex_t *m = (pthread_mutex_t *)cs->debug_info;
        cs->debug_info = NULL;
        pthread_mutex_destroy(m);
        f4_rust_free(m);
    }
}

/* ---- Win32 TLS slots (1088 Win64 slots) ---- */
#define F4_MAX_TLS 1088
static pthread_key_t g_tls_keys[F4_MAX_TLS];
static int g_tls_used[F4_MAX_TLS];
static pthread_mutex_t g_tls_mu = PTHREAD_MUTEX_INITIALIZER;

uint32_t f4_shim_TlsAlloc(void) {
    pthread_mutex_lock(&g_tls_mu);
    for (uint32_t i = 1; i < F4_MAX_TLS; ++i) {
        if (!g_tls_used[i]) {
            if (pthread_key_create(&g_tls_keys[i], NULL) == 0) {
                g_tls_used[i] = 1;
                pthread_mutex_unlock(&g_tls_mu);
                return i;
            }
        }
    }
    pthread_mutex_unlock(&g_tls_mu);
    return 0xffffffffu;
}

void *f4_shim_TlsGetValue(uint32_t idx) {
    if (idx >= F4_MAX_TLS || !g_tls_used[idx]) return NULL;
    return pthread_getspecific(g_tls_keys[idx]);
}

int f4_shim_TlsSetValue(uint32_t idx, void *val) {
    if (idx >= F4_MAX_TLS || !g_tls_used[idx]) return 0;
    return pthread_setspecific(g_tls_keys[idx], val) == 0 ? 1 : 0;
}

int f4_shim_TlsFree(uint32_t idx) {
    if (idx >= F4_MAX_TLS || !g_tls_used[idx]) return 0;
    pthread_mutex_lock(&g_tls_mu);
    pthread_key_delete(g_tls_keys[idx]);
    g_tls_used[idx] = 0;
    pthread_mutex_unlock(&g_tls_mu);
    return 1;
}

/* ---- Events, Semaphores, Mutexes, WaitForSingleObject ---- */
void *f4_shim_CreateEventA(void *sa, int manual_reset, int init_state, const char *name) {
    (void)sa; (void)name;
    F4WaitHandle *h = alloc_wait_handle(F4_HANDLE_EVENT);
    if (!h) return NULL;
    h->manual_reset = manual_reset ? 1 : 0;
    h->signaled = init_state ? 1 : 0;
    return h;
}

int f4_shim_SetEvent(void *raw) {
    F4WaitHandle *h = (F4WaitHandle *)raw;
    if (!h || h->magic != F4_WAIT_MAGIC) return 0;
    pthread_mutex_lock(&h->mu);
    h->signaled = 1;
    if (h->manual_reset) pthread_cond_broadcast(&h->cv);
    else pthread_cond_signal(&h->cv);
    pthread_mutex_unlock(&h->mu);
    return 1;
}

int f4_shim_ResetEvent(void *raw) {
    F4WaitHandle *h = (F4WaitHandle *)raw;
    if (!h || h->magic != F4_WAIT_MAGIC) return 0;
    pthread_mutex_lock(&h->mu);
    h->signaled = 0;
    pthread_mutex_unlock(&h->mu);
    return 1;
}

void *f4_shim_CreateSemaphoreA(void *sa, int32_t init_cnt, int32_t max_cnt, const char *name) {
    (void)sa; (void)name;
    F4WaitHandle *h = alloc_wait_handle(F4_HANDLE_SEMAPHORE);
    if (!h) return NULL;
    h->count = init_cnt;
    h->max_count = max_cnt > 0 ? max_cnt : 1;
    return h;
}

int f4_shim_ReleaseSemaphore(void *raw, int32_t release_cnt, int32_t *prev_cnt) {
    F4WaitHandle *h = (F4WaitHandle *)raw;
    if (!h || h->magic != F4_WAIT_MAGIC) return 0;
    pthread_mutex_lock(&h->mu);
    if (prev_cnt) *prev_cnt = h->count;
    h->count += release_cnt;
    if (h->count > h->max_count) h->count = h->max_count;
    pthread_cond_broadcast(&h->cv);
    pthread_mutex_unlock(&h->mu);
    return 1;
}

void *f4_shim_CreateMutexA(void *sa, int init_owner, const char *name) {
    (void)sa; (void)name;
    F4WaitHandle *h = alloc_wait_handle(F4_HANDLE_MUTEX);
    if (!h) return NULL;
    h->signaled = init_owner ? 0 : 1;
    return h;
}

int f4_shim_ReleaseMutex(void *raw) {
    return f4_shim_SetEvent(raw);
}

uint32_t f4_shim_WaitForSingleObject(void *raw, uint32_t ms) {
    F4WaitHandle *h = (F4WaitHandle *)raw;
    if (!h || h->magic != F4_WAIT_MAGIC) return 0;
    if (h->kind == F4_HANDLE_THREAD) {
        pthread_join(h->thread, NULL);
        return 0;
    }
    pthread_mutex_lock(&h->mu);
    struct timespec ts;
    if (ms != 0xffffffffu) {
        clock_gettime(CLOCK_REALTIME, &ts);
        ts.tv_sec += ms / 1000u;
        ts.tv_nsec += (long)(ms % 1000u) * 1000000L;
        if (ts.tv_nsec >= 1000000000L) { ts.tv_sec += 1; ts.tv_nsec -= 1000000000L; }
    }
    int rc = 0;
    while ((h->kind == F4_HANDLE_SEMAPHORE ? (h->count <= 0) : !h->signaled)) {
        if (ms == 0) { rc = ETIMEDOUT; break; }
        rc = (ms == 0xffffffffu) ? pthread_cond_wait(&h->cv, &h->mu)
                                 : pthread_cond_timedwait(&h->cv, &h->mu, &ts);
        if (rc == ETIMEDOUT) break;
    }
    if (rc == 0) {
        if (h->kind == F4_HANDLE_SEMAPHORE) h->count--;
        else if (!h->manual_reset) h->signaled = 0;
    }
    pthread_mutex_unlock(&h->mu);
    return rc == 0 ? 0u : 258u; /* WAIT_OBJECT_0 : WAIT_TIMEOUT */
}

uint32_t f4_shim_WaitForSingleObjectEx(void *raw, uint32_t ms, int alertable) {
    (void)alertable;
    return f4_shim_WaitForSingleObject(raw, ms);
}

uint32_t f4_shim_WaitForMultipleObjects(uint32_t cnt, void *const *handles, int wait_all, uint32_t ms) {
    if (!handles || cnt == 0) return 0xffffffffu;
    if (wait_all) {
        for (uint32_t i = 0; i < cnt; ++i) {
            uint32_t r = f4_shim_WaitForSingleObject(handles[i], ms);
            if (r != 0) return r;
        }
        return 0;
    }
    return f4_shim_WaitForSingleObject(handles[0], ms);
}

/* ---- Threads ---- */
typedef struct F4ThreadCtx {
    uint32_t (*entry)(void *);
    void *arg;
    uint32_t ret;
} F4ThreadCtx;

static void thread_eh_trampoline(void *raw) {
    F4ThreadCtx *c = (F4ThreadCtx *)raw;
    if (c && c->entry) c->ret = c->entry(c->arg);
}

static void *thread_trampoline(void *p) {
    F4ThreadCtx *ctx = (F4ThreadCtx *)p;
    F4ThreadCtx local = *ctx;
    f4_rust_free(ctx);
    uint32_t exc = 0;
    int caught = f4_eh_try_invoke(thread_eh_trampoline, &local, &exc);
    if (caught) {
        fprintf(stderr, "[MacFO4] worker thread caught exception 0x%08x (fault_va=0x%llx) — isolated cleanly\n",
                exc, (unsigned long long)f4_eh_last_fault_va());
    }
    return (void *)(uintptr_t)local.ret;
}

void *f4_shim_CreateThread(void *sa, size_t stack, uint32_t (*fn)(void *), void *arg, uint32_t flags, uint32_t *tid_out) {
    (void)sa; (void)flags;
    F4WaitHandle *h = alloc_wait_handle(F4_HANDLE_THREAD);
    F4ThreadCtx *ctx = (F4ThreadCtx *)f4_rust_alloc(sizeof(F4ThreadCtx));
    if (!h || !ctx) return NULL;
    ctx->entry = fn;
    ctx->arg = arg;
    ctx->ret = 0;
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    size_t want_stack = stack > (8u * 1024u * 1024u) ? stack : (8u * 1024u * 1024u);
    pthread_attr_setstacksize(&attr, want_stack);
    int rc = pthread_create(&h->thread, &attr, thread_trampoline, ctx);
    pthread_attr_destroy(&attr);
    if (rc != 0) {
        f4_rust_free(ctx);
        f4_rust_free(h);
        return NULL;
    }
    if (tid_out) *tid_out = (uint32_t)(uintptr_t)h->thread;
    return h;
}

int f4_shim_SetThreadPriority(void *h, int prio) { (void)h; (void)prio; return 1; }
int f4_shim_TerminateThread(void *h, uint32_t code) { (void)h; (void)code; return 1; }

/* ---- VirtualAlloc / VirtualFree / VirtualProtect (Win32 Reserve/Commit semantics on 16KB ARM64 pages) ---- */
static size_t f4_page_size(void) {
    static size_t ps = 0;
    if (!ps) {
        long v = sysconf(_SC_PAGESIZE);
        ps = (v > 0) ? (size_t)v : 16384u;
    }
    return ps;
}

void *f4_shim_VirtualAlloc(void *addr, size_t size, uint32_t alloc_type, uint32_t prot) {
    size_t ps = f4_page_size();
    if (size == 0) size = ps;
    int mprot = PROT_READ | PROT_WRITE;
    if (prot == 0x01u /* PAGE_NOACCESS */ && (alloc_type & 0x1000u) == 0) {
        /* Reserve as RW so lazy anonymous pages are ready on Apple Silicon without extra traps */
        mprot = PROT_READ | PROT_WRITE;
    } else if (prot == 0x02u /* PAGE_READONLY */) {
        mprot = PROT_READ;
    }
    /* MEM_COMMIT (0x1000) without MEM_RESERVE (0x2000) inside an existing reservation:
     * DO NOT allocate a separate mmap — simply ensure the existing pages are RW and return addr! */
    if (addr != NULL && (alloc_type & 0x3000u) == 0x1000u) {
        uintptr_t base = (uintptr_t)addr & ~(uintptr_t)(ps - 1u);
        size_t len = (((uintptr_t)addr + size - base) + ps - 1u) & ~(ps - 1u);
        if (mprotect((void *)base, len, mprot) != 0) {
            fprintf(stderr, "[MacFO4 VirtualAlloc] MEM_COMMIT mprotect failed addr=%p size=%zu\n", addr, size);
            return NULL;
        }
        return addr;
    }
    size_t aligned = (size + ps - 1u) & ~(ps - 1u);
    /* Windows VirtualAlloc(NULL, ..., MEM_RESERVE) guarantees 64 KB (0x10000) alignment.
     * On macOS Apple Silicon, mmap() only guarantees 16 KB alignment; over-map and trim
     * so Scaleform SysAllocMapper / Havok / MemoryManager always get 64 KB-aligned bases! */
    if (addr == NULL && (alloc_type & 0x2000u)) {
        const size_t gran = 65536u;
        size_t extra = aligned + gran;
        void *raw = mmap(NULL, extra, mprot, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (raw == MAP_FAILED) return NULL;
        uintptr_t raw_u = (uintptr_t)raw;
        uintptr_t al_u = (raw_u + (gran - 1u)) & ~(uintptr_t)(gran - 1u);
        if (al_u > raw_u) {
            munmap((void *)raw_u, al_u - raw_u);
        }
        uintptr_t tail_start = al_u + aligned;
        uintptr_t raw_end = raw_u + extra;
        if (raw_end > tail_start) {
            munmap((void *)tail_start, raw_end - tail_start);
        }
        return (void *)al_u;
    }
    void *p = mmap(addr, aligned, mprot, MAP_PRIVATE | MAP_ANON, -1, 0);
    return p == MAP_FAILED ? NULL : p;
}

int f4_shim_VirtualFree(void *addr, size_t size, uint32_t free_type) {
    if (!addr) return 1;
    size_t ps = f4_page_size();
    /* MEM_DECOMMIT (0x4000): Windows callers (e.g. Scaleform HeapPT) decommit 4 KB / 8 KB
     * regions, while Apple Silicon hardware pages are 16 KB. NEVER round outward with
     * MADV_DONTNEED or it will zero live neighboring 4 KB/8 KB pages (such as Scaleform
     * HdrPage / FreeSeg headers) sharing the same 16 KB hardware page! Only advise the
     * strictly interior 16 KB-aligned subrange. */
    if (free_type == 0x4000u) {
        if (size >= ps) {
            uintptr_t inner_start = ((uintptr_t)addr + (ps - 1u)) & ~(uintptr_t)(ps - 1u);
            uintptr_t inner_end = ((uintptr_t)addr + size) & ~(uintptr_t)(ps - 1u);
            if (inner_end > inner_start) {
                madvise((void *)inner_start, inner_end - inner_start, MADV_DONTNEED);
            }
        }
        return 1;
    }
    if (size > 0) {
        uintptr_t inner_start = ((uintptr_t)addr + (ps - 1u)) & ~(uintptr_t)(ps - 1u);
        uintptr_t inner_end = ((uintptr_t)addr + size) & ~(uintptr_t)(ps - 1u);
        if (inner_end > inner_start) {
            munmap((void *)inner_start, inner_end - inner_start);
        }
    }
    return 1;
}

int f4_shim_VirtualProtect(void *addr, size_t size, uint32_t new_prot, uint32_t *old_prot) {
    if (old_prot) *old_prot = 0x04;
    if (!addr || size == 0) return 1;
    int mp = PROT_READ | PROT_WRITE;
    if (new_prot == 0x02) mp = PROT_READ;
    else if (new_prot == 0x01) mp = PROT_NONE;
    uintptr_t page = (uintptr_t)addr & ~4095ULL;
    size_t len = ((uintptr_t)addr + size - page + 4095u) & ~4095u;
    return mprotect((void *)page, len, mp) == 0 ? 1 : 0;
}

void *f4_shim_LocalAlloc(uint32_t flags, size_t bytes) {
    return (flags & 0x40u) ? f4_rust_calloc(1, bytes) : f4_rust_alloc(bytes);
}

void *f4_shim_LocalFree(void *p) {
    f4_rust_free(p);
    return NULL;
}

/* ---- CloseHandle (shared across WaitHandle and FileHandle) ---- */
extern int f4_fs_close_if_file_handle(void *h);

int f4_shim_CloseHandle(void *raw) {
    if (!raw || raw == (void *)(uintptr_t)-1) return 1;
    if (f4_fs_close_if_file_handle(raw)) return 1;
    F4WaitHandle *h = (F4WaitHandle *)raw;
    if (h->magic == F4_WAIT_MAGIC) {
        h->magic = 0;
        pthread_cond_destroy(&h->cv);
        pthread_mutex_destroy(&h->mu);
        f4_rust_free(h);
        return 1;
    }
    return 1;
}

/* ---- Dynamic module loading & system info ---- */
void *f4_shim_LoadLibraryA(const char *name) {
    if (!name) return NULL;
    return (void *)(uintptr_t)0xF4D11000ULL;
}

void *f4_shim_GetProcAddress(void *mod, const char *proc) {
    (void)mod;
    return f4_lookup_iat_shim_by_name(proc);
}

int f4_shim_FreeLibrary(void *mod) { (void)mod; return 1; }
void f4_shim_OutputDebugStringA(const char *s) { if (s) fprintf(stderr, "[f4_dbg] %s", s); }

void f4_shim_GetSystemInfo(void *out_raw) {
    if (!out_raw) return;
    struct {
        uint32_t oem_id, page_size;
        void *min_addr, *max_addr;
        uintptr_t proc_mask;
        uint32_t num_procs, proc_type, alloc_gran;
        uint16_t level, rev;
    } *si = out_raw;
    memset(si, 0, sizeof(*si));
    long ncpu = sysconf(_SC_NPROCESSORS_ONLN);
    si->page_size = 4096;
    si->alloc_gran = 65536;
    si->num_procs = (uint32_t)(ncpu > 0 ? ncpu : 8);
    si->proc_mask = (1ULL << (si->num_procs < 64 ? si->num_procs : 63)) - 1ULL;
}

int f4_shim_GlobalMemoryStatusEx(void *out_raw) {
    if (!out_raw) return 0;
    struct {
        uint32_t len, load;
        uint64_t total_phys, avail_phys, total_pf, avail_pf, total_virt, avail_virt, avail_ext;
    } *ms = out_raw;
    uint64_t memsize = 16ULL << 30;
    size_t sz = sizeof(memsize);
    sysctlbyname("hw.memsize", &memsize, &sz, NULL, 0);
    ms->load = 30;
    ms->total_phys = memsize;
    ms->avail_phys = (memsize * 7) / 10;
    ms->total_pf = memsize;
    ms->avail_pf = ms->avail_phys;
    ms->total_virt = 1ULL << 47;
    ms->avail_virt = 1ULL << 46;
    ms->avail_ext = 0;
    return 1;
}

int f4_shim_CoInitializeEx(void *res, uint32_t coinit) { (void)res; (void)coinit; return 0; }
void f4_shim_CoUninitialize(void) {}
int f4_shim_CoCreateInstance(const void *clsid, void *outer, uint32_t ctx, const void *riid, void **ppv) {
    (void)clsid; (void)outer; (void)ctx; (void)riid;
    if (ppv) *ppv = NULL;
    return 0;
}
