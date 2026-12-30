@ The code of webkit6_fix.py for the engine of WebKit6 1.1.3. The numbers are its addresses, which are its file offsets too.

@ 1. Its Brotli 1.2.0 has CVE-2026-111497: when a block is over and there is only one kind of block, the data is broken, but it
@ thinks that it only isn't complete. It then copies all the rest into a place of 8 bytes, or never stops. Brotli 1.2.1 stops
@ with an error. Here it drops the rest and waits for more in vain, so the page or the font ends at that place.
@ r0 = the decoder: 0x10 next_in, 0x14 guard_in, 0x18 last_in. Above guard_in only the careful half of the decoder works.
.syntax unified
.thumb

.macro at address
.org \address - 0x149f998
.endm

leave:                          @ the fast half: r0 = where to go on, lr = literals left, r12 = position
at 0x14a0dc0                    @ unused space between two functions
drop:   ldr r1, [r0, #0x18]
        str r1, [r0, #0x10]
        b.w not_complete

@ There's a careful and a fast function for commands, distances and literals. They come here when there is only one kind of block.
at 0x14a0f62                    @ commands, careful
        blo.w drop
at 0x14a11ac                    @ returns 0. All three careful ones have the same end.
not_complete:
at 0x14a11e6                    @ commands, fast. Before, in all three fast ones: it lo; bxlo lr
        blo.w careful
at 0x14a13b6                    @ distances, careful
        blo.w drop
at 0x14a1644                    @ distances, fast
        blo.w away
at 0x14a181e                    @ literals, careful
        blo.w drop
at 0x14a1ade                    @ literals, fast
        blo.w careful
at 0x14a2352                    @ unused space between two functions
careful: ldr.w r12, [r0, #0x10]
        str.w r12, [r0, #0x14]
        bx lr
at 0x14a9120                    @ unused space between two functions
away:   mov r12, r4             @ The fast half doesn't look at guard_in before it reads the distance.
        movs r0, #9
        mov.w lr, #0
        b.w leave

@ 2. An app without the permission for its own compiled code, such as the Wi-Fi login window, gets no memory for it. The engine then
@ asks for ordinary memory (r3 without MAP_JIT). iOS 6 with its own kernel lets code run there, iOS 10's kernel doesn't, so the app
@ crashed at the first script. Without that second try, the engine switches compiled code off and runs the scripts itself.
.section __TEXT,__memory,regular,pure_instructions
.thumb
.org 0                          @ at 0x2585f48, before: bne second_try
        nop
