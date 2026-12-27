#pragma once
#include <windows.h>
typedef UINT_PTR SOCKET;
#define INVALID_SOCKET ((SOCKET)(~0))
#define SOCKET_ERROR (-1)
struct sockaddr { USHORT sa_family; CHAR sa_data[14]; };
struct in_addr { union { struct { UCHAR s_b1,s_b2,s_b3,s_b4; } S_un_b; ULONG S_addr; } S_un; };
struct sockaddr_in { SHORT sin_family; USHORT sin_port; struct in_addr sin_addr; CHAR sin_zero[8]; };
typedef struct WSAData { WORD wVersion, wHighVersion; char szDescription[257]; char szSystemStatus[129]; unsigned short iMaxSockets, iMaxUdpDg; char *lpVendorInfo; } WSADATA, *LPWSADATA;
#ifdef __cplusplus
extern "C" {
#endif
__declspec(dllimport) int WINAPI WSAStartup(WORD ver, LPWSADATA data);
__declspec(dllimport) int WINAPI WSACleanup(void);
__declspec(dllimport) int WINAPI WSAGetLastError(void);
__declspec(dllimport) SOCKET WINAPI socket(int af, int type, int proto);
__declspec(dllimport) int WINAPI closesocket(SOCKET s);
__declspec(dllimport) int WINAPI connect(SOCKET s, const struct sockaddr *name, int namelen);
__declspec(dllimport) int WINAPI send(SOCKET s, const char *buf, int len, int flags);
__declspec(dllimport) int WINAPI recv(SOCKET s, char *buf, int len, int flags);
__declspec(dllimport) int WINAPI sendto(SOCKET s, const char *buf, int len, int flags, const struct sockaddr *to, int tolen);
__declspec(dllimport) int WINAPI recvfrom(SOCKET s, char *buf, int len, int flags, struct sockaddr *from, int *fromlen);
__declspec(dllimport) USHORT WINAPI htons(USHORT h);
__declspec(dllimport) ULONG WINAPI inet_addr(const char *cp);
__declspec(dllimport) char *WINAPI inet_ntoa(struct in_addr in);
__declspec(dllimport) int WINAPI ioctlsocket(SOCKET s, LONG cmd, ULONG *argp);
#ifdef __cplusplus
}
#endif
