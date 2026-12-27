#pragma once
#define HUGE_VAL (__builtin_huge_val())
#define INFINITY (__builtin_inff())
#define NAN (__builtin_nanf(""))
#ifdef __cplusplus
extern "C" {
#endif
double sin(double x); double cos(double x); double tan(double x);
double asin(double x); double acos(double x); double atan(double x); double atan2(double y, double x);
double sinh(double x); double cosh(double x); double tanh(double x);
double exp(double x); double log(double x); double log10(double x); double log2(double x);
double pow(double x, double y); double sqrt(double x);
double ceil(double x); double floor(double x); double fabs(double x); double fmod(double x, double y);
double ldexp(double x, int exp); double frexp(double x, int *exp); double modf(double x, double *iptr);
float sinf(float x); float cosf(float x); float tanf(float x);
float asinf(float x); float acosf(float x); float atanf(float x); float atan2f(float y, float x);
float expf(float x); float logf(float x); float log10f(float x); float powf(float x, float y);
float sqrtf(float x); float ceilf(float x); float floorf(float x); float fabsf(float x); float fmodf(float x, float y);
long lrintf(float x);
int _isnan(double x); int _finite(double x); int _fpclass(double x);
#ifdef __cplusplus
}
#endif
