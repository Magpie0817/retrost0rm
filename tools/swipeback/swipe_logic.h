// When a finger at the left edge means "go back", and what happens when it lets go. Points and seconds.
// Plain C without any iOS, so test_logic.c can check it on a Mac.
enum { SWIPE_WAIT, SWIPE_GO, SWIPE_NO };
#define SWIPE_EDGE 24.f   // the finger has to start this close to the edge
#define SWIPE_START 8.f   // and move this far. Lists start to scroll after 10.
#define SWIPE_FAST 300.f  // points per second

typedef struct {
    float x0, y0, x;
    int count;
    struct { float x; double t; } last[8];
} Swipe;

static void swipe_note(Swipe *s, float x, double t) {
    s->x = x;
    s->last[s->count % 8].x = x;
    s->last[s->count % 8].t = t;
    if (++s->count == 1 << 20)
        s->count = 8;
}
static void swipe_down(Swipe *s, float x, float y, double t) {
    s->count = 0;
    s->x0 = x;
    s->y0 = y;
    swipe_note(s, x, t);
}
static int swipe_move(Swipe *s, float x, float y, double t) {
    float right = x - s->x0, side = y > s->y0 ? y - s->y0 : s->y0 - y;
    swipe_note(s, x, t);
    if (right <= -SWIPE_START || (side >= SWIPE_START && side >= right))
        return SWIPE_NO;
    if (right >= SWIPE_START && right >= side * 1.5f)
        return SWIPE_GO;
    return right >= 3 * SWIPE_START ? SWIPE_NO : SWIPE_WAIT;
}
// How far the page has to move. The way to the start doesn't count, so it doesn't jump.
static float swipe_shift(const Swipe *s, float width) {
    float shift = s->x - s->x0 - SWIPE_START;
    return shift < 0 ? 0 : shift > width ? width : shift;
}
// To the right in the last tenth of a second, 0 for a finger that rested
static float swipe_speed(const Swipe *s, double now) {
    int kept = s->count < 8 ? s->count : 8;
    for (int i = kept; i > 0; i--) {
        int at = (s->count - i) % 8;
        double ago = now - s->last[at].t;
        if (ago > .1)
            continue;
        return ago < .004 ? 0 : (float)((s->x - s->last[at].x) / ago);
    }
    return 0;
}
static int swipe_finishes(float shift, float width, float speed) {
    return speed >= SWIPE_FAST || (shift > width / 2 && speed > -SWIPE_FAST);
}
// The page goes on as fast as the finger was, but the rest never takes longer than iOS 6's own animation
static float swipe_time(float left, float width, float speed) {
    if (left <= 0 || width <= 0)
        return 0;
    float time = .35f * left / width;
    if (time < .15f)
        time = .15f;
    if (speed > 0 && 2 * left / speed < time)
        time = 2 * left / speed;
    return time < .1f ? .1f : time;
}
// The curve for the rest, as the control points of a Bézier curve: part * (2 - part). It starts at twice the average
// speed, which is the finger's (see swipe_time), and slows down evenly.
#define SWIPE_CURVE_X1 (1 / 3.f)
#define SWIPE_CURVE_Y1 (2 / 3.f)
#define SWIPE_CURVE_X2 (2 / 3.f)
#define SWIPE_CURVE_Y2 1.f
