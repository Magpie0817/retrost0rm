// start_guard.S : the last code that runs before the kernel, in place of PongoOS's own last steps.
//
// On this chip PongoOS lives in a part of the L2 cache that is used as memory, and its last jump gives that part back. Before that it has only emptied
// the L2 cache. Lines of that memory can still sit in the L1 cache, and when they are written back later there is no memory behind them any more. The chip
// reports that some time later, as an "SError". iOS 10 allows these errors in its very first instructions, when its table of exceptions is nothing but
// endless loops ("b ."): the phone stays at "Booting" for ever, without any text. PongoOS also jumps through the same page in which the kernel makes its first
// page tables, without a cache: an old line of that page is enough to break them.
// So there are two parts:
//   start_flush   in place of the call that turns the memory management off: empties all levels of the cache after it, not only the last one.
//   start_guard   in place of the code PongoOS copies behind the kernel for the last jump. device.py moves it to a page the kernel doesn't need yet. It
//                 gives the L2 memory back, waits for late errors and clears them. Only then the kernel starts.
//
// start_guard also repairs the kernel, here and not in kernel_patch.py so that iPhones with an older build get it at their next start ("repairs" below):
// - iOS 10 copies the eighth argument of a call from a 32-bit program as one byte instead of four. In iOS 6 that breaks every second request to fseventsd:
//   networkd waits for its answer for ever, and without networkd there are no push notifications and no iMessage.
// - An error on the Wi-Fi chip's connection stops the kernel if debugging is allowed, and kernel_patch.py allows it. An iPhone nobody changed goes on.
// - The Wi-Fi chip gets half a second to start. Newer versions of its software need longer.
// - The answer to a packet that can't be delivered quotes that packet. With long IP or TCP options the kernel wrote the quote outside its buffer
//   (CVE-2018-4407), so anybody in the same Wi-Fi could stop it or worse. Now it quotes 56 bytes at most, which always fit.
//
// What it leaves behind: a bar at the lower end of the screen (grey, blue, orange = still at work, green = no error, yellow = cleared, red = they don't
// stop), a second bar above it if the kernel runs into one of its endless loops (white = late error, red = any other), and
// " late=NN-CCCCCCCC-SSSSSSSSSSSSSSSS-P" at the end of the kernel's arguments: how many errors, the class of the first one, what the chip's error registers
// said, and what was waiting before (4 = late error, 2 = interrupt, 1 = timer).
//
// device.py has the result as bytes. To make them again: python3 tools/start_guard.py

.macro tint use                     // w3 = colour, 8 bits for red, green and blue; to w2 as the screen of this iPhone takes it
    ldrb    w2, [x0, #0x50]         // bits of a point
    cmp     w2, #30
    mov     w2, w3
    b.ne    9f
    and     w2, w3, #0xff           // 10 for each colour
    lsl     w2, w2, #2
    ubfx    \use, w3, #8, #8
    bfi     w2, \use, #12, #8
    ubfx    \use, w3, #16, #8
    bfi     w2, \use, #22, #8
9:
.endm

.text
.balign 0x800
.globl _start_guard
_start_guard:                       // In: x0 = boot arguments, x2 = the page this was copied to, x30 = the kernel. This is also the table of exceptions
    b       main
.balign 0x80
    b       .
.balign 0x80
    b       .
.balign 0x80
    b       .
.balign 0x80                        // 0x200: an instruction the chip refuses (an error register it doesn't have) is left out
    mrs     x16, elr_el1
    add     x16, x16, #4
    msr     elr_el1, x16
    eret
.balign 0x80
    b       .
.balign 0x80
    b       .
.balign 0x80                        // 0x380: a late error. Writing the error registers back clears them
    mrs     x14, elr_el1
    mrs     x15, spsr_el1
    add     x10, x10, #1
    mrs     x13, esr_el1
    cmp     x10, #1
    csel    x11, x13, x11, eq
.macro clear reg
    mov     x13, #0
    mrs     x13, \reg
    orr     x12, x12, x13
    msr     \reg, x13
.endm
    clear   S3_3_C15_C8_0           // L2
    clear   S3_3_C15_C0_0           // loads and stores
    clear   S3_6_C15_C0_0           // memory management
    dsb     sy
    isb
    cmp     x10, #99
    b.lo    1f
    orr     x15, x15, #0x100        // it doesn't stop: go on without
1:  msr     elr_el1, x14
    msr     spsr_el1, x15
    eret

main:
    mov     x29, x30
    mov     x9, x2
    mov     x10, #0                 // late errors
    mov     x11, #0                 // class of the first one
    mov     x12, #0                 // error registers
    msr     spsel, #1
    msr     vbar_el1, x9
    isb
    mov     w3, #0x40ff
    movk    w3, #0x20, lsl #16      // blue
    bl      bar

    mrs     x3, S3_3_C15_C7_0       // give the L2 memory back, as PongoOS does it
    and     x3, x3, #0xffffffffffffffc0
    msr     S3_3_C15_C7_0, x3
1:  mrs     x3, S3_3_C15_C7_0
    tbnz    x3, #63, 1b
    dsb     sy
    tlbi    vmalle1
    ic      iallu
    dsb     sy
    isb
    mov     w3, #0x8000
    movk    w3, #0xff, lsl #16      // orange
    bl      bar

    mrs     x17, isr_el1            // what is waiting already
    msr     daifclr, #4             // late errors may come now, for about a millisecond
    isb
    mrs     x3, cntpct_el0
1:  dsb     sy
    isb
    mrs     x4, cntpct_el0
    sub     x4, x4, x3
    cmp     x4, #0x6000
    b.lo    1b
    msr     daifset, #0xf
    isb
    mov     w3, #0xc000             // green
    cbz     x10, 2f
    movk    w3, #0xff, lsl #16      // yellow
    cmp     x10, #99
    b.lo    2f
    mov     w3, #0xff0000           // red
2:  bl      bar

    add     x4, x0, #0x6c           // the note for the kernel's arguments. Byte by byte, this memory takes nothing else here
    mov     x5, #0
1:  cmp     x5, #0xd8               // the note takes 36, there are 256
    b.hs    3f
    ldrb    w6, [x4, x5]
    cbz     w6, 2f
    add     x5, x5, #1
    b       1b
2:  add     x4, x4, x5
    adr     x5, name
1:  ldrb    w6, [x5], #1
    cbz     w6, 2f
    strb    w6, [x4], #1
    b       1b
2:  mov     x5, x10
    mov     w6, #8
    bl      hex
    mov     w13, #'-'
    strb    w13, [x4], #1
    mov     x5, x11
    mov     w6, #32
    bl      hex
    strb    w13, [x4], #1
    mov     x5, x12
    mov     w6, #64
    bl      hex
    strb    w13, [x4], #1
    ubfx    x5, x17, #6, #3
    mov     w6, #4
    bl      hex
    strb    wzr, [x4]

3:  add     x4, x29, #0xf58         // the kernel's own endless loops get a sign, too: its table is at a fixed place behind its first instruction
    tst     x4, #0x7ff
    b.ne    done
    mov     w3, #0xff0000
    mov     x5, x4                  // any other exception
    bl      sign
    add     x5, x4, #0x200
    bl      sign
    mov     w3, #0xffffff
    add     x5, x4, #0x180          // late error
    bl      sign
    add     x5, x4, #0x380
    bl      sign
done:
    adr     x5, repairs
1:  ldr     w4, [x5], #4            // place, seen from the kernel's first instruction
    cbz     w4, 2f
    ldr     w6, [x5], #4            // what is there
    ldr     w7, [x5], #4            // what goes there
    ldr     w13, [x29, w4, sxtw]
    cmp     w13, w6
    b.ne    1b
    str     w7, [x29, w4, sxtw]
    b       1b
2:  dsb     sy
    ic      iallu
    dsb     sy
    isb
    mov     x30, x29                // the rest is as PongoOS leaves it
    and     sp, xzr, #1
    msr     sp_el0, xzr
    mov     x1, #0
    mov     x2, #0
    mov     x3, #0
    ret

hex:                                // x5 = value, w6 = bits, to x4
    sub     w6, w6, #4
    lsr     x7, x5, x6
    and     w7, w7, #15
    cmp     w7, #10
    add     w14, w7, #'0'
    add     w15, w7, #'a' - 10
    csel    w7, w14, w15, lo
    strb    w7, [x4], #1
    cbnz    w6, hex
    ret

bar:                                // w3 = colour, 16 lines, 8 above the lower end
    mov     x6, #24
place:
    ldr     x4, [x0, #0x28]         // the picture's address, bytes in a line, lines
    ldr     x5, [x0, #0x38]
    ldr     x7, [x0, #0x48]
    sub     x7, x7, x6
    madd    x4, x7, x5, x4
    lsl     x5, x5, #4
    tint    w7
fill:
    str     w2, [x4], #4
    subs    x5, x5, #4
    b.ne    fill
    ret

sign:                               // w3 = colour, x5 = place in the kernel's table. Only if there is an endless loop now
    ldr     w6, [x5]
    mov     w7, #0x14000000
    cmp     w6, w7
    b.ne    2f
    adr     x6, loop
    adr     x7, loop_end
    mov     x13, x5
1:  ldr     w14, [x6], #4
    str     w14, [x13], #4
    cmp     x6, x7
    b.lo    1b
    ldr     x14, [x0, #0x28]
    ldr     x15, [x0, #0x38]
    ldr     x16, [x0, #0x48]
    sub     x16, x16, #56
    madd    x14, x16, x15, x14
    lsl     x15, x15, #4
    str     x14, [x5, #32]          // "where"
    str     x15, [x5, #40]
    tint    w14
    str     w2, [x5, #48]
2:  ret

.balign 8
loop:
    adr     x0, where
    ldr     x1, [x0]
    ldr     x2, [x0, #8]
    ldr     w3, [x0, #16]
1:  str     w3, [x1], #4
    subs    x2, x2, #4
    b.ne    1b
    b       .
where:                              // 32 behind "loop"
    .quad   0, 0
    .long   0
loop_end:
name:
    .asciz  " late="
.balign 4
.macro repair at, old, new
    .long   \at - 0xfffffff0070c80a8, \old, \new
.endm
repairs:
    repair  0xfffffff0071d12c4, 0x51001ee2, 0x52800082      // the eighth argument: mov w2, #4 instead of sub w2, w23, #7
    repair  0xfffffff006511cf4, 0x1a9f07e8, 0x52800008      // Wi-Fi chip: mov w8, #0 instead of cset w8, ne
    repair  0xfffffff006d22200, 0x52803e80, 0x5280bb80      // Wi-Fi chip: mov w0, #1500 instead of #500
    repair  0xfffffff0072ed6a0, 0x79400689, 0x52800709      // icmp_error: mov w9, #56 instead of the packet's length
    repair  0xfffffff0072ed60c, 0xb4000ae8, 0x14000057      // icmp_error: always as if there's no second buffer, was cbz x8
    repair  0xfffffff0072ed664, 0xb4001188, 0x1400008c      // the same
    .long   0
.globl _start_flush
_start_flush:                       // In: x21 = the page of PongoOS's variables. Everything above is copied, this isn't
    dsb     sy
    isb
    mrs     x3, sctlr_el1
    and     x3, x3, #0xfffffffffffffffe
    and     x3, x3, #0xfffffffffffffffb
    msr     sctlr_el1, x3
    isb                             // PongoOS leaves this one out
    tlbi    vmalle1
    ic      iallu
    dsb     sy                      // now all levels of the cache, line by line
    mrs     x3, clidr_el1
    mov     x4, #0                  // level * 2
level:
    add     x5, x4, x4, lsr #1
    lsr     x5, x3, x5
    and     x5, x5, #7
    cmp     x5, #2                  // no cache for data here
    b.lo    next
    msr     csselr_el1, x4
    isb
    mrs     x5, ccsidr_el1
    and     x6, x5, #7
    add     x6, x6, #4              // size of a line, as a shift
    ubfx    w7, w5, #3, #10         // ways - 1
    clz     w13, w7
    ubfx    w5, w5, #13, #15        // sets - 1
set:
    mov     w14, w7
way:
    lsl     w15, w14, w13
    lsl     w16, w5, w6
    orr     w15, w15, w16
    orr     w15, w15, w4
    dc      cisw, x15
    subs    w14, w14, #1
    b.ge    way
    subs    w5, w5, #1
    b.ge    set
next:
    add     x4, x4, #2
    cmp     x4, #14
    b.lo    level
    dsb     sy
    isb
    ldr     x0, [x21, #0x1a8]       // PongoOS's place for the boot arguments, x21 is the caller's
    mov     w3, #0x8080
    movk    w3, #0x80, lsl #16      // grey
    b       bar
