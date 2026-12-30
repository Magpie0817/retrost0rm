// When a slider, the notification list and the compass are felt, with the numbers from iOS 10 and 15.
// Plain C without any iOS, so test_logic.c can check it on a Mac.

// A slider taps when it arrives at an end, and harder the faster it came: 30 to 60 percent
typedef struct {
    const void *what;
    float at, speed; // points, and points per second
    double time;
    int end;
} Slide;
static int slide_moves(Slide *s, const void *what, float at, int end, double now) {
    double time = now - s->time;
    int known = s->what == what, arrives = known && end && end != s->end;
    float way = at > s->at ? at - s->at : s->at - at;
    float before = known && time < .1 ? s->speed : 0, speed = known && time > 0 && time < .1 ? way / time : 0;
    *s = (Slide){what, at, speed, now, end};
    if (!arrives)
        return 0;
    // The end cuts the last step short, so the one before it counts, too
    float strength = (speed > before ? speed : before) * .05f;
    return strength < 30 ? 30 : strength > 60 ? 60 : strength;
}

// The notification list taps once when it lands at the bottom, however much it bounces there
enum { SHEET_UP, SHEET_COMING, SHEET_DOWN };
enum { SHEET_QUIET, SHEET_READY, SHEET_LANDS };
static int sheet_moves(int *sheet, float part) {
    int was = *sheet;
    if (part < .25f)
        *sheet = SHEET_UP;
    else if (part >= .999f)
        *sheet = SHEET_DOWN;
    else if (was == SHEET_UP || part < .75f)
        *sheet = SHEET_COMING;
    if (was == SHEET_UP && *sheet == SHEET_COMING)
        return SHEET_READY;
    return was == SHEET_COMING && *sheet == SHEET_DOWN ? SHEET_LANDS : SHEET_QUIET;
}

// The compass taps every 30 degrees. If it trembles at a mark, it only taps once.
typedef struct {
    double at;
    int known, mark; // the mark that was felt last
} Needle;
static int needle_moves(Needle *n, double degrees) {
    double before = n->at, low = before < degrees ? before : degrees, high = before < degrees ? degrees : before;
    int known = n->known;
    n->at = degrees;
    n->known = degrees >= 0;
    if (!known || !n->known)
        return n->mark = 0;
    int round = high - low > 180, mark = round ? 12 : (int)(high / 30); // over north from 359 to 0
    int passes = round || mark * 30 > low;
    double away = degrees - (n->mark - 1) * 30;
    away = away < 0 ? -away : away;
    away = away > 180 ? 360 - away : away;
    mark = mark % 12 + 1;
    if (passes && (mark != n->mark || away > 3)) {
        n->mark = mark;
        return 1;
    }
    if (away > 3)
        n->mark = 0;
    return 0;
}
