// Runs skeuse_passcode.h on a Mac. Every start of SpringBoard is a program of its own.
// xcrun clang tools/compat/test_passcode.c -o /tmp/test_passcode && /tmp/test_passcode
#include "skeuse_passcode.h"
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>

enum { OPEN, LOCKED, LOCKING, NONE, SILENT = -1 };
static char file[] = "/tmp/passcode.XXXXXX";
static int faults;

// "states" are the answers of the Secure Enclave after one start, "expected" is what SpringBoard is told
static void start(int line, int count, const int *states, const int *expected) {
    int status = 0;
    pid_t child = fork();
    if (!child) {
        for (int i = 0; i < count; i++)
            if (passcode_is_set(states[i], file) != expected[i])
                _exit(i + 1);
        _exit(0);
    }
    waitpid(child, &status, 0);
    if (status) {
        faults++;
        printf("line %d: answer %d is wrong\n", line, WEXITSTATUS(status));
    }
}
#define START(states, expected) start(__LINE__, sizeof(int[])states / sizeof(int), (int[])states, (int[])expected)
#define P(...) {__VA_ARGS__}

int main(void) {
    close(mkstemp(file));
    unlink(file);
    START(P(SILENT, SILENT), P(0, 0));                          // a new phone
    START(P(NONE, SILENT, NONE), P(0, 0, 0));
    START(P(SILENT), P(0));
    START(P(NONE, OPEN, SILENT, LOCKING, LOCKED), P(0, 1, 1, 1, 1)); // the owner sets one
    START(P(SILENT, SILENT, LOCKED), P(1, 1, 1));
    START(P(LOCKED, SILENT), P(1, 1));
    START(P(SILENT, OPEN, NONE, SILENT), P(1, 1, 0, 0));        // and switches it off again
    START(P(SILENT), P(0));
    START(P(OPEN), P(1));
    START(P(NONE), P(0));                                       // another program switched it off
    START(P(SILENT), P(0));
    if (!access(file, F_OK))
        faults++;
    unlink(file);
    printf(faults ? "%d faults\n" : "The passcode's tests are fine\n", faults);
    return faults != 0;
}
