// dk_calendar.m : Calendar and the event pages other apps show. The month, the date above a day and the hours beside it are light.
#include "dk.h"

OWN_DRAWING("EventKitUI")
ART_OF("MobileCal", "monthgradient", .26f, 2) ART_OF("EventKitUI", "bannergradient", .26f, 2) ART_OF("EventKitUI", "dayalldaysplitter", .26f, 2)
TONES(grid, {0, 14,15,17}, {160, 20,21,24}, {255, 66,68,74})
ART_OF_BY("MobileCal", "monthdaytile", grid) ART_OF_BY("MobileCal", "weekview-divider", grid) ART_OF_BY("MobileCal", "all-day-event-divider-fader", grid)
TONES(arrow, {0, 176,186,200}, {128, 206,212,222}, {255, 12,13,15})
ART_OF_BY("EventKitUI", "leftarrow", arrow) ART_OF_BY("EventKitUI", "rightarrow", arrow) ART_OF_BY("MobileCal", "monthdaytilemarker", arrow)
TONES(digits, {0, 196,202,212}, {128, 236,238,243}, {255, 255,255,255})
ART_OF_BY("EventKitUI", "textgradient", digits)
HOOK(void, day, "CalendarMonthDayTile", "drawRect:", "v@:{CGRect}", CGRect r) { dk_white_edges(YES); old_day(self, _cmd, r); dk_white_edges(NO); }
HOOK(void, banner, "EKDayBannerNameView", "drawRect:", "v@:{CGRect}", CGRect r) { dk_white_edges(YES); old_banner(self, _cmd, r); dk_white_edges(NO); }
