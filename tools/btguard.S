@ Code for the unused functions f_d50f8 and f_d51c0 of iOS 6.1.4's BTServer (256 bytes at address 0xd50f8).
.syntax unified
.thumb
.text
.set BASE, 0xd50f8
.macro call to
    bl    Lbase + (\to - BASE)
.endm
.macro jump to
    b.w   Lbase + (\to - BASE)
.endm
Lbase:

@ Instead of f_e8310(address) in the connection request handler f_d4a9c. r0 = r4 = address, r6 = 1.
Lcaller:
    push  {r5, lr}
    sub   sp, #0x20
    mov   r1, sp
    call  0x91980           @ is there a link key for this address?
    mov   r5, r0
    cbnz  r5, 1f
    call  0x23278
    call  0x77c8c           @ did a session (the Settings page) ask to be connectable?
    mov   r5, r0
1:  add   sp, #0x20
    cbz   r5, 2f
    mov   r0, r4
    pop.w {r5, lr}
    jump  0xe8310
2:  pop.w {r5, lr}
    jump  0xd4c28           @ the handler's own way to refuse

@ Instead of f_deaf4(status, connection, encrypted) in the encryption change handler f_1209cc.
Lencrypted:
    push  {r0, r1, r2, lr}
    cbnz  r0, 1f
    cmp   r2, #1
    bne   1f
    mov   r2, r1
    adr   r1, Lsize
    adds  r1, #1
    movs  r0, #0x91         @ Read Encryption Key Size
    call  0xe5588
    cbz   r0, 1f
    ldr   r1, [sp, #4]
    bl    Lsize
1:  pop.w {r0, r1, r2, lr}
    jump  0xdeaf4

@ The controller's answer: status, connection or 0, size in bytes.
.p2align 2
Lsize:
    cbz   r1, 2f
    cbnz  r0, 1f
    cmp   r2, #7
    bhs   2f
1:  add.w r0, r1, #0x10
    movs  r1, #5
    jump  0xd4294           @ disconnect
2:  bx    lr
Lend:
