@ Code for worker_threads.py. Each piece belongs to its own place in the library cache.
.syntax unified
.thumb
.text

@ _pthread_workqueue_addthreads_np: r0 queue, r1 bit 0 "overcommit": a thread now, even if all places are taken, r2 how many.
@ iOS 6 knows the queues 0 high, 1 default, 2 low, 3 background and 128 not interactive. iOS 10 wants a class as one of the bits
@ 8 to 13, 0xff below it for "exactly this class", and overcommit as bit 31.
Lask:
    uxth  r0, r0
    cmp   r0, #3
    bhi   1f
    movs  r3, #0x10             @ high: user initiated. The next ones: default, utility, background
    lsrs  r3, r0
    b     2f
1:  cmp   r0, #128
    bne   3f
    movs  r3, #4                @ utility
2:  lsls  r3, r3, #8
    orr   r3, r3, #0xff
    tst.w r1, #1
    it    ne
    orrne r3, r3, #0x80000000
    movs  r1, #0
    b.w   Lask + (0x392ae3c4 - 0x392a86a0)      @ Apple's system call and errors
3:  movs  r4, #22               @ EINVAL
    b.w   Lask + (0x392ae3d8 - 0x392a86a0)

@ _dispatch_worker_thread2, just before it empties its queue r4: r5 is the queue's context, its first word says that a thread is
@ on its way. Then on with Apple's code.
.p2align 2
Lown:
    movs  r0, #0
    str   r0, [r5]
    b.w   Lown + (0x3928a7ce - 0x392a8660)
