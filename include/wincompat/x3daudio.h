#pragma once
#include <windows.h>
typedef BYTE X3DAUDIO_HANDLE[20];
typedef struct X3DAUDIO_VECTOR { FLOAT x, y, z; } X3DAUDIO_VECTOR;
typedef struct X3DAUDIO_LISTENER { X3DAUDIO_VECTOR OrientFront, OrientTop, Position, Velocity; void *pCone; } X3DAUDIO_LISTENER;
typedef struct X3DAUDIO_EMITTER { void *pCone; X3DAUDIO_VECTOR OrientFront, OrientTop, Position, Velocity; FLOAT InnerRadius, InnerRadiusAngle; UINT ChannelCount; FLOAT ChannelRadius; FLOAT *pChannelAzimuths; void *pVolumeCurve, *pLFECurve, *pLPFDirectCurve, *pLPFReverbCurve, *pReverbCurve; FLOAT CurveDistanceScaler, DopplerScaler; } X3DAUDIO_EMITTER;
typedef struct X3DAUDIO_DSP_SETTINGS { FLOAT *pMatrixCoefficients; FLOAT *pDelayTimes; UINT SrcChannelCount, DstChannelCount; FLOAT LPFDirectCoefficient, LPFReverbCoefficient, ReverbLevel, DopplerFactor, EmitterToListenerAngle, EmitterToListenerDistance, EmitterVelocityComponent, ListenerVelocityComponent; } X3DAUDIO_DSP_SETTINGS;
#ifdef __cplusplus
extern "C" {
__declspec(dllimport) HRESULT WINAPI X3DAudioInitialize(UINT SpeakerChannelMask, FLOAT SpeedOfSound, X3DAUDIO_HANDLE Instance);
__declspec(dllimport) void WINAPI X3DAudioCalculate(const X3DAUDIO_HANDLE Instance, const X3DAUDIO_LISTENER *pListener, const X3DAUDIO_EMITTER *pEmitter, UINT Flags, X3DAUDIO_DSP_SETTINGS *pDSPSettings);
}
#endif
