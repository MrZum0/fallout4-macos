#pragma once
#include <windows.h>
typedef struct tWAVEFORMATEX { WORD wFormatTag, nChannels; DWORD nSamplesPerSec, nAvgBytesPerSec; WORD nBlockAlign, wBitsPerSample, cbSize; } WAVEFORMATEX;
typedef struct XAUDIO2_BUFFER { UINT Flags, AudioBytes; const BYTE *pAudioData; UINT PlayBegin, PlayLength, LoopBegin, LoopLength, LoopCount; void *pContext; } XAUDIO2_BUFFER;
typedef struct XAUDIO2_VOICE_STATE { void *pCurrentBufferContext; UINT BuffersQueued; UINT64 SamplesPlayed; } XAUDIO2_VOICE_STATE;
typedef struct IXAudio2 IXAudio2;
typedef struct IXAudio2Voice IXAudio2Voice;
typedef struct IXAudio2SourceVoice IXAudio2SourceVoice;
typedef struct IXAudio2MasteringVoice IXAudio2MasteringVoice;
typedef struct IXAudio2SubmixVoice IXAudio2SubmixVoice;
