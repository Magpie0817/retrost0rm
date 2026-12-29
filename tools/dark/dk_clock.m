// dk_clock.m : Clock. Most of it is black already; the rows of the world clock and of the laps are light, the ground behind the lists is blue, and the stopwatch and the timer have a silver sheen, box and button.
#include "dk.h"

ART_OF("MobileTimer", "worldclock_row", .24f, 2) ART_OF("MobileTimer", "stopwatch_lap_row_background", .24f, 2)
TONES(stripes, {0, 0,0,0}, {60, 15,16,19}, {88, 27,28,32}, {112, 38,40,45}, {255, 90,94,102})
ART_OF_BY("MobileTimer", "stripe_background", stripes)
TONES(sheen, {0, 0,0,0}, {27, 27,27,27}, {60, 37,37,39}, {150, 62,63,67}, {255, 90,92,98})
ART_OF_BY("MobileTimer", "timer_mask", sheen) ART_OF_BY("MobileTimer", "timer_countdown_background", sheen) ART_OF_BY("MobileTimer", "topbackground_whole", sheen)
ART_OF("MobileTimer", "timer_sound_lozenge", .3f, 1.5f) ART_OF_AS("MobileTimer", "timer_chevron", "timer_chevron_selected")
ART_OF("MobileTimer", "button_silver", .34f, 1.7f) ART_OF("MobileTimer", "button_silver_pressed", .26f, 1.7f)
