#pragma once
#include <windows.h>
#ifdef __cplusplus
#ifndef _MACFO4_IUNKNOWN_DEFINED
#define _MACFO4_IUNKNOWN_DEFINED
struct IUnknown {
    virtual HRESULT WINAPI QueryInterface(REFIID riid, void **ppvObject) = 0;
    virtual ULONG WINAPI AddRef(void) = 0;
    virtual ULONG WINAPI Release(void) = 0;
};
#endif
#endif
