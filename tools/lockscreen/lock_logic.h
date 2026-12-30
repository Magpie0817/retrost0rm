// lock_logic.h : when the lock comes back after a call. No Apple code in here, so that it can be tested on a Mac.
enum {
    WAIT_FOR_CALL = 6,   // looks, one a second: the Phone app may have to start before it dials
    WAIT_AFTER_CALL = 3, // it says by itself after 1.25 s that a call is over
};
typedef struct {
    int called, quiet;
} Watch;

// Once a second while the lock is put aside for a call. "open": the phone would ask for its code, but nothing locks it.
static int lock_again(Watch *watch, int open, int call) {
    watch->called |= call;
    watch->quiet = open && !call ? watch->quiet + 1 : 0;
    return watch->quiet >= (watch->called ? WAIT_AFTER_CALL : WAIT_FOR_CALL);
}
