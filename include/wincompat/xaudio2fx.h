#pragma once
#include <xaudio2.h>
#ifndef XAUDIO2_ANY_PROCESSOR
#define XAUDIO2_ANY_PROCESSOR 0xffffffffu
#endif
#ifndef XAUDIO2_DEFAULT_PROCESSOR
#define XAUDIO2_DEFAULT_PROCESSOR XAUDIO2_ANY_PROCESSOR
#endif
#ifndef _countof
#define _countof(arr) (sizeof(arr) / sizeof((arr)[0]))
#endif
#ifdef __cplusplus
#ifndef STDMETHOD_
#define STDMETHOD_(type, method) virtual type __stdcall method
#endif
struct IXAudio2EngineCallback {
    virtual void __stdcall OnProcessingPassStart(void) = 0;
    virtual void __stdcall OnProcessingPassEnd(void) = 0;
    virtual void __stdcall OnCriticalError(HRESULT Error) = 0;
};
#endif
typedef struct XAUDIO2FX_REVERB_I3DL2_PARAMETERS {
    float WetDryMix;
    int32_t Room;
    int32_t RoomHF;
    float RoomRolloffFactor;
    float DecayTime;
    float DecayHFRatio;
    int32_t Reflections;
    float ReflectionsDelay;
    int32_t Reverb;
    float ReverbDelay;
    float Diffusion;
    float Density;
    float HFReference;
} XAUDIO2FX_REVERB_I3DL2_PARAMETERS;
typedef struct XAUDIO2FX_REVERB_PARAMETERS {
    float WetDryMix;
    uint32_t ReflectionsDelay;
    BYTE ReverbDelay;
    BYTE RearDelay;
    BYTE PositionLeft;
    BYTE PositionRight;
    BYTE PositionMatrixLeft;
    BYTE PositionMatrixRight;
    BYTE EarlyDiffusion;
    BYTE LateDiffusion;
    BYTE LowEQGain;
    BYTE LowEQCutoff;
    BYTE HighEQGain;
    BYTE HighEQCutoff;
    float RoomFilterFreq;
    float RoomFilterMain;
    float RoomFilterHF;
    float ReflectionsGain;
    float ReverbGain;
    float DecayTime;
    float Density;
    float RoomSize;
} XAUDIO2FX_REVERB_PARAMETERS;
#define XAUDIO2FX_I3DL2_PRESET_DEFAULT {100.0f,-10000,0,0.0f,1.0f,0.5f,-10000,0.02f,-10000,0.04f,100.0f,100.0f,5000.0f}
