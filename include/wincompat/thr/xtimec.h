#pragma once
#include <stdint.h>
struct xtime { long long sec; long nsec; };
extern "C" { long long _Xtime_get_ticks(void); }
