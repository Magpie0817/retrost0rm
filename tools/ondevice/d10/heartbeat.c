#include <dlfcn.h>
#include <signal.h>
#include <string.h>
#include <unistd.h>

/* iOS 6 gives its services memory priorities this kernel rejects, so they all get the same one. When
   memory runs out, the longest running ones are then ended first: notifyd, backboardd, configd. Nothing
   works after that. This puts what the phone can't do without into the kernel's highest class. */
enum { LIST = 1, SET = 2, CRITICAL = 19, VNODES = 6000 };
typedef struct { int pid, priority, data[2]; unsigned state; } Entry;

static void protect(void) {
    static const char *const names[] = {
        "notifyd", "configd", "backboardd", "SpringBoard", "UserEventAgent", "syslogd", "lockdownd", "powerd",
        "distnoted", "wifid", "mediaserverd", "sshd", "skeuse_xpc6launch", "skeuse_cc_launch",
        "skeuse_commcenter10", "skeuse_mtlcd", "skeuse_cfprefsd10", "skeuse_tlsd",
    };
    static Entry list[512];
    int (*control)(int, ...) = dlsym(RTLD_DEFAULT, "syscall");
    int (*name)(int, void *, unsigned) = dlsym(RTLD_DEFAULT, "proc_name");
    int (*limit)(const char *, void *, size_t *, void *, size_t) = dlsym(RTLD_DEFAULT, "sysctlbyname");
    if (!control || !name || !limit)
        return;
    int nodes = 0, more = VNODES;
    size_t size = sizeof(nodes);
    if (!limit("kern.maxvnodes", &nodes, &size, 0, 0) && nodes < more)
        limit("kern.maxvnodes", 0, 0, &more, sizeof(more));
    int bytes = control(440, LIST, 0, 0, list, sizeof(list));
    for (int i = 0; i < bytes / (int)sizeof(Entry); i++) {
        char text[64] = "";
        if (list[i].priority == CRITICAL || name(list[i].pid, text, sizeof(text)) <= 0)
            continue;
        for (unsigned n = 0; n < sizeof(names) / sizeof(*names); n++)
            if (!strcmp(text, names[n])) {
                int properties[4] = {CRITICAL};
                control(440, SET, list[i].pid, 0, properties, sizeof(properties));
            }
    }
}

static void timeout(int sig) {
    (void)sig;
    _exit(75);
}

int main(void) {
    protect();
    void *framework = dlopen("/System/Library/PrivateFrameworks/"
                             "SpringBoardServices.framework/SpringBoardServices", RTLD_NOW);
    if (!framework)
        return 69;
    unsigned (*server)(void) = dlsym(framework, "SBSSpringBoardServerPort");
    int (*orientation)(unsigned, int *) = dlsym(framework, "SBGetInterfaceOrientation");
    if (!server || !orientation)
        return 69;
    unsigned port = server();
    if (!port || signal(SIGALRM, timeout) == SIG_ERR)
        return 69;
    int value = 0;
    alarm(5);
    int result = orientation(port, &value);
    alarm(0);
    return result == 0 ? 0 : 69;
}
