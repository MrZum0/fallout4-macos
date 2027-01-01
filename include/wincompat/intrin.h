#pragma once
/* Complete MSVC-compatible 128-bit SIMD union + ARM64 NEON/LLVM-vector implementation
 * covering ALL intrinsics used across all 27,045 source files and headers of momusdigital/f4_decomp
 * (including Havok hkPlanarPrelude.h and DirectXMath). */
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <math.h>

typedef float __v4sf __attribute__((__vector_size__(16), __aligned__(16)));
typedef double __v2df __attribute__((__vector_size__(16), __aligned__(16)));
typedef int __v4si __attribute__((__vector_size__(16), __aligned__(16)));
typedef unsigned int __v4su __attribute__((__vector_size__(16), __aligned__(16)));
typedef short __v8hi __attribute__((__vector_size__(16), __aligned__(16)));
typedef unsigned short __v8hu __attribute__((__vector_size__(16), __aligned__(16)));
typedef signed char __v16qi __attribute__((__vector_size__(16), __aligned__(16)));
typedef unsigned char __v16qu __attribute__((__vector_size__(16), __aligned__(16)));
typedef long long __v2di __attribute__((__vector_size__(16), __aligned__(16)));
typedef unsigned long long __v2du __attribute__((__vector_size__(16), __aligned__(16)));

typedef union __attribute__((__aligned__(16))) __m128 {
    float m128_f32[4];
    uint64_t m128_u64[2];
    int8_t m128_i8[16];
    int16_t m128_i16[8];
    int32_t m128_i32[4];
    int64_t m128_i64[2];
    uint8_t m128_u8[16];
    uint16_t m128_u16[8];
    uint32_t m128_u32[4];
    __v4sf _v;
} __m128;

typedef union __attribute__((__aligned__(16))) __m128d {
    double m128d_f64[2];
    uint64_t m128d_u64[2];
    __v2df _v;
} __m128d;

typedef union __attribute__((__aligned__(16))) __m128i {
    int8_t m128i_i8[16];
    int16_t m128i_i16[8];
    int32_t m128i_i32[4];
    int64_t m128i_i64[2];
    uint8_t m128i_u8[16];
    uint16_t m128i_u16[8];
    uint32_t m128i_u32[4];
    uint64_t m128i_u64[2];
    __v2di _v;
} __m128i;

static __inline __m128 _f4_v4sf(__v4sf v) { __m128 r; r._v = v; return r; }
static __inline __m128d _f4_v2df(__v2df v) { __m128d r; r._v = v; return r; }
static __inline __m128i _f4_v2di(__v2di v) { __m128i r; r._v = v; return r; }

#define _MM_SHUFFLE(z, y, x, w) (((z) << 6) | ((y) << 4) | ((x) << 2) | (w))
#define _MM_SHUFFLE2(x, y) (((x) << 1) | (y))
#define _MM_HINT_T0 1
#define _MM_HINT_T1 2
#define _MM_HINT_T2 3
#define _MM_HINT_NTA 0

#ifdef __cplusplus
extern "C" {
#endif
void *f4_get_teb(void);
uint64_t f4_read_gs_qword(uint32_t offset);

long _InterlockedIncrement(volatile long *p);
long _InterlockedDecrement(volatile long *p);
long _InterlockedExchange(volatile long *p, long v);
long _InterlockedExchangeAdd(volatile long *p, long v);
long _InterlockedCompareExchange(volatile long *p, long exch, long cmp);
long _InterlockedOr(volatile long *p, long v);
long _InterlockedAnd(volatile long *p, long v);
long _InterlockedXor(volatile long *p, long v);
short _InterlockedIncrement16(volatile short *p);
short _InterlockedDecrement16(volatile short *p);
short _InterlockedCompareExchange16(volatile short *p, short exch, short cmp);
char _InterlockedCompareExchange8(volatile char *p, char exch, char cmp);
long long _InterlockedIncrement64(volatile long long *p);
long long _InterlockedDecrement64(volatile long long *p);
long long _InterlockedExchange64(volatile long long *p, long long v);
long long _InterlockedExchangeAdd64(volatile long long *p, long long v);
long long _InterlockedCompareExchange64(volatile long long *p, long long exch, long long cmp);
long long _InterlockedOr64(volatile long long *p, long long v);
long long _InterlockedAnd64(volatile long long *p, long long v);
void *_InterlockedExchangePointer(void *volatile *p, void *v);
void *_InterlockedCompareExchangePointer(void *volatile *p, void *exch, void *cmp);
unsigned char _InterlockedCompareExchange128(volatile long long *dst, long long hi, long long lo, long long *cmp);
void _ReadWriteBarrier(void);
void _ReadBarrier(void);
void _WriteBarrier(void);
void __debugbreak(void);
void __fastfail(unsigned int c);
void *_ReturnAddress(void);
void *_AddressOfReturnAddress(void);
unsigned char _BitScanForward(unsigned long *idx, unsigned long mask);
unsigned char _BitScanReverse(unsigned long *idx, unsigned long mask);
unsigned char _BitScanForward64(unsigned long *idx, unsigned long long mask);
unsigned char _BitScanReverse64(unsigned long *idx, unsigned long long mask);
unsigned int _rotl(unsigned int v, int s);
unsigned int _rotr(unsigned int v, int s);
unsigned long long _rotl64(unsigned long long v, int s);
unsigned long long _rotr64(unsigned long long v, int s);
unsigned short _byteswap_ushort(unsigned short v);
unsigned long _byteswap_ulong(unsigned long v);
unsigned long long _byteswap_uint64(unsigned long long v);
unsigned long long _umul128(unsigned long long a, unsigned long long b, unsigned long long *hi);
unsigned int __popcnt(unsigned int v);
#ifdef __cplusplus
}
#endif

static __inline void _mm_mfence(void) { __atomic_thread_fence(__ATOMIC_SEQ_CST); }
static __inline void _mm_sfence(void) { __atomic_thread_fence(__ATOMIC_RELEASE); }
static __inline void _mm_lfence(void) { __atomic_thread_fence(__ATOMIC_ACQUIRE); }
static __inline void _mm_pause(void) { __asm__ __volatile__("yield"); }
static __inline void __nop(void) { __asm__ __volatile__("nop"); }
static __inline uint64_t __rdtsc(void) {
    uint64_t v = 0;
    __asm__ __volatile__("mrs %0, cntvct_el0" : "=r"(v));
    return v;
}
static __inline uint64_t __readgsqword(unsigned long offset) { return f4_read_gs_qword((uint32_t)offset); }
static __inline void __cpuid(int info[4], int leaf) {
    info[0] = 0x1; info[1] = 0x756e6547; info[2] = 0x6c65746e; info[3] = 0x49656e69;
    if (leaf == 1) { info[0] = 0x000306A9; info[1] = 0x00100800; info[2] = 0x7FBAE3FF; info[3] = 0xBFEBFBFF; }
}
static __inline void __cpuidex(int info[4], int leaf, int subleaf) { (void)subleaf; __cpuid(info, leaf); }
static __inline unsigned int _mm_popcnt_u32(unsigned int v) { return (unsigned int)__builtin_popcount(v); }
static __inline unsigned long long _mm_popcnt_u64(unsigned long long v) { return (unsigned long long)__builtin_popcountll(v); }
static __inline void __stosb(unsigned char *dst, unsigned char val, size_t cnt) { memset(dst, val, cnt); }
static __inline void __movsb(unsigned char *dst, const unsigned char *src, size_t cnt) { memcpy(dst, src, cnt); }
#ifndef _F4_MM_PREFETCH_DEFINED
#define _F4_MM_PREFETCH_DEFINED 1
static __inline void _mm_prefetch(const char *p, int hint) { (void)hint; __builtin_prefetch(p, 0, 3); }
#endif
static __inline unsigned int _mm_getcsr(void) { return 0x1f80u; }
static __inline void _mm_setcsr(unsigned int v) { (void)v; }

/* ---- Single-precision SSE ---- */
static __inline __m128 _mm_setzero_ps(void) { return _f4_v4sf((__v4sf){0.0f, 0.0f, 0.0f, 0.0f}); }
static __inline __m128 _mm_set_ps(float d, float c, float b, float a) { return _f4_v4sf((__v4sf){a, b, c, d}); }
static __inline __m128 _mm_setr_ps(float a, float b, float c, float d) { return _f4_v4sf((__v4sf){a, b, c, d}); }
static __inline __m128 _mm_set1_ps(float a) { return _f4_v4sf((__v4sf){a, a, a, a}); }
static __inline __m128 _mm_set_ps1(float a) { return _f4_v4sf((__v4sf){a, a, a, a}); }
static __inline __m128 _mm_set_ss(float a) { return _f4_v4sf((__v4sf){a, 0.0f, 0.0f, 0.0f}); }
static __inline __m128 _mm_load_ps(const float *p) { __m128 r; memcpy(&r, p, 16); return r; }
static __inline __m128 _mm_loadu_ps(const float *p) { __m128 r; memcpy(&r, p, 16); return r; }
static __inline __m128 _mm_load_ss(const float *p) { return _f4_v4sf((__v4sf){*p, 0.0f, 0.0f, 0.0f}); }
static __inline __m128 _mm_load1_ps(const float *p) { float v = *p; return _f4_v4sf((__v4sf){v, v, v, v}); }
static __inline __m128 _mm_load_ps1(const float *p) { float v = *p; return _f4_v4sf((__v4sf){v, v, v, v}); }
static __inline void _mm_store_ps(float *p, __m128 a) { memcpy(p, &a, 16); }
static __inline void _mm_storeu_ps(float *p, __m128 a) { memcpy(p, &a, 16); }
static __inline void _mm_stream_ps(float *p, __m128 a) { memcpy(p, &a, 16); }
static __inline void _mm_store_ss(float *p, __m128 a) { *p = a.m128_f32[0]; }
static __inline float _mm_cvtss_f32(__m128 a) { return a.m128_f32[0]; }

static __inline __m128 _mm_add_ps(__m128 a, __m128 b) { return _f4_v4sf(a._v + b._v); }
static __inline __m128 _mm_sub_ps(__m128 a, __m128 b) { return _f4_v4sf(a._v - b._v); }
static __inline __m128 _mm_mul_ps(__m128 a, __m128 b) { return _f4_v4sf(a._v * b._v); }
static __inline __m128 _mm_div_ps(__m128 a, __m128 b) { return _f4_v4sf(a._v / b._v); }
static __inline __m128 _mm_add_ss(__m128 a, __m128 b) { a.m128_f32[0] += b.m128_f32[0]; return a; }
static __inline __m128 _mm_sub_ss(__m128 a, __m128 b) { a.m128_f32[0] -= b.m128_f32[0]; return a; }
static __inline __m128 _mm_mul_ss(__m128 a, __m128 b) { a.m128_f32[0] *= b.m128_f32[0]; return a; }
static __inline __m128 _mm_div_ss(__m128 a, __m128 b) { a.m128_f32[0] /= b.m128_f32[0]; return a; }
static __inline __m128 _mm_sqrt_ps(__m128 a) { return _mm_setr_ps(sqrtf(a.m128_f32[0]), sqrtf(a.m128_f32[1]), sqrtf(a.m128_f32[2]), sqrtf(a.m128_f32[3])); }
static __inline __m128 _mm_sqrt_ss(__m128 a) { a.m128_f32[0] = sqrtf(a.m128_f32[0]); return a; }
static __inline __m128 _mm_rsqrt_ps(__m128 a) { return _mm_setr_ps(1.0f/sqrtf(a.m128_f32[0]), 1.0f/sqrtf(a.m128_f32[1]), 1.0f/sqrtf(a.m128_f32[2]), 1.0f/sqrtf(a.m128_f32[3])); }
static __inline __m128 _mm_rcp_ps(__m128 a) { return _mm_setr_ps(1.0f/a.m128_f32[0], 1.0f/a.m128_f32[1], 1.0f/a.m128_f32[2], 1.0f/a.m128_f32[3]); }
static __inline __m128 _mm_min_ps(__m128 a, __m128 b) { return _mm_setr_ps(a.m128_f32[0]<b.m128_f32[0]?a.m128_f32[0]:b.m128_f32[0], a.m128_f32[1]<b.m128_f32[1]?a.m128_f32[1]:b.m128_f32[1], a.m128_f32[2]<b.m128_f32[2]?a.m128_f32[2]:b.m128_f32[2], a.m128_f32[3]<b.m128_f32[3]?a.m128_f32[3]:b.m128_f32[3]); }
static __inline __m128 _mm_max_ps(__m128 a, __m128 b) { return _mm_setr_ps(a.m128_f32[0]>b.m128_f32[0]?a.m128_f32[0]:b.m128_f32[0], a.m128_f32[1]>b.m128_f32[1]?a.m128_f32[1]:b.m128_f32[1], a.m128_f32[2]>b.m128_f32[2]?a.m128_f32[2]:b.m128_f32[2], a.m128_f32[3]>b.m128_f32[3]?a.m128_f32[3]:b.m128_f32[3]); }
static __inline __m128 _mm_min_ss(__m128 a, __m128 b) { a.m128_f32[0] = a.m128_f32[0] < b.m128_f32[0] ? a.m128_f32[0] : b.m128_f32[0]; return a; }
static __inline __m128 _mm_max_ss(__m128 a, __m128 b) { a.m128_f32[0] = a.m128_f32[0] > b.m128_f32[0] ? a.m128_f32[0] : b.m128_f32[0]; return a; }
static __inline __m128 _mm_hadd_ps(__m128 a, __m128 b) { return _mm_setr_ps(a.m128_f32[0]+a.m128_f32[1], a.m128_f32[2]+a.m128_f32[3], b.m128_f32[0]+b.m128_f32[1], b.m128_f32[2]+b.m128_f32[3]); }

static __inline __m128 _mm_and_ps(__m128 a, __m128 b) { return _f4_v4sf((__v4sf)((__v4su)a._v & (__v4su)b._v)); }
static __inline __m128 _mm_andnot_ps(__m128 a, __m128 b) { return _f4_v4sf((__v4sf)((~(__v4su)a._v) & (__v4su)b._v)); }
static __inline __m128 _mm_or_ps(__m128 a, __m128 b) { return _f4_v4sf((__v4sf)((__v4su)a._v | (__v4su)b._v)); }
static __inline __m128 _mm_xor_ps(__m128 a, __m128 b) { return _f4_v4sf((__v4sf)((__v4su)a._v ^ (__v4su)b._v)); }

static __inline __m128 _mm_cmpeq_ps(__m128 a, __m128 b) { return _f4_v4sf((__v4sf)(a._v == b._v)); }
static __inline __m128 _mm_cmpneq_ps(__m128 a, __m128 b) { return _f4_v4sf((__v4sf)(a._v != b._v)); }
static __inline __m128 _mm_cmplt_ps(__m128 a, __m128 b) { return _f4_v4sf((__v4sf)(a._v < b._v)); }
static __inline __m128 _mm_cmple_ps(__m128 a, __m128 b) { return _f4_v4sf((__v4sf)(a._v <= b._v)); }
static __inline __m128 _mm_cmpgt_ps(__m128 a, __m128 b) { return _f4_v4sf((__v4sf)(a._v > b._v)); }
static __inline __m128 _mm_cmpge_ps(__m128 a, __m128 b) { return _f4_v4sf((__v4sf)(a._v >= b._v)); }
static __inline __m128 _mm_cmpnlt_ps(__m128 a, __m128 b) { return _f4_v4sf((__v4sf)(~(a._v < b._v))); }
static __inline __m128 _mm_cmpord_ps(__m128 a, __m128 b) { return _f4_v4sf((__v4sf)((a._v == a._v) & (b._v == b._v))); }
#define _mm_cmp_ps(a, b, imm) ((imm)==0?_mm_cmpeq_ps(a,b):(imm)==1?_mm_cmplt_ps(a,b):(imm)==2?_mm_cmple_ps(a,b):(imm)==4?_mm_cmpneq_ps(a,b):(imm)==5?_mm_cmpnlt_ps(a,b):_mm_cmpgt_ps(a,b))

static __inline int _mm_ucomieq_ss(__m128 a, __m128 b) { return a.m128_f32[0] == b.m128_f32[0]; }
static __inline int _mm_ucomineq_ss(__m128 a, __m128 b) { return a.m128_f32[0] != b.m128_f32[0]; }
static __inline int _mm_ucomilt_ss(__m128 a, __m128 b) { return a.m128_f32[0] < b.m128_f32[0]; }
static __inline int _mm_ucomile_ss(__m128 a, __m128 b) { return a.m128_f32[0] <= b.m128_f32[0]; }
static __inline int _mm_ucomigt_ss(__m128 a, __m128 b) { return a.m128_f32[0] > b.m128_f32[0]; }
static __inline int _mm_ucomige_ss(__m128 a, __m128 b) { return a.m128_f32[0] >= b.m128_f32[0]; }
static __inline int _mm_comilt_ss(__m128 a, __m128 b) { return a.m128_f32[0] < b.m128_f32[0]; }
static __inline int _mm_comigt_ss(__m128 a, __m128 b) { return a.m128_f32[0] > b.m128_f32[0]; }
static __inline int _mm_comige_ss(__m128 a, __m128 b) { return a.m128_f32[0] >= b.m128_f32[0]; }

static __inline int _mm_movemask_ps(__m128 a) {
    return (int)(((a.m128_u32[0] >> 31) & 1u) | (((a.m128_u32[1] >> 31) & 1u) << 1) |
                 (((a.m128_u32[2] >> 31) & 1u) << 2) | (((a.m128_u32[3] >> 31) & 1u) << 3));
}
static __inline __m128 _mm_unpacklo_ps(__m128 a, __m128 b) { return _mm_setr_ps(a.m128_f32[0], b.m128_f32[0], a.m128_f32[1], b.m128_f32[1]); }
static __inline __m128 _mm_unpackhi_ps(__m128 a, __m128 b) { return _mm_setr_ps(a.m128_f32[2], b.m128_f32[2], a.m128_f32[3], b.m128_f32[3]); }
static __inline __m128 _mm_movelh_ps(__m128 a, __m128 b) { return _mm_setr_ps(a.m128_f32[0], a.m128_f32[1], b.m128_f32[0], b.m128_f32[1]); }
static __inline __m128 _mm_movehl_ps(__m128 a, __m128 b) { return _mm_setr_ps(b.m128_f32[2], b.m128_f32[3], a.m128_f32[2], a.m128_f32[3]); }
static __inline __m128 _mm_move_ss(__m128 a, __m128 b) { a.m128_f32[0] = b.m128_f32[0]; return a; }
#define _mm_shuffle_ps(a, b, imm) __extension__ ({ __m128 _a = (a), _b = (b); _mm_setr_ps(_a.m128_f32[(imm)&3], _a.m128_f32[((imm)>>2)&3], _b.m128_f32[((imm)>>4)&3], _b.m128_f32[((imm)>>6)&3]); })

/* ---- Double-precision SSE2 ---- */
static __inline __m128d _mm_setzero_pd(void) { return _f4_v2df((__v2df){0.0, 0.0}); }
static __inline __m128d _mm_set1_pd(double a) { return _f4_v2df((__v2df){a, a}); }
static __inline __m128d _mm_set_pd(double b, double a) { return _f4_v2df((__v2df){a, b}); }
static __inline __m128d _mm_setr_pd(double a, double b) { return _f4_v2df((__v2df){a, b}); }
static __inline __m128d _mm_load_pd(const double *p) { __m128d r; memcpy(&r, p, 16); return r; }
static __inline __m128d _mm_loadu_pd(const double *p) { __m128d r; memcpy(&r, p, 16); return r; }
static __inline __m128d _mm_load_sd(const double *p) { return _f4_v2df((__v2df){*p, 0.0}); }
static __inline __m128d _mm_load1_pd(const double *p) { double v = *p; return _f4_v2df((__v2df){v, v}); }
static __inline void _mm_store_pd(double *p, __m128d a) { memcpy(p, &a, 16); }
static __inline void _mm_storeu_pd(double *p, __m128d a) { memcpy(p, &a, 16); }
static __inline void _mm_stream_pd(double *p, __m128d a) { memcpy(p, &a, 16); }
static __inline void _mm_store_sd(double *p, __m128d a) { *p = a.m128d_f64[0]; }
static __inline double _mm_cvtsd_f64(__m128d a) { return a.m128d_f64[0]; }
static __inline __m128d _mm_add_pd(__m128d a, __m128d b) { return _f4_v2df(a._v + b._v); }
static __inline __m128d _mm_sub_pd(__m128d a, __m128d b) { return _f4_v2df(a._v - b._v); }
static __inline __m128d _mm_mul_pd(__m128d a, __m128d b) { return _f4_v2df(a._v * b._v); }
static __inline __m128d _mm_div_pd(__m128d a, __m128d b) { return _f4_v2df(a._v / b._v); }
static __inline __m128d _mm_add_sd(__m128d a, __m128d b) { a.m128d_f64[0] += b.m128d_f64[0]; return a; }
static __inline __m128d _mm_sub_sd(__m128d a, __m128d b) { a.m128d_f64[0] -= b.m128d_f64[0]; return a; }
static __inline __m128d _mm_mul_sd(__m128d a, __m128d b) { a.m128d_f64[0] *= b.m128d_f64[0]; return a; }
static __inline __m128d _mm_div_sd(__m128d a, __m128d b) { a.m128d_f64[0] /= b.m128d_f64[0]; return a; }
static __inline __m128d _mm_sqrt_pd(__m128d a) { return _mm_setr_pd(sqrt(a.m128d_f64[0]), sqrt(a.m128d_f64[1])); }
static __inline __m128d _mm_sqrt_sd(__m128d a, __m128d b) { a.m128d_f64[0] = sqrt(b.m128d_f64[0]); return a; }
static __inline __m128d _mm_min_pd(__m128d a, __m128d b) { return _mm_setr_pd(a.m128d_f64[0]<b.m128d_f64[0]?a.m128d_f64[0]:b.m128d_f64[0], a.m128d_f64[1]<b.m128d_f64[1]?a.m128d_f64[1]:b.m128d_f64[1]); }
static __inline __m128d _mm_max_pd(__m128d a, __m128d b) { return _mm_setr_pd(a.m128d_f64[0]>b.m128d_f64[0]?a.m128d_f64[0]:b.m128d_f64[0], a.m128d_f64[1]>b.m128d_f64[1]?a.m128d_f64[1]:b.m128d_f64[1]); }
static __inline __m128d _mm_min_sd(__m128d a, __m128d b) { a.m128d_f64[0] = a.m128d_f64[0] < b.m128d_f64[0] ? a.m128d_f64[0] : b.m128d_f64[0]; return a; }
static __inline __m128d _mm_max_sd(__m128d a, __m128d b) { a.m128d_f64[0] = a.m128d_f64[0] > b.m128d_f64[0] ? a.m128d_f64[0] : b.m128d_f64[0]; return a; }
static __inline __m128d _mm_and_pd(__m128d a, __m128d b) { return _f4_v2df((__v2df)((__v2du)a._v & (__v2du)b._v)); }
static __inline __m128d _mm_andnot_pd(__m128d a, __m128d b) { return _f4_v2df((__v2df)((~(__v2du)a._v) & (__v2du)b._v)); }
static __inline __m128d _mm_or_pd(__m128d a, __m128d b) { return _f4_v2df((__v2df)((__v2du)a._v | (__v2du)b._v)); }
static __inline __m128d _mm_xor_pd(__m128d a, __m128d b) { return _f4_v2df((__v2df)((__v2du)a._v ^ (__v2du)b._v)); }
static __inline __m128d _mm_cmpeq_pd(__m128d a, __m128d b) { return _f4_v2df((__v2df)(a._v == b._v)); }
static __inline __m128d _mm_cmpneq_pd(__m128d a, __m128d b) { return _f4_v2df((__v2df)(a._v != b._v)); }
static __inline __m128d _mm_cmplt_pd(__m128d a, __m128d b) { return _f4_v2df((__v2df)(a._v < b._v)); }
static __inline __m128d _mm_cmple_pd(__m128d a, __m128d b) { return _f4_v2df((__v2df)(a._v <= b._v)); }
static __inline __m128d _mm_cmpgt_pd(__m128d a, __m128d b) { return _f4_v2df((__v2df)(a._v > b._v)); }
static __inline __m128d _mm_cmpge_pd(__m128d a, __m128d b) { return _f4_v2df((__v2df)(a._v >= b._v)); }
static __inline __m128d _mm_cmpnlt_pd(__m128d a, __m128d b) { return _f4_v2df((__v2df)(~(a._v < b._v))); }
static __inline __m128d _mm_cmpord_pd(__m128d a, __m128d b) { return _f4_v2df((__v2df)((a._v == a._v) & (b._v == b._v))); }
static __inline int _mm_ucomieq_sd(__m128d a, __m128d b) { return a.m128d_f64[0] == b.m128d_f64[0]; }
static __inline int _mm_ucomineq_sd(__m128d a, __m128d b) { return a.m128d_f64[0] != b.m128d_f64[0]; }
static __inline int _mm_ucomilt_sd(__m128d a, __m128d b) { return a.m128d_f64[0] < b.m128d_f64[0]; }
static __inline int _mm_ucomile_sd(__m128d a, __m128d b) { return a.m128d_f64[0] <= b.m128d_f64[0]; }
static __inline int _mm_ucomigt_sd(__m128d a, __m128d b) { return a.m128d_f64[0] > b.m128d_f64[0]; }
static __inline int _mm_ucomige_sd(__m128d a, __m128d b) { return a.m128d_f64[0] >= b.m128d_f64[0]; }
static __inline int _mm_movemask_pd(__m128d a) { return (int)(((a.m128d_u64[0]>>63)&1ULL) | (((a.m128d_u64[1]>>63)&1ULL)<<1)); }
static __inline __m128d _mm_unpacklo_pd(__m128d a, __m128d b) { return _mm_setr_pd(a.m128d_f64[0], b.m128d_f64[0]); }
static __inline __m128d _mm_unpackhi_pd(__m128d a, __m128d b) { return _mm_setr_pd(a.m128d_f64[1], b.m128d_f64[1]); }
static __inline __m128d _mm_move_sd(__m128d a, __m128d b) { a.m128d_f64[0] = b.m128d_f64[0]; return a; }
#define _mm_shuffle_pd(a, b, imm) __extension__ ({ __m128d _a = (a), _b = (b); _mm_setr_pd(_a.m128d_f64[(imm)&1], _b.m128d_f64[((imm)>>1)&1]); })

/* ---- Casts & Conversions ---- */
static __inline __m128 _mm_castsi128_ps(__m128i a) { return _f4_v4sf((__v4sf)a._v); }
static __inline __m128i _mm_castps_si128(__m128 a) { return _f4_v2di((__v2di)a._v); }
static __inline __m128d _mm_castps_pd(__m128 a) { return _f4_v2df((__v2df)a._v); }
static __inline __m128 _mm_castpd_ps(__m128d a) { return _f4_v4sf((__v4sf)a._v); }
static __inline __m128i _mm_castpd_si128(__m128d a) { return _f4_v2di((__v2di)a._v); }
static __inline __m128d _mm_castsi128_pd(__m128i a) { return _f4_v2df((__v2df)a._v); }
static __inline __m128 _mm_cvtepi32_ps(__m128i a) { return _mm_setr_ps((float)a.m128i_i32[0],(float)a.m128i_i32[1],(float)a.m128i_i32[2],(float)a.m128i_i32[3]); }
static __inline __m128d _mm_cvtepi32_pd(__m128i a) { return _mm_setr_pd((double)a.m128i_i32[0], (double)a.m128i_i32[1]); }
static __inline __m128i _mm_cvttps_epi32(__m128 a) { return _f4_v2di((__v2di)(__v4si){(int)a.m128_f32[0],(int)a.m128_f32[1],(int)a.m128_f32[2],(int)a.m128_f32[3]}); }
static __inline __m128i _mm_cvtps_epi32(__m128 a) { return _f4_v2di((__v2di)(__v4si){(int)lrintf(a.m128_f32[0]),(int)lrintf(a.m128_f32[1]),(int)lrintf(a.m128_f32[2]),(int)lrintf(a.m128_f32[3])}); }
static __inline __m128i _mm_cvttpd_epi32(__m128d a) { return _f4_v2di((__v2di)(__v4si){(int)a.m128d_f64[0], (int)a.m128d_f64[1], 0, 0}); }
static __inline int _mm_cvttsd_si32(__m128d a) { return (int)a.m128d_f64[0]; }
static __inline __m128d _mm_cvtps_pd(__m128 a) { return _mm_setr_pd((double)a.m128_f32[0], (double)a.m128_f32[1]); }
static __inline __m128 _mm_cvtpd_ps(__m128d a) { return _mm_setr_ps((float)a.m128d_f64[0], (float)a.m128d_f64[1], 0.0f, 0.0f); }
static __inline __m128 _mm_cvtsd_ss(__m128 a, __m128d b) { a.m128_f32[0] = (float)b.m128d_f64[0]; return a; }
static __inline __m128d _mm_cvtss_sd(__m128d a, __m128 b) { a.m128d_f64[0] = (double)b.m128_f32[0]; return a; }
static __inline int _mm_cvtt_ss2si(__m128 a) { return (int)a.m128_f32[0]; }
static __inline __m128 _mm_cvtsi32_ss(__m128 a, int b) { a.m128_f32[0] = (float)b; return a; }
static __inline __m128 _mm_cvt_si2ss(__m128 a, int b) { a.m128_f32[0] = (float)b; return a; }
static __inline __m128d _mm_cvtsi32_sd(__m128d a, int b) { a.m128d_f64[0] = (double)b; return a; }

/* ---- Integer SSE2 / SSSE3 / SSE4.1 ---- */
static __inline __m128i _mm_setzero_si128(void) { return _f4_v2di((__v2di){0, 0}); }
static __inline __m128i _mm_set1_epi32(int a) { return _f4_v2di((__v2di)(__v4si){a, a, a, a}); }
static __inline __m128i _mm_set1_epi16(short a) { return _f4_v2di((__v2di)(__v8hi){a,a,a,a,a,a,a,a}); }
static __inline __m128i _mm_set1_epi8(char a) { return _f4_v2di((__v2di)(__v16qi){a,a,a,a,a,a,a,a,a,a,a,a,a,a,a,a}); }
static __inline __m128i _mm_set_epi32(int d, int c, int b, int a) { return _f4_v2di((__v2di)(__v4si){a, b, c, d}); }
static __inline __m128i _mm_setr_epi32(int a, int b, int c, int d) { return _f4_v2di((__v2di)(__v4si){a, b, c, d}); }
static __inline __m128i _mm_set_epi64x(long long b, long long a) { return _f4_v2di((__v2di){a, b}); }
static __inline __m128i _mm_cvtsi32_si128(int a) { return _f4_v2di((__v2di)(__v4si){a, 0, 0, 0}); }
static __inline int _mm_cvtsi128_si32(__m128i a) { return a.m128i_i32[0]; }
static __inline long long _mm_cvtsi128_si64(__m128i a) { return a.m128i_i64[0]; }
static __inline __m128i _mm_load_si128(const __m128i *p) { __m128i r; memcpy(&r, p, 16); return r; }
static __inline __m128i _mm_loadu_si128(const __m128i *p) { __m128i r; memcpy(&r, p, 16); return r; }
static __inline __m128i _mm_loadl_epi64(const __m128i *p) { long long v; memcpy(&v, p, 8); return _f4_v2di((__v2di){v, 0}); }
static __inline void _mm_store_si128(__m128i *p, __m128i a) { memcpy(p, &a, 16); }
static __inline void _mm_storeu_si128(__m128i *p, __m128i a) { memcpy(p, &a, 16); }
static __inline void _mm_stream_si128(__m128i *p, __m128i a) { memcpy(p, &a, 16); }
static __inline void _mm_stream_si32(int *p, int a) { *p = a; }
static __inline void _mm_storel_epi64(__m128i *p, __m128i a) { memcpy(p, &a.m128i_i64[0], 8); }
static __inline __m128i _mm_move_epi64(__m128i a) { return _f4_v2di((__v2di){a.m128i_i64[0], 0}); }

static __inline __m128i _mm_and_si128(__m128i a, __m128i b) { return _f4_v2di(a._v & b._v); }
static __inline __m128i _mm_andnot_si128(__m128i a, __m128i b) { return _f4_v2di((~a._v) & b._v); }
static __inline __m128i _mm_or_si128(__m128i a, __m128i b) { return _f4_v2di(a._v | b._v); }
static __inline __m128i _mm_xor_si128(__m128i a, __m128i b) { return _f4_v2di(a._v ^ b._v); }
static __inline int _mm_testz_si128(__m128i a, __m128i b) { __m128i r = _mm_and_si128(a, b); return (r.m128i_u64[0] | r.m128i_u64[1]) == 0; }

static __inline __m128i _mm_add_epi8(__m128i a, __m128i b) { return _f4_v2di((__v2di)((__v16qi)a._v + (__v16qi)b._v)); }
static __inline __m128i _mm_add_epi16(__m128i a, __m128i b) { return _f4_v2di((__v2di)((__v8hi)a._v + (__v8hi)b._v)); }
static __inline __m128i _mm_sub_epi16(__m128i a, __m128i b) { return _f4_v2di((__v2di)((__v8hi)a._v - (__v8hi)b._v)); }
static __inline __m128i _mm_add_epi32(__m128i a, __m128i b) { return _f4_v2di((__v2di)((__v4si)a._v + (__v4si)b._v)); }
static __inline __m128i _mm_sub_epi32(__m128i a, __m128i b) { return _f4_v2di((__v2di)((__v4si)a._v - (__v4si)b._v)); }
static __inline __m128i _mm_add_epi64(__m128i a, __m128i b) { return _f4_v2di(a._v + b._v); }
static __inline __m128i _mm_sub_epi64(__m128i a, __m128i b) { return _f4_v2di(a._v - b._v); }
static __inline __m128i _mm_mullo_epi32(__m128i a, __m128i b) { return _f4_v2di((__v2di)((__v4si)a._v * (__v4si)b._v)); }
static __inline __m128i _mm_mul_epu32(__m128i a, __m128i b) {
    return _f4_v2di((__v2di)(__v2du){(uint64_t)a.m128i_u32[0] * b.m128i_u32[0], (uint64_t)a.m128i_u32[2] * b.m128i_u32[2]});
}
static __inline __m128i _mm_adds_epi16(__m128i a, __m128i b) {
    __m128i r; for (int i = 0; i < 8; ++i) { int s = (int)a.m128i_i16[i] + b.m128i_i16[i]; r.m128i_i16[i] = (int16_t)(s>32767?32767:(s<-32768?-32768:s)); } return r;
}
static __inline __m128i _mm_subs_epi16(__m128i a, __m128i b) {
    __m128i r; for (int i = 0; i < 8; ++i) { int s = (int)a.m128i_i16[i] - b.m128i_i16[i]; r.m128i_i16[i] = (int16_t)(s>32767?32767:(s<-32768?-32768:s)); } return r;
}
static __inline __m128i _mm_adds_epu16(__m128i a, __m128i b) {
    __m128i r; for (int i = 0; i < 8; ++i) { uint32_t s = (uint32_t)a.m128i_u16[i] + b.m128i_u16[i]; r.m128i_u16[i] = (uint16_t)(s>65535u?65535u:s); } return r;
}
static __inline __m128i _mm_subs_epu16(__m128i a, __m128i b) {
    __m128i r; for (int i = 0; i < 8; ++i) { r.m128i_u16[i] = a.m128i_u16[i] > b.m128i_u16[i] ? (uint16_t)(a.m128i_u16[i] - b.m128i_u16[i]) : 0u; } return r;
}
static __inline __m128i _mm_min_epi16(__m128i a, __m128i b) { __m128i r; for (int i = 0; i < 8; ++i) r.m128i_i16[i] = a.m128i_i16[i] < b.m128i_i16[i] ? a.m128i_i16[i] : b.m128i_i16[i]; return r; }
static __inline __m128i _mm_max_epi16(__m128i a, __m128i b) { __m128i r; for (int i = 0; i < 8; ++i) r.m128i_i16[i] = a.m128i_i16[i] > b.m128i_i16[i] ? a.m128i_i16[i] : b.m128i_i16[i]; return r; }
static __inline __m128i _mm_min_epu8(__m128i a, __m128i b) { __m128i r; for (int i = 0; i < 16; ++i) r.m128i_u8[i] = a.m128i_u8[i] < b.m128i_u8[i] ? a.m128i_u8[i] : b.m128i_u8[i]; return r; }
static __inline __m128i _mm_cmpeq_epi8(__m128i a, __m128i b) { return _f4_v2di((__v2di)((__v16qi)a._v == (__v16qi)b._v)); }
static __inline __m128i _mm_cmpgt_epi16(__m128i a, __m128i b) { return _f4_v2di((__v2di)((__v8hi)a._v > (__v8hi)b._v)); }
static __inline __m128i _mm_cmpeq_epi32(__m128i a, __m128i b) { return _f4_v2di((__v2di)((__v4si)a._v == (__v4si)b._v)); }
static __inline __m128i _mm_cmpgt_epi32(__m128i a, __m128i b) { return _f4_v2di((__v2di)((__v4si)a._v > (__v4si)b._v)); }
static __inline __m128i _mm_cmplt_epi32(__m128i a, __m128i b) { return _f4_v2di((__v2di)((__v4si)a._v < (__v4si)b._v)); }
static __inline int _mm_movemask_epi8(__m128i a) {
    int m = 0; for (int i = 0; i < 16; ++i) m |= ((a.m128i_u8[i] >> 7) & 1) << i; return m;
}
static __inline __m128i _mm_slli_epi16(__m128i a, int c) {
    if (c < 0 || c >= 16) return _mm_setzero_si128();
    __m128i r; for (int i = 0; i < 8; ++i) r.m128i_u16[i] = (uint16_t)(a.m128i_u16[i] << c); return r;
}
static __inline __m128i _mm_srli_epi16(__m128i a, int c) {
    if (c < 0 || c >= 16) return _mm_setzero_si128();
    __m128i r; for (int i = 0; i < 8; ++i) r.m128i_u16[i] = (uint16_t)(a.m128i_u16[i] >> c); return r;
}
static __inline __m128i _mm_srai_epi16(__m128i a, int c) {
    int s = c > 15 ? 15 : (c < 0 ? 0 : c);
    __m128i r; for (int i = 0; i < 8; ++i) r.m128i_i16[i] = (int16_t)(a.m128i_i16[i] >> s); return r;
}
static __inline __m128i _mm_slli_epi32(__m128i a, int c) {
    if (c < 0 || c >= 32) return _mm_setzero_si128();
    __m128i r; for (int i = 0; i < 4; ++i) r.m128i_u32[i] = a.m128i_u32[i] << c; return r;
}
static __inline __m128i _mm_srli_epi32(__m128i a, int c) {
    if (c < 0 || c >= 32) return _mm_setzero_si128();
    __m128i r; for (int i = 0; i < 4; ++i) r.m128i_u32[i] = a.m128i_u32[i] >> c; return r;
}
static __inline __m128i _mm_srai_epi32(__m128i a, int c) {
    int s = c > 31 ? 31 : (c < 0 ? 0 : c);
    __m128i r; for (int i = 0; i < 4; ++i) r.m128i_i32[i] = a.m128i_i32[i] >> s; return r;
}
static __inline __m128i _mm_slli_epi64(__m128i a, int c) {
    if (c < 0 || c >= 64) return _mm_setzero_si128();
    __m128i r; r.m128i_u64[0] = a.m128i_u64[0] << c; r.m128i_u64[1] = a.m128i_u64[1] << c; return r;
}
static __inline __m128i _mm_srli_epi64(__m128i a, int c) {
    if (c < 0 || c >= 64) return _mm_setzero_si128();
    __m128i r; r.m128i_u64[0] = a.m128i_u64[0] >> c; r.m128i_u64[1] = a.m128i_u64[1] >> c; return r;
}
static __inline __m128i _mm_slli_si128(__m128i a, int imm) {
    __m128i r = _mm_setzero_si128();
    if (imm >= 0 && imm < 16) memcpy(r.m128i_u8 + imm, a.m128i_u8, (size_t)(16 - imm));
    return r;
}
static __inline __m128i _mm_srli_si128(__m128i a, int imm) {
    __m128i r = _mm_setzero_si128();
    if (imm >= 0 && imm < 16) memcpy(r.m128i_u8, a.m128i_u8 + imm, (size_t)(16 - imm));
    return r;
}
#define _mm_shuffle_epi32(a, imm) __extension__ ({ __m128i _a = (a); _mm_setr_epi32(_a.m128i_i32[(imm)&3], _a.m128i_i32[((imm)>>2)&3], _a.m128i_i32[((imm)>>4)&3], _a.m128i_i32[((imm)>>6)&3]); })
#define _mm_shufflelo_epi16(a, imm) __extension__ ({ __m128i _a = (a), _r = _a; _r.m128i_i16[0]=_a.m128i_i16[(imm)&3]; _r.m128i_i16[1]=_a.m128i_i16[((imm)>>2)&3]; _r.m128i_i16[2]=_a.m128i_i16[((imm)>>4)&3]; _r.m128i_i16[3]=_a.m128i_i16[((imm)>>6)&3]; _r; })
static __inline __m128i _mm_shuffle_epi8(__m128i a, __m128i b) {
    __m128i r; for (int i = 0; i < 16; ++i) r.m128i_u8[i] = (b.m128i_u8[i] & 0x80) ? 0 : a.m128i_u8[b.m128i_u8[i] & 0x0f]; return r;
}
static __inline __m128i _mm_insert_epi16(__m128i a, int val, int imm) { a.m128i_i16[imm & 7] = (int16_t)val; return a; }
static __inline int _mm_extract_epi16(__m128i a, int imm) { return (int)a.m128i_u16[imm & 7]; }
static __inline __m128i _mm_unpacklo_epi8(__m128i a, __m128i b) { __m128i r; for (int i = 0; i < 8; ++i) { r.m128i_u8[i*2]=a.m128i_u8[i]; r.m128i_u8[i*2+1]=b.m128i_u8[i]; } return r; }
static __inline __m128i _mm_unpackhi_epi8(__m128i a, __m128i b) { __m128i r; for (int i = 0; i < 8; ++i) { r.m128i_u8[i*2]=a.m128i_u8[i+8]; r.m128i_u8[i*2+1]=b.m128i_u8[i+8]; } return r; }
static __inline __m128i _mm_unpacklo_epi16(__m128i a, __m128i b) { __m128i r; for (int i = 0; i < 4; ++i) { r.m128i_u16[i*2]=a.m128i_u16[i]; r.m128i_u16[i*2+1]=b.m128i_u16[i]; } return r; }
static __inline __m128i _mm_unpackhi_epi16(__m128i a, __m128i b) { __m128i r; for (int i = 0; i < 4; ++i) { r.m128i_u16[i*2]=a.m128i_u16[i+4]; r.m128i_u16[i*2+1]=b.m128i_u16[i+4]; } return r; }
static __inline __m128i _mm_unpacklo_epi32(__m128i a, __m128i b) { return _mm_setr_epi32(a.m128i_i32[0], b.m128i_i32[0], a.m128i_i32[1], b.m128i_i32[1]); }
static __inline __m128i _mm_unpackhi_epi32(__m128i a, __m128i b) { return _mm_setr_epi32(a.m128i_i32[2], b.m128i_i32[2], a.m128i_i32[3], b.m128i_i32[3]); }
static __inline __m128i _mm_unpacklo_epi64(__m128i a, __m128i b) { return _f4_v2di((__v2di){a.m128i_i64[0], b.m128i_i64[0]}); }
static __inline __m128i _mm_unpackhi_epi64(__m128i a, __m128i b) { return _f4_v2di((__v2di){a.m128i_i64[1], b.m128i_i64[1]}); }
static __inline __m128i _mm_packs_epi32(__m128i a, __m128i b) {
    __m128i r;
    for (int i = 0; i < 4; ++i) { int x = a.m128i_i32[i]; r.m128i_i16[i] = (int16_t)(x>32767?32767:(x<-32768?-32768:x)); }
    for (int i = 0; i < 4; ++i) { int x = b.m128i_i32[i]; r.m128i_i16[i+4] = (int16_t)(x>32767?32767:(x<-32768?-32768:x)); }
    return r;
}
static __inline __m128i _mm_packus_epi16(__m128i a, __m128i b) {
    __m128i r;
    for (int i = 0; i < 8; ++i) { int x = a.m128i_i16[i]; r.m128i_u8[i] = (uint8_t)(x>255?255:(x<0?0:x)); }
    for (int i = 0; i < 8; ++i) { int x = b.m128i_i16[i]; r.m128i_u8[i+8] = (uint8_t)(x>255?255:(x<0?0:x)); }
    return r;
}
static __inline __m128i _mm_sad_epu8(__m128i a, __m128i b) {
    uint64_t s0 = 0, s1 = 0;
    for (int i = 0; i < 8; ++i) s0 += (uint64_t)(a.m128i_u8[i] > b.m128i_u8[i] ? a.m128i_u8[i] - b.m128i_u8[i] : b.m128i_u8[i] - a.m128i_u8[i]);
    for (int i = 8; i < 16; ++i) s1 += (uint64_t)(a.m128i_u8[i] > b.m128i_u8[i] ? a.m128i_u8[i] - b.m128i_u8[i] : b.m128i_u8[i] - a.m128i_u8[i]);
    return _f4_v2di((__v2di)(__v2du){s0, s1});
}
