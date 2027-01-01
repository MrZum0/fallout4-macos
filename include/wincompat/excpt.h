#pragma once
#define EXCEPTION_EXECUTE_HANDLER 1
#define EXCEPTION_CONTINUE_SEARCH 0
#define EXCEPTION_CONTINUE_EXECUTION (-1)
#ifndef GetExceptionCode
#define GetExceptionCode() (0UL)
#endif
#ifndef GetExceptionInformation
#define GetExceptionInformation() ((void *)0)
#endif
