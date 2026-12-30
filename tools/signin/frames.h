// Messages between the two parts of the sign-in, over a socket: 4 bytes length, then a binary property list.
// iOS 6's part is SkeuseSignIn.m, iOS 10's is skeuse_signin10.m.
//
//   library                                   program
//   {user, password, service, quiet}  ->
//                                     <-      {ask: "code", title, text, digits}            as often as needed
//   {code} or {cancel}                ->
//                                     <-      {ask: "text", title, text, name, secret}
//   {text} or {cancel}                ->
//                                     <-      {ask: "choose", title, text, choices}
//   {choice} or {cancel}              ->
//                                     <-      {ask: "tell", title, text}
//   {ok}                              ->
//                                     <-      {token} or {failed, domain, cancelled, text}  and the end
#ifndef FRAMES_H
#define FRAMES_H
#include <errno.h>
#include <stdint.h>
#include <unistd.h>

enum { LONGEST_FRAME = 1 << 16 };

// All of it or nothing: 0 if the other side has gone.
static int move_all(int file, void *bytes, size_t count, int sending) {
    for (char *at = bytes; count;) {
        ssize_t moved = sending ? write(file, at, count) : read(file, at, count);
        if (moved > 0) {
            at += moved;
            count -= (size_t)moved;
        } else if (!moved || errno != EINTR)
            return 0;
    }
    return 1;
}

static int send_frame(int file, const void *bytes, size_t length) {
    uint32_t size = (uint32_t)length;
    return length <= LONGEST_FRAME && move_all(file, &size, sizeof size, 1) && move_all(file, (void *)bytes, length, 1);
}

// Returns the length, or 0 if the other side has gone or doesn't keep to the rules.
static size_t receive_frame(int file, void *bytes) {
    uint32_t size;
    if (!move_all(file, &size, sizeof size, 0) || !size || size > LONGEST_FRAME || !move_all(file, bytes, size, 0))
        return 0;
    return size;
}
#endif
