#pragma once
#include <intrin.h>
#include <math.h>
namespace DirectX {
typedef __m128 XMVECTOR;
typedef const XMVECTOR FXMVECTOR;
typedef const XMVECTOR GXMVECTOR;
typedef const XMVECTOR HXMVECTOR;
typedef const XMVECTOR &CXMVECTOR;
struct XMFLOAT2 { float x, y; };
struct XMFLOAT3 { float x, y, z; };
struct XMFLOAT4 { float x, y, z, w; };
struct XMFLOAT3X4 { float m[3][4]; };
struct XMFLOAT4X4 { float m[4][4]; };
struct XMMATRIX { XMVECTOR r[4]; };
typedef XMMATRIX FXMMATRIX;
typedef const XMMATRIX &CXMMATRIX;
static inline XMVECTOR XMVectorZero() { return _mm_setzero_ps(); }
static inline XMVECTOR XMVectorSet(float x, float y, float z, float w) { return _mm_setr_ps(x, y, z, w); }
static inline XMVECTOR XMVectorReplicate(float v) { return _mm_set1_ps(v); }
static inline XMVECTOR XMVectorAdd(FXMVECTOR a, FXMVECTOR b) { return _mm_add_ps(a, b); }
static inline XMVECTOR XMVectorSubtract(FXMVECTOR a, FXMVECTOR b) { return _mm_sub_ps(a, b); }
static inline XMVECTOR XMVectorMultiply(FXMVECTOR a, FXMVECTOR b) { return _mm_mul_ps(a, b); }
static inline XMVECTOR XMVectorMultiplyAdd(FXMVECTOR a, FXMVECTOR b, FXMVECTOR c) { return _mm_add_ps(_mm_mul_ps(a, b), c); }
static inline XMVECTOR XMVectorScale(FXMVECTOR v, float s) { return _mm_mul_ps(v, _mm_set1_ps(s)); }
static inline XMVECTOR XMVector3Dot(FXMVECTOR a, FXMVECTOR b) {
    XMVECTOR m = _mm_mul_ps(a, b);
    float d = m.m128_f32[0] + m.m128_f32[1] + m.m128_f32[2];
    return _mm_set1_ps(d);
}
static inline XMVECTOR XMVector4Dot(FXMVECTOR a, FXMVECTOR b) {
    XMVECTOR m = _mm_mul_ps(a, b);
    float d = m.m128_f32[0] + m.m128_f32[1] + m.m128_f32[2] + m.m128_f32[3];
    return _mm_set1_ps(d);
}
static inline XMVECTOR XMVector3Cross(FXMVECTOR a, FXMVECTOR b) {
    return _mm_setr_ps(a.m128_f32[1]*b.m128_f32[2]-a.m128_f32[2]*b.m128_f32[1], a.m128_f32[2]*b.m128_f32[0]-a.m128_f32[0]*b.m128_f32[2], a.m128_f32[0]*b.m128_f32[1]-a.m128_f32[1]*b.m128_f32[0], 0.0f);
}
static inline XMVECTOR XMVector3Normalize(FXMVECTOR v) {
    float len = sqrtf(v.m128_f32[0]*v.m128_f32[0] + v.m128_f32[1]*v.m128_f32[1] + v.m128_f32[2]*v.m128_f32[2]);
    return len > 0.0f ? _mm_div_ps(v, _mm_set1_ps(len)) : _mm_setzero_ps();
}
static inline XMVECTOR XMLoadFloat3(const XMFLOAT3 *p) { return _mm_setr_ps(p->x, p->y, p->z, 0.0f); }
static inline XMVECTOR XMLoadFloat4(const XMFLOAT4 *p) { return _mm_loadu_ps(&p->x); }
static inline void XMStoreFloat3(XMFLOAT3 *p, FXMVECTOR v) { p->x = v.m128_f32[0]; p->y = v.m128_f32[1]; p->z = v.m128_f32[2]; }
static inline void XMStoreFloat4(XMFLOAT4 *p, FXMVECTOR v) { _mm_storeu_ps(&p->x, v); }
static inline float XMVectorGetX(FXMVECTOR v) { return v.m128_f32[0]; }
static inline float XMVectorGetY(FXMVECTOR v) { return v.m128_f32[1]; }
static inline float XMVectorGetZ(FXMVECTOR v) { return v.m128_f32[2]; }
static inline float XMVectorGetW(FXMVECTOR v) { return v.m128_f32[3]; }
}
