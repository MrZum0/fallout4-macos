#pragma once
#include <windows.h>
#ifndef _MACFO4_UINT32_DEFINED
#define _MACFO4_UINT32_DEFINED
typedef uint32_t UINT32;
typedef uint16_t UINT16;
typedef int32_t INT32;
#endif

typedef struct XAPO_REGISTRATION_PROPERTIES {
    CLSID clsid;
    WCHAR FriendlyName[256];
    WCHAR CopyrightInfo[256];
    UINT32 MajorVersion;
    UINT32 MinorVersion;
    UINT32 Flags;
    UINT32 MinInputBufferCount;
    UINT32 MaxInputBufferCount;
    UINT32 MinOutputBufferCount;
    UINT32 MaxOutputBufferCount;
} XAPO_REGISTRATION_PROPERTIES;

typedef struct XAPO_LOCKFORPROCESS_BUFFER_PARAMETERS {
    const void *pFormat;
    UINT32 MaxFrameCount;
} XAPO_LOCKFORPROCESS_BUFFER_PARAMETERS;

typedef struct XAPO_PROCESS_BUFFER_PARAMETERS {
    void *pBuffer;
    UINT32 BufferFlags;
    UINT32 ValidFrameCount;
} XAPO_PROCESS_BUFFER_PARAMETERS;

#ifdef __cplusplus
struct IXAPO {
    virtual HRESULT WINAPI QueryInterface(REFIID riid, void **ppv) = 0;
    virtual ULONG WINAPI AddRef() = 0;
    virtual ULONG WINAPI Release() = 0;
    virtual HRESULT WINAPI GetRegistrationProperties(XAPO_REGISTRATION_PROPERTIES **ppRegistrationProperties) = 0;
    virtual HRESULT WINAPI IsInputFormatSupported(const void *pOutputFormat, const void *pRequestedInputFormat, void **ppSupportedInputFormat) = 0;
    virtual HRESULT WINAPI IsOutputFormatSupported(const void *pInputFormat, const void *pRequestedOutputFormat, void **ppSupportedOutputFormat) = 0;
    virtual HRESULT WINAPI Initialize(const void *pData, UINT32 DataByteSize) = 0;
    virtual void WINAPI Reset() = 0;
    virtual HRESULT WINAPI LockForProcess(UINT32 InputLockedParameterCount, const XAPO_LOCKFORPROCESS_BUFFER_PARAMETERS *pInputLockedParameters, UINT32 OutputLockedParameterCount, const XAPO_LOCKFORPROCESS_BUFFER_PARAMETERS *pOutputLockedParameters) = 0;
    virtual void WINAPI UnlockForProcess() = 0;
    virtual void WINAPI Process(UINT32 InputProcessParameterCount, const XAPO_PROCESS_BUFFER_PARAMETERS *pInputProcessParameters, UINT32 OutputProcessParameterCount, XAPO_PROCESS_BUFFER_PARAMETERS *pOutputProcessParameters, BOOL IsEnabled) = 0;
    virtual UINT32 WINAPI CalcInputFrames(UINT32 OutputFrameCount) = 0;
    virtual UINT32 WINAPI CalcOutputFrames(UINT32 InputFrameCount) = 0;
};

class CXAPOBase : public IXAPO {
protected:
    const XAPO_REGISTRATION_PROPERTIES *m_pRegistrationProperties;
    LONG m_lReferenceCount;
    BOOL m_fIsLocked;
public:
    CXAPOBase(const XAPO_REGISTRATION_PROPERTIES *pRegProps)
        : m_pRegistrationProperties(pRegProps), m_lReferenceCount(1), m_fIsLocked(FALSE) {}
    virtual ~CXAPOBase() {}
    HRESULT WINAPI QueryInterface(REFIID, void **ppv) override { if (ppv) *ppv = this; return 0; }
    ULONG WINAPI AddRef() override { return (ULONG)++m_lReferenceCount; }
    ULONG WINAPI Release() override { return (ULONG)--m_lReferenceCount; }
    HRESULT WINAPI GetRegistrationProperties(XAPO_REGISTRATION_PROPERTIES **) override { return 0; }
    HRESULT WINAPI IsInputFormatSupported(const void *, const void *, void **) override { return 0; }
    HRESULT WINAPI IsOutputFormatSupported(const void *, const void *, void **) override { return 0; }
    HRESULT WINAPI Initialize(const void *, UINT32) override { return 0; }
    void WINAPI Reset() override {}
    HRESULT WINAPI LockForProcess(UINT32, const XAPO_LOCKFORPROCESS_BUFFER_PARAMETERS *, UINT32, const XAPO_LOCKFORPROCESS_BUFFER_PARAMETERS *) override { m_fIsLocked = TRUE; return 0; }
    void WINAPI UnlockForProcess() override { m_fIsLocked = FALSE; }
    UINT32 WINAPI CalcInputFrames(UINT32 OutputFrameCount) override { return OutputFrameCount; }
    UINT32 WINAPI CalcOutputFrames(UINT32 InputFrameCount) override { return InputFrameCount; }
};
#endif
