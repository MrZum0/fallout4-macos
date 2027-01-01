#pragma once
#include <intrin.h>
#include <math.h>
#ifndef XM_PERMUTE_PS
#define XM_PERMUTE_PS(v, c) _mm_shuffle_ps((v), (v), (c))
#endif
namespace DirectX {
static constexpr uint32_t XM_SWIZZLE_X = 0;
static constexpr uint32_t XM_SWIZZLE_Y = 1;
static constexpr uint32_t XM_SWIZZLE_Z = 2;
static constexpr uint32_t XM_SWIZZLE_W = 3;
static constexpr uint32_t XM_PERMUTE_0X = 0;
static constexpr uint32_t XM_PERMUTE_0Y = 1;
static constexpr uint32_t XM_PERMUTE_0Z = 2;
static constexpr uint32_t XM_PERMUTE_0W = 3;
static constexpr uint32_t XM_PERMUTE_1X = 4;
static constexpr uint32_t XM_PERMUTE_1Y = 5;
static constexpr uint32_t XM_PERMUTE_1Z = 6;
static constexpr uint32_t XM_PERMUTE_1W = 7;
typedef __m128 XMVECTOR;
typedef const XMVECTOR FXMVECTOR;
typedef const XMVECTOR GXMVECTOR;
typedef const XMVECTOR HXMVECTOR;
typedef const XMVECTOR &CXMVECTOR;
union alignas(16) XMVECTORF32 { float f[4]; XMVECTOR v; operator XMVECTOR() const { return v; } };
union alignas(16) XMVECTORI32 { int32_t i[4]; XMVECTOR v; operator XMVECTOR() const { return v; } };
union alignas(16) XMVECTORU32 { uint32_t u[4]; XMVECTOR v; operator XMVECTOR() const { return v; } };
union alignas(16) XMVECTORU8 { uint8_t u[16]; XMVECTOR v; operator XMVECTOR() const { return v; } };
struct XMFLOAT2 { float x, y; };
struct alignas(16) XMFLOAT2A : XMFLOAT2 {};
struct XMFLOAT3 { float x, y, z; };
struct alignas(16) XMFLOAT3A : XMFLOAT3 {};
struct XMFLOAT4 { float x, y, z, w; };
struct alignas(16) XMFLOAT4A : XMFLOAT4 {};
struct XMFLOAT3X3 { float m[3][3]; };
struct XMFLOAT3X4 { float m[3][4]; };
struct alignas(16) XMFLOAT3X4A : XMFLOAT3X4 {};
struct XMFLOAT4X4 { float m[4][4]; };
struct alignas(16) XMFLOAT4X4A : XMFLOAT4X4 {};
struct XMMATRIX {
    XMVECTOR r[4];
    XMMATRIX() = default;
    XMMATRIX(FXMVECTOR r0, FXMVECTOR r1, FXMVECTOR r2, CXMVECTOR r3) { r[0]=r0; r[1]=r1; r[2]=r2; r[3]=r3; }
    XMMATRIX(float m00,float m01,float m02,float m03,float m10,float m11,float m12,float m13,
             float m20,float m21,float m22,float m23,float m30,float m31,float m32,float m33) {
        r[0]=_mm_setr_ps(m00,m01,m02,m03); r[1]=_mm_setr_ps(m10,m11,m12,m13);
        r[2]=_mm_setr_ps(m20,m21,m22,m23); r[3]=_mm_setr_ps(m30,m31,m32,m33);
    }
};
typedef XMMATRIX FXMMATRIX;
typedef const XMMATRIX &CXMMATRIX;

static const XMVECTORF32 g_XMZero       = { { 0.0f, 0.0f, 0.0f, 0.0f } };
static const XMVECTORF32 g_XMOne        = { { 1.0f, 1.0f, 1.0f, 1.0f } };
static const XMVECTORF32 g_XMNegOne     = { { -1.0f, -1.0f, -1.0f, -1.0f } };
static const XMVECTORF32 g_XMOneHalf    = { { 0.5f, 0.5f, 0.5f, 0.5f } };
static const XMVECTORF32 g_XMIdentityR0 = { { 1.0f, 0.0f, 0.0f, 0.0f } };
static const XMVECTORF32 g_XMIdentityR1 = { { 0.0f, 1.0f, 0.0f, 0.0f } };
static const XMVECTORF32 g_XMIdentityR2 = { { 0.0f, 0.0f, 1.0f, 0.0f } };
static const XMVECTORF32 g_XMIdentityR3 = { { 0.0f, 0.0f, 0.0f, 1.0f } };
static const XMVECTORF32 g_XMInfinity   = { { __builtin_inff(), __builtin_inff(), __builtin_inff(), __builtin_inff() } };
static const XMVECTORF32 g_XMPi         = { { 3.141592654f, 3.141592654f, 3.141592654f, 3.141592654f } };
static const XMVECTORF32 g_XMTwoPi      = { { 6.283185307f, 6.283185307f, 6.283185307f, 6.283185307f } };
static const XMVECTORF32 g_XMHalfPi     = { { 1.570796327f, 1.570796327f, 1.570796327f, 1.570796327f } };
static const XMVECTORU32 g_XMMask3      = { { 0xFFFFFFFFu, 0xFFFFFFFFu, 0xFFFFFFFFu, 0x00000000u } };
static const XMVECTORU32 g_XMMaskX      = { { 0xFFFFFFFFu, 0x00000000u, 0x00000000u, 0x00000000u } };
static const XMVECTORU32 g_XMMaskY      = { { 0x00000000u, 0xFFFFFFFFu, 0x00000000u, 0x00000000u } };
static const XMVECTORU32 g_XMMaskZ      = { { 0x00000000u, 0x00000000u, 0xFFFFFFFFu, 0x00000000u } };
static const XMVECTORU32 g_XMMaskW      = { { 0x00000000u, 0x00000000u, 0x00000000u, 0xFFFFFFFFu } };
static const XMVECTORU32 g_XMSelect1110 = { { 0xFFFFFFFFu, 0xFFFFFFFFu, 0xFFFFFFFFu, 0x00000000u } };
static const XMVECTORU32 g_XMSelect1000 = { { 0xFFFFFFFFu, 0x00000000u, 0x00000000u, 0x00000000u } };
static const XMVECTORU32 g_XMSelect0100 = { { 0x00000000u, 0xFFFFFFFFu, 0x00000000u, 0x00000000u } };
static const XMVECTORU32 g_XMSelect0010 = { { 0x00000000u, 0x00000000u, 0xFFFFFFFFu, 0x00000000u } };
static const XMVECTORU32 g_XMSelect0001 = { { 0x00000000u, 0x00000000u, 0x00000000u, 0xFFFFFFFFu } };
static const XMVECTORU32 g_XMAbsMask    = { { 0x7FFFFFFFu, 0x7FFFFFFFu, 0x7FFFFFFFu, 0x7FFFFFFFu } };
static const XMVECTORU32 g_XMNegateZero = { { 0x80000000u, 0x80000000u, 0x80000000u, 0x80000000u } };
static const XMVECTORU32 g_XMNegativeZero = { { 0x80000000u, 0x80000000u, 0x80000000u, 0x80000000u } };

static inline void XMScalarSinCos(float *pSin, float *pCos, float Value) {
    if (pSin) *pSin = sinf(Value);
    if (pCos) *pCos = cosf(Value);
}
static inline void XMScalarSinCosEst(float *pSin, float *pCos, float Value) { XMScalarSinCos(pSin, pCos, Value); }
static inline float XMScalarModAngle(float Value) {
    Value = fmodf(Value + 3.141592654f, 6.283185307f);
    return Value < 0.0f ? Value + 3.141592654f : Value - 3.141592654f;
}
static inline XMVECTOR XMVectorZero() { return _mm_setzero_ps(); }
static inline XMVECTOR XMVectorSplatOne() { return _mm_set1_ps(1.0f); }
static inline XMVECTOR XMVectorSet(float x, float y, float z, float w) { return _mm_setr_ps(x, y, z, w); }
static inline XMVECTOR XMVectorReplicate(float v) { return _mm_set1_ps(v); }
static inline XMVECTOR XMVectorReplicateInt(uint32_t v) { union { uint32_t u; float f; } c; c.u = v; return _mm_set1_ps(c.f); }
static inline XMVECTOR XMVectorReciprocal(FXMVECTOR v) { return _mm_div_ps(_mm_set1_ps(1.0f), v); }
static inline XMVECTOR XMVectorReciprocalEst(FXMVECTOR v) { return _mm_rcp_ps(v); }
static inline XMVECTOR XMVectorSqrt(FXMVECTOR v) { return _mm_sqrt_ps(v); }
static inline XMVECTOR XMVectorSqrtEst(FXMVECTOR v) { return _mm_sqrt_ps(v); }
static inline XMVECTOR XMVectorReciprocalSqrt(FXMVECTOR v) { return _mm_div_ps(_mm_set1_ps(1.0f), _mm_sqrt_ps(v)); }
static inline XMVECTOR XMVectorReciprocalSqrtEst(FXMVECTOR v) { return _mm_rsqrt_ps(v); }
static inline XMVECTOR XMVector2LengthSq(FXMVECTOR v) { return _mm_set1_ps(v.m128_f32[0]*v.m128_f32[0] + v.m128_f32[1]*v.m128_f32[1]); }
static inline XMVECTOR XMVector3LengthSq(FXMVECTOR v) { return _mm_set1_ps(v.m128_f32[0]*v.m128_f32[0] + v.m128_f32[1]*v.m128_f32[1] + v.m128_f32[2]*v.m128_f32[2]); }
static inline XMVECTOR XMVector4LengthSq(FXMVECTOR v) { return _mm_set1_ps(v.m128_f32[0]*v.m128_f32[0] + v.m128_f32[1]*v.m128_f32[1] + v.m128_f32[2]*v.m128_f32[2] + v.m128_f32[3]*v.m128_f32[3]); }
static inline XMVECTOR XMVector3LengthEst(FXMVECTOR v) { return _mm_sqrt_ps(XMVector3LengthSq(v)); }
static inline XMVECTOR XMVector3NormalizeEst(FXMVECTOR v) { return _mm_mul_ps(v, XMVectorReciprocalSqrtEst(XMVector3LengthSq(v))); }
static inline XMVECTOR XMVectorClamp(FXMVECTOR v, FXMVECTOR lo, FXMVECTOR hi) { return _mm_min_ps(_mm_max_ps(v, lo), hi); }
static inline XMVECTOR XMVectorSaturate(FXMVECTOR v) { return XMVectorClamp(v, _mm_setzero_ps(), _mm_set1_ps(1.0f)); }
static inline XMVECTOR XMVectorLerp(FXMVECTOR v0, FXMVECTOR v1, float t) { return _mm_add_ps(v0, _mm_mul_ps(_mm_sub_ps(v1, v0), _mm_set1_ps(t))); }
static inline XMVECTOR XMVectorEqual(FXMVECTOR a, FXMVECTOR b) { return _mm_cmpeq_ps(a, b); }
static inline XMVECTOR XMVectorGreater(FXMVECTOR a, FXMVECTOR b) { return _mm_cmpgt_ps(a, b); }
static inline XMVECTOR XMVectorLess(FXMVECTOR a, FXMVECTOR b) { return _mm_cmplt_ps(a, b); }
static inline XMVECTOR XMVectorGreaterOrEqual(FXMVECTOR a, FXMVECTOR b) { return _mm_cmpge_ps(a, b); }
static inline XMVECTOR XMVectorLessOrEqual(FXMVECTOR a, FXMVECTOR b) { return _mm_cmple_ps(a, b); }
static inline XMVECTOR XMVectorMergeXY(FXMVECTOR a, FXMVECTOR b) { return _mm_unpacklo_ps(a, b); }
static inline XMVECTOR XMVectorMergeZW(FXMVECTOR a, FXMVECTOR b) { return _mm_unpackhi_ps(a, b); }
template <uint32_t E0, uint32_t E1, uint32_t E2, uint32_t E3>
static inline XMVECTOR XMVectorSwizzle(FXMVECTOR v) { return _mm_setr_ps(v.m128_f32[E0&3], v.m128_f32[E1&3], v.m128_f32[E2&3], v.m128_f32[E3&3]); }
template <uint32_t P0, uint32_t P1, uint32_t P2, uint32_t P3>
static inline XMVECTOR XMVectorPermute(FXMVECTOR a, FXMVECTOR b) {
    float arr[8] = { a.m128_f32[0], a.m128_f32[1], a.m128_f32[2], a.m128_f32[3], b.m128_f32[0], b.m128_f32[1], b.m128_f32[2], b.m128_f32[3] };
    return _mm_setr_ps(arr[P0&7], arr[P1&7], arr[P2&7], arr[P3&7]);
}
static inline XMVECTOR XMVectorSplatX(FXMVECTOR v) { return _mm_set1_ps(v.m128_f32[0]); }
static inline XMVECTOR XMVectorSplatY(FXMVECTOR v) { return _mm_set1_ps(v.m128_f32[1]); }
static inline XMVECTOR XMVectorSplatZ(FXMVECTOR v) { return _mm_set1_ps(v.m128_f32[2]); }
static inline XMVECTOR XMVectorSplatW(FXMVECTOR v) { return _mm_set1_ps(v.m128_f32[3]); }
static inline XMVECTOR XMVectorAdd(FXMVECTOR a, FXMVECTOR b) { return _mm_add_ps(a, b); }
static inline XMVECTOR XMVectorSubtract(FXMVECTOR a, FXMVECTOR b) { return _mm_sub_ps(a, b); }
static inline XMVECTOR XMVectorMultiply(FXMVECTOR a, FXMVECTOR b) { return _mm_mul_ps(a, b); }
static inline XMVECTOR XMVectorDivide(FXMVECTOR a, FXMVECTOR b) { return _mm_div_ps(a, b); }
static inline XMVECTOR XMVectorMultiplyAdd(FXMVECTOR a, FXMVECTOR b, FXMVECTOR c) { return _mm_add_ps(_mm_mul_ps(a, b), c); }
static inline XMVECTOR XMVectorNegativeMultiplySubtract(FXMVECTOR a, FXMVECTOR b, FXMVECTOR c) { return _mm_sub_ps(c, _mm_mul_ps(a, b)); }
static inline XMVECTOR XMVectorScale(FXMVECTOR v, float s) { return _mm_mul_ps(v, _mm_set1_ps(s)); }
static inline XMVECTOR XMVectorNegate(FXMVECTOR v) { return _mm_sub_ps(_mm_setzero_ps(), v); }
static inline XMVECTOR XMVectorAbs(FXMVECTOR v) { return _mm_setr_ps(fabsf(v.m128_f32[0]), fabsf(v.m128_f32[1]), fabsf(v.m128_f32[2]), fabsf(v.m128_f32[3])); }
static inline XMVECTOR XMVectorMin(FXMVECTOR a, FXMVECTOR b) { return _mm_min_ps(a, b); }
static inline XMVECTOR XMVectorMax(FXMVECTOR a, FXMVECTOR b) { return _mm_max_ps(a, b); }
static inline XMVECTOR XMVectorAndInt(FXMVECTOR a, FXMVECTOR b) { return _mm_and_ps(a, b); }
static inline XMVECTOR XMVectorAndCInt(FXMVECTOR a, FXMVECTOR b) { return _mm_andnot_ps(b, a); }
static inline XMVECTOR XMVectorOrInt(FXMVECTOR a, FXMVECTOR b) { return _mm_or_ps(a, b); }
static inline XMVECTOR XMVectorXorInt(FXMVECTOR a, FXMVECTOR b) { return _mm_xor_ps(a, b); }
static inline XMVECTOR XMVectorSelect(FXMVECTOR v1, FXMVECTOR v2, FXMVECTOR ctrl) {
    return _mm_or_ps(_mm_andnot_ps(ctrl, v1), _mm_and_ps(v2, ctrl));
}
static inline XMVECTOR XMVector3Dot(FXMVECTOR a, FXMVECTOR b) {
    XMVECTOR m = _mm_mul_ps(a, b);
    return _mm_set1_ps(m.m128_f32[0] + m.m128_f32[1] + m.m128_f32[2]);
}
static inline XMVECTOR XMVector4Dot(FXMVECTOR a, FXMVECTOR b) {
    XMVECTOR m = _mm_mul_ps(a, b);
    return _mm_set1_ps(m.m128_f32[0] + m.m128_f32[1] + m.m128_f32[2] + m.m128_f32[3]);
}
static inline XMVECTOR XMVector3Cross(FXMVECTOR a, FXMVECTOR b) {
    return _mm_setr_ps(a.m128_f32[1]*b.m128_f32[2]-a.m128_f32[2]*b.m128_f32[1],
                       a.m128_f32[2]*b.m128_f32[0]-a.m128_f32[0]*b.m128_f32[2],
                       a.m128_f32[0]*b.m128_f32[1]-a.m128_f32[1]*b.m128_f32[0], 0.0f);
}
static inline XMVECTOR XMVector3Length(FXMVECTOR v) {
    float l = sqrtf(v.m128_f32[0]*v.m128_f32[0] + v.m128_f32[1]*v.m128_f32[1] + v.m128_f32[2]*v.m128_f32[2]);
    return _mm_set1_ps(l);
}
static inline XMVECTOR XMVector3Normalize(FXMVECTOR v) {
    float len = sqrtf(v.m128_f32[0]*v.m128_f32[0] + v.m128_f32[1]*v.m128_f32[1] + v.m128_f32[2]*v.m128_f32[2]);
    return len > 0.0f ? _mm_div_ps(v, _mm_set1_ps(len)) : _mm_setzero_ps();
}
static inline XMVECTOR XMLoadFloat3(const XMFLOAT3 *p) { return _mm_setr_ps(p->x, p->y, p->z, 0.0f); }
static inline XMVECTOR XMLoadFloat4(const XMFLOAT4 *p) { return _mm_loadu_ps(&p->x); }
static inline XMVECTOR XMLoadFloat4A(const XMFLOAT4A *p) { return _mm_load_ps(&p->x); }
static inline void XMStoreFloat3(XMFLOAT3 *p, FXMVECTOR v) { p->x = v.m128_f32[0]; p->y = v.m128_f32[1]; p->z = v.m128_f32[2]; }
static inline void XMStoreFloat4(XMFLOAT4 *p, FXMVECTOR v) { _mm_storeu_ps(&p->x, v); }
static inline void XMStoreFloat4A(XMFLOAT4A *p, FXMVECTOR v) { _mm_store_ps(&p->x, v); }
static inline void XMStoreFloat4x4(XMFLOAT4X4 *p, FXMMATRIX m) {
    for (int i = 0; i < 4; ++i) _mm_storeu_ps(p->m[i], m.r[i]);
}
static inline void XMStoreFloat4x4A(XMFLOAT4X4A *p, FXMMATRIX m) {
    for (int i = 0; i < 4; ++i) _mm_store_ps(p->m[i], m.r[i]);
}
static inline XMMATRIX XMLoadFloat4x4(const XMFLOAT4X4 *p) {
    return XMMATRIX(_mm_loadu_ps(p->m[0]), _mm_loadu_ps(p->m[1]), _mm_loadu_ps(p->m[2]), _mm_loadu_ps(p->m[3]));
}
static inline XMMATRIX XMLoadFloat4x4A(const XMFLOAT4X4A *p) {
    return XMMATRIX(_mm_load_ps(p->m[0]), _mm_load_ps(p->m[1]), _mm_load_ps(p->m[2]), _mm_load_ps(p->m[3]));
}
static inline void XMStoreFloat3x4(XMFLOAT3X4 *p, FXMMATRIX m) {
    for (int i = 0; i < 3; ++i) _mm_storeu_ps(p->m[i], m.r[i]);
}
static inline void XMStoreFloat3x4A(XMFLOAT3X4A *p, FXMMATRIX m) {
    for (int i = 0; i < 3; ++i) _mm_store_ps(p->m[i], m.r[i]);
}
static inline XMMATRIX XMLoadFloat3x4(const XMFLOAT3X4 *p) {
    return XMMATRIX(_mm_loadu_ps(p->m[0]), _mm_loadu_ps(p->m[1]), _mm_loadu_ps(p->m[2]), _mm_setr_ps(0,0,0,1));
}
static inline XMMATRIX XMLoadFloat3x4A(const XMFLOAT3X4A *p) {
    return XMMATRIX(_mm_load_ps(p->m[0]), _mm_load_ps(p->m[1]), _mm_load_ps(p->m[2]), _mm_setr_ps(0,0,0,1));
}
static inline float XMVectorGetX(FXMVECTOR v) { return v.m128_f32[0]; }
static inline float XMVectorGetY(FXMVECTOR v) { return v.m128_f32[1]; }
static inline float XMVectorGetZ(FXMVECTOR v) { return v.m128_f32[2]; }
static inline float XMVectorGetW(FXMVECTOR v) { return v.m128_f32[3]; }
static inline XMMATRIX XMMatrixIdentity() {
    return XMMATRIX(XMVectorSet(1,0,0,0), XMVectorSet(0,1,0,0), XMVectorSet(0,0,1,0), XMVectorSet(0,0,0,1));
}
static inline XMMATRIX XMMatrixTranspose(FXMMATRIX m) {
    XMMATRIX r;
    for (int i = 0; i < 4; ++i)
        r.r[i] = XMVectorSet(m.r[0].m128_f32[i], m.r[1].m128_f32[i], m.r[2].m128_f32[i], m.r[3].m128_f32[i]);
    return r;
}
static inline XMMATRIX XMMatrixMultiply(FXMMATRIX a, CXMMATRIX b) {
    XMMATRIX r;
    for (int i = 0; i < 4; ++i) {
        r.r[i] = XMVectorAdd(
            XMVectorAdd(XMVectorScale(b.r[0], a.r[i].m128_f32[0]), XMVectorScale(b.r[1], a.r[i].m128_f32[1])),
            XMVectorAdd(XMVectorScale(b.r[2], a.r[i].m128_f32[2]), XMVectorScale(b.r[3], a.r[i].m128_f32[3]))
        );
    }
    return r;
}
static inline XMMATRIX XMMatrixRotationX(float a) {
    float c = cosf(a), s = sinf(a);
    return XMMATRIX(1,0,0,0, 0,c,s,0, 0,-s,c,0, 0,0,0,1);
}
static inline XMMATRIX XMMatrixRotationY(float a) {
    float c = cosf(a), s = sinf(a);
    return XMMATRIX(c,0,-s,0, 0,1,0,0, s,0,c,0, 0,0,0,1);
}
static inline XMMATRIX XMMatrixRotationZ(float a) {
    float c = cosf(a), s = sinf(a);
    return XMMATRIX(c,s,0,0, -s,c,0,0, 0,0,1,0, 0,0,0,1);
}
static inline XMMATRIX XMMatrixScaling(float x, float y, float z) {
    return XMMATRIX(x,0,0,0, 0,y,0,0, 0,0,z,0, 0,0,0,1);
}
static inline XMMATRIX XMMatrixTranslation(float x, float y, float z) {
    return XMMATRIX(1,0,0,0, 0,1,0,0, 0,0,1,0, x,y,z,1);
}
static inline XMVECTOR XMVector4Transform(FXMVECTOR v, CXMMATRIX m) {
    return XMVectorAdd(
        XMVectorAdd(XMVectorScale(m.r[0], v.m128_f32[0]), XMVectorScale(m.r[1], v.m128_f32[1])),
        XMVectorAdd(XMVectorScale(m.r[2], v.m128_f32[2]), XMVectorScale(m.r[3], v.m128_f32[3]))
    );
}
static inline XMVECTOR XMVector3Transform(FXMVECTOR v, CXMMATRIX m) {
    return XMVector4Transform(XMVectorSet(v.m128_f32[0], v.m128_f32[1], v.m128_f32[2], 1.0f), m);
}
static inline XMVECTOR XMVector3TransformNormal(FXMVECTOR v, CXMMATRIX m) {
    return XMVector4Transform(XMVectorSet(v.m128_f32[0], v.m128_f32[1], v.m128_f32[2], 0.0f), m);
}
}
using namespace DirectX;
