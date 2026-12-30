@ Code for overlay.py: an addition to Celestial in the camera service's own copy of the library cache.
@ An app that switches its pictures off and on again gets none any more if that takes less than a tenth of a second: the start
@ comes while the stop is still going on, and is answered with success and forgotten. The Camera app does it after each panorama.
@ An iPhone 5 needs seconds for that panorama, this phone doesn't. So the start waits for the end of the stop.
@ r6 is the recorder's storage: byte 8 "pictures for an app, no file", 0xc1 "going on", 0xc0 "wanted".
.syntax unified
.thumb
.text
.globl start
start:
    push  {r4, lr}
    ldrb  r0, [r6, #8]
    cbz   r0, 2f
    mov   r4, #400              @ two seconds at most
1:  ldrb  r0, [r6, #0xc1]
    cbz   r0, 2f
    ldrb  r0, [r6, #0xc0]
    cbnz  r0, 2f
    movw  r0, #5000
    blx   start - (0x33e94efc - 0x33e94ea8)     @ usleep
    subs  r4, r4, #1
    bne   1b
2:  pop   {r4, pc}

@ In place of the second question for the storage, which r6 already has.
.p2align 2
.globl call
call:
    bl    call + (0x33e94efc - 0x33e2d478)
    mov   r0, r6
