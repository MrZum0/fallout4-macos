#pragma once
#define FLT_RADIX 2
#define FLT_MANT_DIG 24
#define DBL_MANT_DIG 53
#define FLT_DIG 6
#define DBL_DIG 15
#define FLT_EPSILON 1.192092896e-07F
#define DBL_EPSILON 2.2204460492503131e-016
#define FLT_MIN 1.175494351e-38F
#define FLT_MAX 3.402823466e+38F
#define DBL_MIN 2.2250738585072014e-308
#define DBL_MAX 1.7976931348623158e+308
#ifdef __cplusplus
extern "C" {
#endif
int _isnan(double x);
int _finite(double x);
unsigned int _controlfp(unsigned int newv, unsigned int mask);
#ifdef __cplusplus
}
#endif
