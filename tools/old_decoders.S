@ Code for old_decoders.py. Each piece belongs to its own place in the library cache.
.syntax unified
.thumb
.text

@ The free space between the load commands and the code of MIME.framework. Registers as in the methods it's called from.
.macro mail op, to
    \op  Lmail + (\to - 0x3520acd0)
.endm
.set Lleave, Lmail + (0x3520d4f4 - 0x3520acd0)
Lmail:
@ _flushToDisk:capacity: had nothing to write and left. Now only if the file is long enough: r4 self, r6 wanted.
    ldr   r0, [r4, #0x10]       @ _capacity
    cmp   r0, r6
    bhs.w Lleave
    mail  b.w, 0x3520d3d4
@ Instead of ftruncate.
    push  {r7, lr}
    mail  blx, 0x352352c8
    cbnz  r0, 1f
    pop   {r7, pc}
1:  udf   #0
@ appendBytes:length: just before it writes: r5 self, r4 _bytes, sl old length, fp new bytes.
    ldr   r1, [r5, #0x10]       @ _capacity
    adds.w r2, sl, fp
    bcs   2f
    cmp   r1, r2
    blo   2f
    adds  r0, r4, #1            @ 0: mmap failed, 1: no memory
    cmp   r0, #1
    bls   3f
    add.w r5, r4, sl
    mail  b.w, 0x3520cb6a
2:  cmp   sl, r1
    it    hi
    movhi sl, r1
3:  str.w sl, [r5, #8]          @ _length as it was
    adds  r0, r4, #1
    it    eq
    streq r0, [r5, #4]
    mail  b.w, 0x3520cbac

@ CTRunGetGlyphCount, 0x31802c94.
.p2align 2
Lglyphs:
    cbz   r0, 1f
    ldr   r0, [r0, #0x14]
    ldr   r0, [r0, #0x58]
    bic.w r0, r0, r0, asr #31
1:  bx    lr
    nop
    nop

@ SEC_ASN1DecoderUpdate: how long may this element be? Apple only looked at elements with a stated length, so one without a
@ length inside a string with a fixed one could be longer than the memory for that string.
@ r4 element, r6 = 1, r5 the kinds of places that aren't an enclosing element.
@ It goes to 0x32eaf920, and the error is 26 bytes before it.
.p2align 2
    .space 28
.set Lerror, Llength - 26
Llength:
    ldr   r1, [r4, #0x30]       @ contents_length
    str   r1, [r4, #0x34]       @ pending
    mov   r0, r4
1:  ldr   r0, [r0, #0x10]       @ parent
    cbz   r0, 2f
    ldr   r2, [r0, #0x18]       @ place
    lsl.w r2, r6, r2
    tst   r2, r5
    bne   1b
    ldrb.w r2, [r0, #0x4f]      @ the enclosing element has no stated length: nothing to compare with
    cbnz  r2, 2f
    ldrb.w r2, [r4, #0x4f]      @ this one has none: counts as 2 GB
    ldr   r3, [r4, #0x38]       @ consumed
    ldr   r0, [r0, #0x34]
    orr.w r2, r1, r2, lsl #31
    add   r2, r3
    cmp   r2, r0
    bhi   Lerror                @ status = decodeError
2:
Lend:
