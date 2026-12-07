#ifndef GLUON_TIDY_WIN32_WINDOWS_H
#define GLUON_TIDY_WIN32_WINDOWS_H
#include <stddef.h>
#include <stdint.h>
typedef void *HKEY;
typedef void *HANDLE;
typedef uint32_t DWORD;
typedef uint8_t BYTE;
typedef int BOOL;
typedef long LSTATUS;
typedef struct { DWORD cb; } STARTUPINFOW;
typedef struct { HANDLE hProcess; HANDLE hThread; } PROCESS_INFORMATION;
#define HKEY_CURRENT_USER ((HKEY)(uintptr_t)0x80000001u)
#define KEY_SET_VALUE 0x0002u
#define ERROR_SUCCESS 0L
#define REG_DWORD 4u
#define REG_SZ 1u
#define TRUE 1
#define INFINITE 0xffffffffu
LSTATUS RegCreateKeyExW(HKEY, const wchar_t *, DWORD, const wchar_t *, DWORD, DWORD, void *, HKEY *, DWORD *);
LSTATUS RegSetValueExW(HKEY, const wchar_t *, DWORD, DWORD, const BYTE *, DWORD);
LSTATUS RegCloseKey(HKEY);
DWORD GetCurrentProcessId(void);
BOOL CreateProcessW(const wchar_t *, wchar_t *, void *, void *, BOOL, DWORD, void *, const wchar_t *, STARTUPINFOW *, PROCESS_INFORMATION *);
DWORD GetLastError(void);
DWORD WaitForSingleObject(HANDLE, DWORD);
BOOL GetExitCodeProcess(HANDLE, DWORD *);
BOOL CloseHandle(HANDLE);
#endif
