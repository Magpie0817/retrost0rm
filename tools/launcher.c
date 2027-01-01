/* Tiny launcher used as codesign.exe / lipo.exe / otool.exe / install_name_tool.exe / sips.exe /
 * xcrun.exe / python3.exe on Windows.  It forwards its arguments to
 * `python -X utf8 <this dir>\..\macshim.py <tool> ...`, where <tool> is its own file name
 * without ".exe".
 *
 * Build (MSYS2 mingw64):
 *   gcc -O2 -municode -o macshim_launcher.exe launcher.c
 * and copy macshim_launcher.exe to the tool names in tools/winbin/ (macshim.ensure_shims()).
 *
 * The command line is assembled with MSVCRT quoting rules and started through
 * CreateProcessW: _wspawnv does not quote arguments, so paths with spaces
 * (e.g. "C:/Program Files/...") used to be split into several arguments.
 */
#include <windows.h>
#include <process.h>
#include <wchar.h>
#include <stdio.h>
#include <stdlib.h>
#include <errno.h>

#define MAX_ARGS 512
#define WMAX 1024
#define CMDMAX 32768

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

/* Append one argument to the command line following MSVCRT parsing rules. */
static int append_quoted(wchar_t *cmd, size_t cap, const wchar_t *arg)
{
    size_t len = wcslen(cmd);
    if (len + 1 >= cap) return 0;
    if (len) cmd[len++] = L' ';
    int need = 0;
    for (const wchar_t *p = arg; *p; ++p)
        if (*p == L' ' || *p == L'\t' || *p == L'"') { need = 1; break; }
    if (!*arg) need = 1;
    if (!need) {
        size_t n = wcslen(arg);
        if (len + n + 1 >= cap) return 0;
        memcpy(cmd + len, arg, (n + 1) * sizeof(wchar_t));
        return 1;
    }
    if (len + 1 >= cap) return 0;
    cmd[len++] = L'"';
    size_t bs = 0;
    for (const wchar_t *p = arg; *p; ++p) {
        if (*p == L'\\') { bs++; continue; }
        if (*p == L'"') {
            size_t k;
            for (k = 0; k < 2 * bs + 1 && len + 1 < cap; ++k) cmd[len++] = L'\\';
            if (len + 1 >= cap) return 0;
            cmd[len++] = L'"';
            bs = 0;
            continue;
        }
        while (bs && len + 1 < cap) { cmd[len++] = L'\\'; bs--; }
        if (len + 1 >= cap) return 0;
        cmd[len++] = *p;
    }
    while (bs && len + 1 < cap) { cmd[len++] = L'\\'; bs--; }
    if (len + 2 >= cap) return 0;
    cmd[len++] = L'"';
    cmd[len] = 0;
    return 1;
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

    static wchar_t cmd[CMDMAX];
    cmd[0] = 0;
    if (!append_quoted(cmd, CMDMAX, python)) return 127;
    append_quoted(cmd, CMDMAX, L"-X");
    append_quoted(cmd, CMDMAX, L"utf8");
    append_quoted(cmd, CMDMAX, shim);
    append_quoted(cmd, CMDMAX, tool);
    for (int i = 1; i < argc && i < MAX_ARGS; ++i)
        append_quoted(cmd, CMDMAX, argv[i]);

    STARTUPINFOW si;
    PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof(si));
    si.cb = sizeof(si);
    ZeroMemory(&pi, sizeof(pi));
    if (!CreateProcessW(python, cmd, NULL, NULL, TRUE, 0, NULL, NULL, &si, &pi)) {
        DWORD e = GetLastError();
        fwprintf(stderr, L"%ls.exe: cannot start [%ls] (errno=%d, last error=%lu)\n", tool, python, errno, (unsigned long)e);
        return 127;
    }
    WaitForSingleObject(pi.hProcess, INFINITE);
    DWORD code = 1;
    GetExitCodeProcess(pi.hProcess, &code);
    CloseHandle(pi.hProcess);
    CloseHandle(pi.hThread);
    return (int)code;
}
