// skeuse_passcode.h : is a passcode set, also if the Secure Enclave doesn't answer for once? SpringBoard asks this before it locks, when
// it starts and before it checks a code. "No" opens the phone, so it has to be known and not guessed: a file keeps it for the next start.
// No Apple code in here, so that it can be tested on a Mac.
#include <fcntl.h>
#include <unistd.h>

// state: 3 is a phone without a passcode, below 0 is no answer
static int passcode_is_set(int state, const char *file) {
    static int known = -1;
    int set = state != 3;
    if (state < 0)
        return known < 0 ? access(file, F_OK) == 0 : known;
    if (set == known)
        return set;
    if (!set)
        unlink(file);
    int fd = set ? open(file, O_WRONLY | O_CREAT, 0644) : -1;
    if (fd >= 0)
        close(fd);
    return known = set;
}
