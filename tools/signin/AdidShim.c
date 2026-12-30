// Copyright (C) 2026  KiwiOnGit
// SPDX-License-Identifier: GPL-2.0-or-later
//
// libSkeuSEAdidShim.dylib: lets iOS 10's adid run under iOS 6's launchd. akd needs it: it keeps what Apple gave this phone
// for its sign-ins. Here it gets a folder for that (iOS 6 has no containers) and its own service port. Nothing else in it
// changes. After Skeuse's library of the same name, which had no effect: adid's functions are bound with addends, so dyld's
// interposing never matches them.
#include <dlfcn.h>
#include <mach/mach.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define SERVICE "com.apple.adid"
#define FOLDER "/private/var/skeuse/containers/" SERVICE

extern mach_port_t bootstrap_port;
typedef void *launch_data_t;
enum { DICTIONARY = 1, MACHPORT = 10 };

static char *container(const char *identifier, uint64_t *error) {
    if (identifier && strcmp(identifier, SERVICE)) {  // it asks without one for its own
        if (error)
            *error = 0;
        return NULL;
    }
    mkdir(FOLDER, 0700);
    mkdir(FOLDER "/Library", 0700);
    mkdir(FOLDER "/Library/Caches", 0700);
    if (error)
        *error = 1;  // container_error_none
    return strdup(FOLDER);
}

// What launchd would have answered to "CheckIn": {"MachServices": {"com.apple.adid": port}}
static mach_port_t port;
static char answer, services;

static launch_data_t check_in(launch_data_t request) {
    (void)request;
    kern_return_t (*bootstrap_check_in)(mach_port_t, const char *, mach_port_t *) = dlsym(RTLD_DEFAULT, "bootstrap_check_in");
    kern_return_t kr = port || !bootstrap_check_in ? 0 : bootstrap_check_in(bootstrap_port, SERVICE, &port);
    if (!port)
        fprintf(stderr, "adid: no service port (%d)\n", kr);
    return port ? &answer : NULL;
}

static launch_data_t lookup(launch_data_t dict, const char *key) {
    if (dict == &answer)
        return strcmp(key, "MachServices") ? NULL : (launch_data_t)&services;
    return dict == &services && !strcmp(key, SERVICE) ? &port : NULL;
}

static int type(launch_data_t data) { return data == &port ? MACHPORT : DICTIONARY; }
static mach_port_t machport(launch_data_t data) { return data == &port ? port : MACH_PORT_NULL; }

static void (*real_free)(launch_data_t);
static void release(launch_data_t data) {
    if (data != &answer && data != &services && data != &port)
        real_free(data);
}

static const struct { const char *name; void *replacement; } hooks[] = {
    { "_container_system_path_for_identifier", container }, { "_launch_msg", check_in },
    { "_launch_data_dict_lookup", lookup }, { "_launch_data_get_type", type },
    { "_launch_data_get_machport", machport }, { "_launch_data_free", release },
};
enum { HOOKS = sizeof hooks / sizeof hooks[0] };

static uint64_t uleb(const uint8_t **p) {
    uint64_t value = 0;
    for (int shift = 0;; shift += 7) {
        uint8_t byte = *(*p)++;
        value |= (uint64_t)(byte & 0x7f) << shift;
        if (!(byte & 0x80))
            return value;
    }
}

// Every slot that dyld has bound to one of the functions above now leads to ours, with the same addend.
static int rebind(const struct mach_header_64 *image, intptr_t slide) {
    const struct load_command *lc = (const void *)(image + 1);
    const struct dyld_info_command *info = NULL;
    uint64_t base[16], linkedit = 0;
    int segments = 0, done = 0;
    for (uint32_t i = 0; i < image->ncmds; i++, lc = (const void *)((const char *)lc + lc->cmdsize)) {
        if (lc->cmd == LC_SEGMENT_64 && segments < 16) {
            const struct segment_command_64 *segment = (const void *)lc;
            base[segments++] = segment->vmaddr + (uint64_t)slide;
            if (!strcmp(segment->segname, SEG_LINKEDIT))
                linkedit = segment->vmaddr + (uint64_t)slide - segment->fileoff;
        } else if (lc->cmd == LC_DYLD_INFO_ONLY || lc->cmd == LC_DYLD_INFO)
            info = (const void *)lc;
    }
    if (!info || !linkedit)
        return 0;
    const uint8_t *p = (const uint8_t *)(linkedit + info->bind_off), *end = p + info->bind_size;
    const char *name = "";
    uint64_t address = 0, addend = 0;
    while (p < end) {
        uint8_t opcode = *p & BIND_OPCODE_MASK, immediate = *p++ & BIND_IMMEDIATE_MASK;
        uint64_t count = 0, skip = 0;
        switch (opcode) {
        case BIND_OPCODE_SET_DYLIB_ORDINAL_ULEB: uleb(&p); break;
        case BIND_OPCODE_SET_SYMBOL_TRAILING_FLAGS_IMM: name = (const char *)p; p += strlen(name) + 1; break;
        case BIND_OPCODE_SET_ADDEND_SLEB: {
            addend = 0;
            int shift = 0;
            uint8_t byte;
            do {
                byte = *p++;
                addend |= (uint64_t)(byte & 0x7f) << shift;
                shift += 7;
            } while (byte & 0x80);
            if (byte & 0x40 && shift < 64)
                addend |= ~0ull << shift;
            break;
        }
        case BIND_OPCODE_SET_SEGMENT_AND_OFFSET_ULEB: address = (immediate < segments ? base[immediate] : 0) + uleb(&p); break;
        case BIND_OPCODE_ADD_ADDR_ULEB: address += uleb(&p); break;
        case BIND_OPCODE_DO_BIND: count = 1; break;
        case BIND_OPCODE_DO_BIND_ADD_ADDR_ULEB: count = 1; skip = uleb(&p); break;
        case BIND_OPCODE_DO_BIND_ADD_ADDR_IMM_SCALED: count = 1; skip = immediate * 8ull; break;
        case BIND_OPCODE_DO_BIND_ULEB_TIMES_SKIPPING_ULEB: count = uleb(&p); skip = uleb(&p); break;
        default: break;
        }
        for (; count; count--, address += 8 + skip)
            for (int i = 0; i < HOOKS; i++)
                if (!strcmp(name, hooks[i].name)) {
                    *(uint64_t *)address = (uint64_t)hooks[i].replacement + addend;
                    done++;
                }
    }
    return done;
}

__attribute__((constructor)) static void start(void) {
    real_free = dlsym(RTLD_DEFAULT, "launch_data_free");
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const struct mach_header_64 *image = (const void *)_dyld_get_image_header(i);
        if (!image || image->filetype != MH_EXECUTE)
            continue;
        int done = rebind(image, _dyld_get_image_vmaddr_slide(i));
        if (done != HOOKS)
            fprintf(stderr, "adid: %d of %d functions replaced\n", done, HOOKS);
        return;
    }
}
