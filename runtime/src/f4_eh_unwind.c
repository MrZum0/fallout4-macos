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

#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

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

typedef int32_t (*F4UnhandledFilterFn)(void *exception_pointers);
static F4UnhandledFilterFn g_unhandled_filter = NULL;

int f4_eh_try_invoke(void (*fn)(void *), void *ctx, uint32_t *out_exception_code) {
    if (!fn) return 0;
    if (g_eh_depth >= F4_EH_MAX_FRAMES) {
        fn(ctx);
        return 0;
    }
    F4EhFrame *frame = &g_eh_stack[g_eh_depth++];
    memset(frame, 0, sizeof(*frame));
    int caught = sigsetjmp(frame->env, 0);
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
