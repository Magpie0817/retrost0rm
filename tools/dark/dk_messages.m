// dk_messages.m : Messages (ChatKit). The balloons keep Apple's gloss in deeper colours, so white text can be read on them; the bar for typing is
// dark gloss like the other bars.
#include "dk.h"

TONES(grey, {0, 0,0,0}, {115, 14,15,17}, {221, 58,60,66}, {236, 72,75,81}, {255, 104,107,114})
TONES(blue, {0, 0,0,0}, {52, 6,16,44}, {187, 24,78,164}, {222, 36,100,188}, {255, 92,150,222})
TONES(green, {0, 0,0,0}, {47, 4,34,10}, {172, 32,96,28}, {204, 48,120,36}, {255, 112,168,92})
ART_OF_BY("ChatKit", "Balloon_2", grey) ART_OF_BY("ChatKit", "Balloon_Blue", blue) ART_OF_BY("ChatKit", "Balloon_1", green)
ART_OF_BY("ChatKit", "ImageBubbleUntailed-Blue", blue) ART_OF_BY("ChatKit", "ImageBubbleUntailed-Green", green) ART_OF_BY("ChatKit", "select-text-bubble", blue)
ART_OF("ChatKit", "typing-status", .32f, 2)

TONES(bar, {0, 0,0,0}, {166, 8,8,9}, {197, 38,39,43}, {240, 66,68,74}, {255, 92,95,102})
ART_OF_BY("ChatKit", "MessageEntryBG", bar) ART_OF_BY("ChatKit", "input-field-cover", bar)

// Delete, Forward, Move: big buttons on the toolbar in Messages and Mail. The class brings the artwork of navigation bars with it.
static BOOL g_big;
HOOK(void, big, "MailToolbarButton", "updateForMiniBarState:", "v@:c", BOOL mini) { g_big = YES; old_big(self, _cmd, mini); g_big = NO; }
HOOK(UIImage *, kit, "UIImage", "+kitImageNamed:", "@@:@", NSString *name) {
    static NSString *const t[][2] = {{@"UINavigationBarDefaultButton.png", @"UINavigationBarBlackOpaqueButton.png"}, {@"UINavigationBarDefaultButtonPressed.png", @"UINavigationBarBlackOpaqueButtonPressed.png"},
        {@"UINavigationBarMiniDefaultButton.png", @"UINavigationBarMiniBlackOpaqueButton.png"}, {@"UINavigationBarMiniDefaultButtonPressed.png", @"UINavigationBarMiniBlackOpaqueButtonPressed.png"}};
    for (int i = 0; g_big && i < 4; i++) if ([name isEqualToString:t[i][0]]) name = t[i][1];
    return old_kit(self, _cmd, name);
}
