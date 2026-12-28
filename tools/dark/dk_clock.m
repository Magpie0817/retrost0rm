// dk_clock.m : Clock. Most of it is black already; the rows of the world clock and of the laps are light, and the ground behind the lists is blue.
#include "dk.h"

ART_OF("MobileTimer", "worldclock_row", .24f, 2) ART_OF("MobileTimer", "stopwatch_lap_row_background", .24f, 2)
TONES(stripes, {0, 0,0,0}, {60, 15,16,19}, {88, 27,28,32}, {112, 38,40,45}, {255, 90,94,102})
ART_OF_BY("MobileTimer", "stripe_background", stripes)
