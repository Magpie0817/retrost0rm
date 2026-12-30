"""Every iOS 6 program lets the system lend it threads for its queues (Grand Central Dispatch). iOS 6 asks the kernel for them
with the number of the queue, iOS 10's kernel wants a class of its own and takes the numbers for the default one. So all work
ran alike, in the background or for a finger on the screen, and what can't wait stood in line behind up to 64 busy threads:
a question to another program could take three seconds.

The release this build starts from (Skeuse v1.2.0) only let each thread look after all queues. These are the later repairs by
Pavel Bibichenko, from Skeuse v1.2.1 to v1.3.0: changes to iOS 6.1.4's library cache as in old_decoders.py. The code is
worker_threads.S."""

ASK = (
    (0x92A86A0, "00" * 46, "80b2032802d81023c34002e080280bd104231b0243f0ff0311f0010f18bf43f00043002105f07ebe162405f085be"),
    (0x92AE3B2, "80b211f0010f", "faf775b900bf"),
)

# A thread comes for the queue that asked now, so it only looks after that one.
OWN_QUEUE = (
    (0x92A8660, "70b44bf67625c0f2b6157d440026002455f8260038b141690c60bff35b8f826a0ab1e1f75dff0136082ef1d370bce2f7a3b8",
     "00202860e2f7b3b8" + "00" * 42),
)

# Two questions to the service that watches files waited for ever if no answer came. Our start guard repairs why answers got
# lost, this is for a start without it. The time limit in ms is the number of the question, that's at hand there: 66 seconds.
# v1.3.0 takes 275 ms, too short for a service that may only be starting.
FILE_EVENTS = (
    (0x24D5954, "3023089100218de8030003a802910321", "002308918de80b0003a840f213113023"),
    (0x24D5BEC, "3423089100218de8030003a802910321", "002308918de80b0003a840f213113423"),
)

CHANGES = ASK + OWN_QUEUE + FILE_EVENTS
