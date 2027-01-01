/* Tiny launcher used as codesign.exe / lipo.exe / otool.exe / install_name_tool.exe / sips.exe on
 * Windows.  It forwards its arguments to `python -X utf8 <this dir>\..\macshim.py <tool> ...`,
 * where <tool> is its own file name without ".exe".
 *
 * Build (MSYS2 mingw64):
 *   gcc -O2 -municode -o macshim_launcher.exe launcher.c
 * and copy macshim_launcher.exe to the five tool names in tools/winbin/ (macshim.ensure_shims()).
 */
#include <windows.h>
#include <process.h>
#include <wchar.h>
#include <stdio.h>
#include <stdlib.h>
#include <errno.h>

#define MAX_ARGS 512
#define WMAX 1024

static void wcopy(wchar_t *dst, const wchar_t *src)
{
    while ((*dst++ = *src++) != 0) {}
}

static void wcat(wchar_t *dst, const wchar_t *src)
{
    while (*dst) dst++;
    while ((*dst++ = *src++) != 0) {}
}

static int read_python_path(const wchar_t *dir, wchar_t *out, size_t cap)
{
    wchar_t path[WMAX * 2];
    wcopy(path, dir);
    wcat(path, L"\\python.txt");
    HANDLE h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return 0;
    char buf[1024];
    DWORD got = 0;
    BOOL ok = ReadFile(h, buf, sizeof(buf) - 1, &got, NULL);
    CloseHandle(h);
    if (!ok || got == 0) return 0;
    buf[got] = 0;
    if (MultiByteToWideChar(CP_UTF8, 0, buf, -1, out, (int)cap) <= 1) { out[0] = 0; return 0; }
    size_t n = wcslen(out);
    while (n && (out[n - 1] == L'\n' || out[n - 1] == L'\r' || out[n - 1] == L' ' || out[n - 1] == L'\t'))
        out[--n] = 0;
    return n > 0;
}

int wmain(int argc, wchar_t **argv)
{
    wchar_t exe[WMAX];
    DWORD n = GetModuleFileNameW(NULL, exe, WMAX);
    if (!n || n >= WMAX) n = 0;
    exe[n] = 0;

    wchar_t dir[WMAX];
    wcopy(dir, exe);
    wchar_t *slash = wcsrchr(dir, L'\\');
    if (slash) *slash = 0;

    wchar_t tool[128];
    wcopy(tool, slash ? slash + 1 : exe);
    wchar_t *dot = wcsrchr(tool, L'.');
    if (dot) *dot = 0;

    wchar_t shim[WMAX * 2];
    wcopy(shim, dir);
    wcat(shim, L"\\..\\macshim.py");
    if (GetFileAttributesW(shim) == INVALID_FILE_ATTRIBUTES) {
        wcopy(shim, dir);
        wcat(shim, L"\\macshim.py");
    }

    wchar_t python[WMAX];
    python[0] = 0;
    if (!read_python_path(dir, python, WMAX)) {
        const wchar_t *env = _wgetenv(L"MACSHIM_PYTHON");
        if (env && *env) wcopy(python, env);
        else wcopy(python, L"python.exe");
    }

    static wchar_t *argv2[MAX_ARGS + 8];
    int k = 0;
    argv2[k++] = python;
    argv2[k++] = L"-X";
    argv2[k++] = L"utf8";
    argv2[k++] = shim;
    argv2[k++] = tool;
    for (int i = 1; i < argc && k < MAX_ARGS + 7; ++i)
        argv2[k++] = argv[i];
    argv2[k] = NULL;

    intptr_t rc = _wspawnv(_P_WAIT, python, (const wchar_t *const *)argv2);
    if (rc == -1) {
        DWORD e = GetLastError();
        fwprintf(stderr, L"%ls.exe: cannot start [%ls] (errno=%d, last error=%lu)\n", tool, python, errno, (unsigned long)e);
        return 127;
    }
    return (int)rc;
}
