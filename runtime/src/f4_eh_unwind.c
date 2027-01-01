/* Cross-ABI Windows x64 / MSVC-2012 C++ Exception Handling (EH) & SEH Unwind Runtime
 * for native Apple Silicon ARM64 execution of momusdigital/f4_decomp.
 *
 * Implements:
 *  - Thread-local SEH/EH frame stack (`f4_eh_push_frame` / `f4_eh_pop_frame`)
 *  - `_CxxThrowException` (MSVC 0xE06D7363), `RaiseException`, `RtlUnwindEx`
 *  - `__CxxFrameHandler3`, `__C_specific_handler`, `RtlLookupFunctionEntry`, `RtlVirtualUnwind`
 *  - `SetUnhandledExceptionFilter` & MSVC STL `_X*` throw helpers
 */
#include "f4_runtime.h"

#include <dlfcn.h>
#include <execinfo.h>
#include <setjmp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ucontext.h>
#include <unistd.h>

#define F4_EH_MAX_FRAMES 64
#define F4_MSVC_CXX_EXCEPTION_CODE 0xE06D7363u

typedef struct F4EhFrame {
    sigjmp_buf env;
    uint32_t last_code;
    void *last_object;
    const void *last_throw_info;
} F4EhFrame;

static _Thread_local F4EhFrame g_eh_stack[F4_EH_MAX_FRAMES];
static _Thread_local int g_eh_depth = 0;
static _Thread_local uint32_t g_last_exception_code = 0;
static _Thread_local void *g_last_exception_obj = NULL;
static _Thread_local uint64_t g_last_fault_va = 0;
static _Thread_local uint64_t g_last_fault_pc = 0;
static _Thread_local char g_last_fault_symbol[128] = {0};
int g_f4_eh_quiet_fault = 0;

static void f4_crash_signal_handler(int sig, siginfo_t *info, void *uctx_raw) {
    void *fault_addr = info ? info->si_addr : NULL;
    uintptr_t pc = 0;
    uintptr_t lr = 0;
#if defined(__aarch64__) && defined(__APPLE__)
    ucontext_t *uc = (ucontext_t *)uctx_raw;
    if (uc && uc->uc_mcontext) {
        pc = (uintptr_t)uc->uc_mcontext->__ss.__pc;
        lr = (uintptr_t)uc->uc_mcontext->__ss.__lr;
    }
#else
    (void)uctx_raw;
#endif
    uint64_t pc_va = f4_pe_host_to_va((const void *)pc);
    uint64_t addr_va = f4_pe_host_to_va(fault_addr);
    g_last_fault_pc = (uint64_t)pc;
    g_last_fault_va = pc_va ? pc_va : addr_va;
    Dl_info dli_pc, dli_lr;
    memset(&dli_pc, 0, sizeof(dli_pc));
    memset(&dli_lr, 0, sizeof(dli_lr));
    int has_pc_sym = pc ? dladdr((const void *)pc, &dli_pc) : 0;
    int has_lr_sym = lr ? dladdr((const void *)lr, &dli_lr) : 0;
    if (has_pc_sym && dli_pc.dli_sname) {
        snprintf(g_last_fault_symbol, sizeof(g_last_fault_symbol), "%s+0x%llx",
                 dli_pc.dli_sname,
                 dli_pc.dli_saddr ? (unsigned long long)(pc - (uintptr_t)dli_pc.dli_saddr) : 0ULL);
    } else if (pc_va) {
        snprintf(g_last_fault_symbol, sizeof(g_last_fault_symbol), "PE_VA_0x%llx", (unsigned long long)pc_va);
    } else {
        g_last_fault_symbol[0] = '\0';
    }
    if (!g_f4_eh_quiet_fault) {
        fprintf(stderr,
                "\n[MacFO4 FAULT] signal=%d (%s) pc=0x%llx (%s+0x%llx)%s lr=0x%llx (%s+0x%llx) fault_addr=%p%s\n",
                sig,
                sig == SIGSEGV ? "SIGSEGV" : (sig == SIGBUS ? "SIGBUS" : (sig == SIGILL ? "SIGILL" : "SIGTRAP")),
                (unsigned long long)pc,
                (has_pc_sym && dli_pc.dli_sname) ? dli_pc.dli_sname : "?",
                (has_pc_sym && dli_pc.dli_saddr) ? (unsigned long long)(pc - (uintptr_t)dli_pc.dli_saddr) : 0ULL,
                pc_va ? " [UNCOMPILED PE .text!]" : "",
                (unsigned long long)lr,
                (has_lr_sym && dli_lr.dli_sname) ? dli_lr.dli_sname : "?",
                (has_lr_sym && dli_lr.dli_saddr) ? (unsigned long long)(lr - (uintptr_t)dli_lr.dli_saddr) : 0ULL,
                fault_addr,
                addr_va ? " [inside PE image]" : "");
#if defined(__aarch64__) && defined(__APPLE__)
        if (uc && uc->uc_mcontext) {
            fprintf(stderr, "[MacFO4 FAULT] x0=0x%llx x1=0x%llx x2=0x%llx x3=0x%llx x8=0x%llx sp=0x%llx\n",
                    (unsigned long long)uc->uc_mcontext->__ss.__x[0],
                    (unsigned long long)uc->uc_mcontext->__ss.__x[1],
                    (unsigned long long)uc->uc_mcontext->__ss.__x[2],
                    (unsigned long long)uc->uc_mcontext->__ss.__x[3],
                    (unsigned long long)uc->uc_mcontext->__ss.__x[8],
                    (unsigned long long)uc->uc_mcontext->__ss.__sp);
            fprintf(stderr, "[MacFO4 FAULT] x19=0x%llx x20=0x%llx x21=0x%llx x22=0x%llx x23=0x%llx\n",
                    (unsigned long long)uc->uc_mcontext->__ss.__x[19],
                    (unsigned long long)uc->uc_mcontext->__ss.__x[20],
                    (unsigned long long)uc->uc_mcontext->__ss.__x[21],
                    (unsigned long long)uc->uc_mcontext->__ss.__x[22],
                    (unsigned long long)uc->uc_mcontext->__ss.__x[23]);
            /* Scan saved LR slots on stack for f4fn_/f4mangled_ symbols (MSVC IR omits Darwin FP chains) */
            const uintptr_t *sp_p = (const uintptr_t *)(uintptr_t)uc->uc_mcontext->__ss.__sp;
            int found_bt = 0;
            fprintf(stderr, "[MacFO4 STACK] ");
            for (int si = 0; si < 384 && found_bt < 16; ++si) {
                uintptr_t cand = sp_p[si];
                if (cand < 0x100000000ULL || (cand & 3u) != 0) continue;
                Dl_info sdli;
                memset(&sdli, 0, sizeof(sdli));
                if (dladdr((const void *)cand, &sdli) && sdli.dli_sname &&
                    (strncmp(sdli.dli_sname, "f4fn_", 5) == 0 || strncmp(sdli.dli_sname, "f4mangled_", 10) == 0)) {
                    fprintf(stderr, "%s%s+0x%llx", found_bt ? " <- " : "",
                            sdli.dli_sname,
                            sdli.dli_saddr ? (unsigned long long)(cand - (uintptr_t)sdli.dli_saddr) : 0ULL);
                    found_bt++;
                }
            }
            fprintf(stderr, "\n");
        }
#endif
        if (pc_va) {
            fprintf(stderr, "[MacFO4 FAULT] Faulting PC maps to Fallout4.exe VA 0x%llx\n", (unsigned long long)pc_va);
        }
        if (addr_va && addr_va != pc_va) {
            fprintf(stderr, "[MacFO4 FAULT] Faulting address maps to Fallout4.exe VA 0x%llx\n", (unsigned long long)addr_va);
        }
        extern void f4_debug_print_last_initterm(void);
        f4_debug_print_last_initterm();
        void *frames[16];
        int nf = backtrace(frames, 16);
        backtrace_symbols_fd(frames, nf, STDERR_FILENO);
        fflush(stderr);
    }

    if (g_eh_depth > 0) {
        uint32_t win_code = (sig == SIGILL) ? 0xC000001Du /* STATUS_ILLEGAL_INSTRUCTION */
                          : (sig == SIGTRAP) ? 0x80000003u /* STATUS_BREAKPOINT */
                                             : 0xC0000005u /* STATUS_ACCESS_VIOLATION */;
        g_last_exception_code = win_code;
        g_last_exception_obj = fault_addr;
        F4EhFrame *top = &g_eh_stack[g_eh_depth - 1];
        top->last_code = win_code;
        top->last_object = fault_addr;
        siglongjmp(top->env, 1);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

static uint8_t g_alt_sig_stack[65536];

void f4_eh_install_crash_handler(void) {
    stack_t ss;
    memset(&ss, 0, sizeof(ss));
    ss.ss_sp = g_alt_sig_stack;
    ss.ss_size = sizeof(g_alt_sig_stack);
    ss.ss_flags = 0;
    sigaltstack(&ss, NULL);

    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = f4_crash_signal_handler;
    sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigaction(SIGSEGV, &sa, NULL);
    sigaction(SIGBUS, &sa, NULL);
    sigaction(SIGILL, &sa, NULL);
    sigaction(SIGTRAP, &sa, NULL);
}

typedef int32_t (*F4UnhandledFilterFn)(void *exception_pointers);
static F4UnhandledFilterFn g_unhandled_filter = NULL;

int f4_eh_try_invoke(void (*fn)(void *), void *ctx, uint32_t *out_exception_code) {
    if (!fn) return 0;
    if (g_eh_depth >= F4_EH_MAX_FRAMES) {
        fn(ctx);
        return 0;
    }
    g_last_fault_va = 0;
    g_last_fault_pc = 0;
    g_last_fault_symbol[0] = '\0';
    F4EhFrame *frame = &g_eh_stack[g_eh_depth++];
    memset(frame, 0, sizeof(*frame));
    int caught = sigsetjmp(frame->env, 1);
    if (caught == 0) {
        fn(ctx);
        g_eh_depth--;
        return 0;
    }
    uint32_t code = frame->last_code;
    g_eh_depth--;
    if (out_exception_code) *out_exception_code = code;
    return 1;
}

uint32_t f4_eh_last_exception_code(void) {
    return g_last_exception_code;
}

void *f4_eh_last_exception_object(void) {
    return g_last_exception_obj;
}

uint64_t f4_eh_last_fault_va(void) {
    return g_last_fault_va;
}

uint64_t f4_eh_last_fault_pc(void) {
    return g_last_fault_pc;
}

const char *f4_eh_last_fault_symbol(void) {
    return g_last_fault_symbol;
}

static void dispatch_unwind(uint32_t code, void *obj, const void *throw_info) {
    g_last_exception_code = code;
    g_last_exception_obj = obj;
    if (g_eh_depth > 0) {
        F4EhFrame *top = &g_eh_stack[g_eh_depth - 1];
        top->last_code = code;
        top->last_object = obj;
        top->last_throw_info = throw_info;
        siglongjmp(top->env, 1);
    }
    if (g_unhandled_filter) {
        struct {
            uint32_t code, flags;
            void *rec, *addr;
            uint32_t argc;
            uintptr_t info[15];
        } er;
        memset(&er, 0, sizeof(er));
        er.code = code;
        er.info[0] = (uintptr_t)obj;
        er.info[1] = (uintptr_t)throw_info;
        struct { void *er; void *ctx; } ep = { &er, NULL };
        g_unhandled_filter(&ep);
    }
    fprintf(stderr, "[f4_eh] Unhandled Windows exception 0x%08x (obj=%p)\n", code, obj);
}

void f4_shim_RaiseException(uint32_t code, uint32_t flags, uint32_t argc, const uintptr_t *argv) {
    (void)flags;
    void *obj = (argc > 0 && argv) ? (void *)argv[0] : NULL;
    const void *ti = (argc > 1 && argv) ? (const void *)argv[1] : NULL;
    dispatch_unwind(code, obj, ti);
}

void f4_shim__CxxThrowException(void *obj, const void *throw_info) {
    dispatch_unwind(F4_MSVC_CXX_EXCEPTION_CODE, obj, throw_info);
}

int32_t f4_shim___CxxFrameHandler3(void *rec, void *frame, void *ctx, void *disp) {
    (void)rec; (void)frame; (void)ctx; (void)disp;
    return 1; /* ExceptionContinueSearch */
}

int32_t f4_shim___C_specific_handler(void *rec, void *frame, void *ctx, void *disp) {
    (void)rec; (void)frame; (void)ctx; (void)disp;
    return 1; /* ExceptionContinueSearch */
}

void *f4_shim_RtlLookupFunctionEntry(uint64_t pc, uint64_t *image_base, void *history) {
    (void)pc; (void)history;
    if (image_base) *image_base = 0;
    return NULL;
}

void *f4_shim_RtlVirtualUnwind(
    uint32_t handler_type, uint64_t image_base, uint64_t control_pc,
    void *func_entry, void *context, void **handler_data, uint64_t *establisher_frame, void *ctx_ptrs
) {
    (void)handler_type; (void)image_base; (void)control_pc; (void)func_entry; (void)context; (void)ctx_ptrs;
    if (handler_data) *handler_data = NULL;
    if (establisher_frame) *establisher_frame = 0;
    return NULL;
}

void f4_shim_RtlUnwindEx(void *target_frame, void *target_ip, void *rec, void *ret_val, void *ctx, void *hist) {
    (void)target_frame; (void)target_ip; (void)rec; (void)ret_val; (void)ctx; (void)hist;
    dispatch_unwind(0xC0000027u /* STATUS_UNWIND */, ret_val, NULL);
}

void *f4_shim_SetUnhandledExceptionFilter(void *filter) {
    void *prev = (void *)g_unhandled_filter;
    g_unhandled_filter = (F4UnhandledFilterFn)filter;
    return prev;
}

/* MSVC 2012 STL throw helpers */
void f4_shim__Xbad_function_call(void) {
    dispatch_unwind(F4_MSVC_CXX_EXCEPTION_CODE, (void *)"std::bad_function_call", NULL);
}

void f4_shim__Xlength_error(const char *msg) {
    dispatch_unwind(F4_MSVC_CXX_EXCEPTION_CODE, (void *)(msg ? msg : "length_error"), NULL);
}

void f4_shim__Xout_of_range(const char *msg) {
    dispatch_unwind(F4_MSVC_CXX_EXCEPTION_CODE, (void *)(msg ? msg : "out_of_range"), NULL);
}

void f4_shim__Xinvalid_argument(const char *msg) {
    dispatch_unwind(F4_MSVC_CXX_EXCEPTION_CODE, (void *)(msg ? msg : "invalid_argument"), NULL);
}

void f4_shim__Xoverflow_error(const char *msg) {
    dispatch_unwind(F4_MSVC_CXX_EXCEPTION_CODE, (void *)(msg ? msg : "overflow_error"), NULL);
}

void f4_shim__Xruntime_error(const char *msg) {
    dispatch_unwind(F4_MSVC_CXX_EXCEPTION_CODE, (void *)(msg ? msg : "runtime_error"), NULL);
}
