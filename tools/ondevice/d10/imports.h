// Points what one program or library imports to a function of ours. Only its own table changes, nobody else notices.
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <stdint.h>
#include <string.h>

static void replace(const struct mach_header *h, intptr_t slide, const char *name, const void *function) {
    const struct load_command *c = (const void *)(h + 1);
    const struct symtab_command *symbols = 0;
    const struct dysymtab_command *dynamic = 0;
    const char *link = 0;
    for (uint32_t i = 0; i < h->ncmds; i++, c = (const void *)((const char *)c + c->cmdsize)) {
        const struct segment_command *s = (const void *)c;
        if (c->cmd == LC_SYMTAB)
            symbols = (const void *)c;
        else if (c->cmd == LC_DYSYMTAB)
            dynamic = (const void *)c;
        else if (c->cmd == LC_SEGMENT && !strcmp(s->segname, "__LINKEDIT"))
            link = (const char *)(s->vmaddr + slide - s->fileoff);
    }
    if (!symbols || !dynamic || !link)
        return;
    const struct nlist *table = (const void *)(link + symbols->symoff);
    const uint32_t *indirect = (const void *)(link + dynamic->indirectsymoff);
    c = (const void *)(h + 1);
    for (uint32_t i = 0; i < h->ncmds; i++, c = (const void *)((const char *)c + c->cmdsize)) {
        const struct segment_command *s = (const void *)c;
        const struct section *e = (const void *)(s + 1);
        for (uint32_t k = 0; c->cmd == LC_SEGMENT && k < s->nsects; k++, e++)
            if ((e->flags & 255) == S_LAZY_SYMBOL_POINTERS || (e->flags & 255) == S_NON_LAZY_SYMBOL_POINTERS)
                for (uint32_t j = 0; j < e->size / 4 && e->reserved1 + j < dynamic->nindirectsyms; j++) {
                    uint32_t symbol = indirect[e->reserved1 + j];
                    if (symbol < symbols->nsyms && !strcmp(link + symbols->stroff + table[symbol].n_un.n_strx, name))
                        ((uint32_t *)(e->addr + slide))[j] = (uint32_t)(uintptr_t)function;
                }
    }
}
