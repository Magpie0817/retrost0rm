@ Code for the unused function f_11918 of iOS 6.1.4's BTServer (320 bytes). The addresses are the server's.
.syntax unified
.thumb
.text
.set BASE, 0x11918
.set STATE, 0x242fc0            @ behind the last variable: when the last packet left (8 bytes), its time, the next one's
.macro call to
    bl    Lbase + (\to - BASE)
.endm
Lbase:

@ In the packet builder f_11aa8, instead of reading the time from [r4]. That word is 0 when a stream starts.
@ r2 length, r3 number of SBC frames or 0 for AAC. Gives r0 = time of this packet, r4 = r0 >> 8.
Lclock:
    push  {r1, r2, r3, r6, lr}
    blx   Lbase + (0x14f780 - BASE)     @ mach_absolute_time, 24 MHz
    movw  r5, #((STATE - BASE - 18) & 0xffff)
    movt  r5, #((STATE - BASE - 18) >> 16)
    add   r5, pc                @ this is at BASE + 14
    ldr   r3, [sp, #8]
    lsls  r3, r3, #7            @ SBC: 128 samples in each frame
    it    eq
    moveq.w r3, #1024           @ AAC: one frame in each packet
    ldrd  r2, r6, [r5]
    strd  r0, r1, [r5]
    subs  r0, r0, r2
    sbc   r1, r1, r6
    lsrs  r0, r0, #8
    orr   r0, r0, r1, lsl #24   @ since the last packet, in 256 / 24,000,000 s
    ldrd  r2, r6, [r5, #8]
    movw  r1, #9375             @ up to 0.1 s: nothing was missed
    cmp   r0, r1
    bls   2f
    movw  r1, #625              @ else in samples: r0 * 256 * 44,100 / 24,000,000 = r0 * 294 / 625
    movw  r12, #294
    udiv  r6, r0, r1
    mls   r0, r6, r1, r0
    mul   r0, r0, r12
    udiv  r0, r0, r1
    mla   r0, r6, r12, r0
    adds  r6, r2, r0
2:  ldr   r0, [r4]
    cbnz  r0, 3f
    movs  r6, #0
    movs  r0, #1
    str   r0, [r4]
3:  mov   r0, r6
    add   r3, r6
    strd  r0, r3, [r5, #8]
    lsrs  r4, r0, #8
    pop   {r1, r2, r3, r6, pc}

@ Instead of the parser f_ef5b4(state, bytes, length) for what a headset says: its state is 3 inside of a command.
Lline:
    push  {r4, lr}
    mov   r4, r0
    call  0xef5b4
    cbnz  r0, 1f
    ldrb  r1, [r4, #0xc]
    cmp   r1, #3
    bne   1f
    ldrh  r2, [r4, #0xa]        @ the length so far, without "AT"
    cmp   r2, #14
    blo   1f
    ldr   r1, [r4, #4]
    ldr   r1, [r1]
    movw  r2, #0x492b           @ "+IPH", for +IPHONEACCEV=
    movt  r2, #0x4850
    cmp   r1, r2
    bne   1f
    mov   r0, r4
    adr   r1, Lreturn
    movs  r2, #1
    call  0xef5b4
1:  pop   {r4, pc}
.p2align 2
Lreturn:
    .byte 13, 0
Lend:

@ In f_11aa8 at 0x11aea and in f_1156a4 at 0x115980
Lhooks:
    bl    Lclock + (Lhooks - Lbase) - (0x11aea - BASE)
    nop
Lhook2:
    bl    Lline + (Lhook2 - Lbase) - (0x115980 - BASE)
