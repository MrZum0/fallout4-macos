#pragma once
#include <windows.h>
typedef LPVOID HINTERNET;
#ifdef __cplusplus
extern "C" {
#endif
__declspec(dllimport) HINTERNET WINAPI WinHttpOpen(LPCWSTR agent, DWORD access, LPCWSTR proxy, LPCWSTR bypass, DWORD flags);
__declspec(dllimport) HINTERNET WINAPI WinHttpConnect(HINTERNET sess, LPCWSTR server, WORD port, DWORD res);
__declspec(dllimport) HINTERNET WINAPI WinHttpOpenRequest(HINTERNET conn, LPCWSTR verb, LPCWSTR obj, LPCWSTR ver, LPCWSTR ref, LPCWSTR *accept, DWORD flags);
__declspec(dllimport) BOOL WINAPI WinHttpSendRequest(HINTERNET req, LPCWSTR hdrs, DWORD hlen, LPVOID opt, DWORD olen, DWORD total, DWORD_PTR ctx);
__declspec(dllimport) BOOL WINAPI WinHttpReceiveResponse(HINTERNET req, LPVOID res);
__declspec(dllimport) BOOL WINAPI WinHttpQueryDataAvailable(HINTERNET req, LPDWORD avail);
__declspec(dllimport) BOOL WINAPI WinHttpReadData(HINTERNET req, LPVOID buf, DWORD toRead, LPDWORD read);
__declspec(dllimport) BOOL WINAPI WinHttpWriteData(HINTERNET req, LPCVOID buf, DWORD toWrite, LPDWORD written);
__declspec(dllimport) BOOL WINAPI WinHttpCloseHandle(HINTERNET h);
__declspec(dllimport) BOOL WINAPI WinHttpSetOption(HINTERNET h, DWORD opt, LPVOID buf, DWORD len);
__declspec(dllimport) BOOL WINAPI WinHttpSetTimeouts(HINTERNET h, int res, int conn, int send, int recv);
__declspec(dllimport) BOOL WINAPI WinHttpAddRequestHeaders(HINTERNET req, LPCWSTR hdrs, DWORD len, DWORD mods);
__declspec(dllimport) BOOL WINAPI WinHttpQueryHeaders(HINTERNET req, DWORD level, LPCWSTR name, LPVOID buf, LPDWORD blen, LPDWORD idx);
#ifdef __cplusplus
}
#endif
