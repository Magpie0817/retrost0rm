// cc -Wall -Wextra -Werror tools/swipeback/test_logic.c -o /tmp/test_logic && /tmp/test_logic
#include <math.h>
#include <stdio.h>
#include "swipe_logic.h"

static int failed;
#define CHECK(what) do { if (!(what)) { failed++; printf("line %d: %s\n", __LINE__, #what); } } while (0)

// Moves a finger in even steps at 60 a second. Gives the first answer that isn't "wait".
static int drag(Swipe *s, float dx, float dy, int steps) {
    swipe_down(s, 10, 200, 100);
    for (int i = 1; i <= steps; i++) {
        int answer = swipe_move(s, 10 + dx * i / steps, 200 + dy * i / steps, 100 + i / 60.);
        if (answer != SWIPE_WAIT)
            return answer;
    }
    return SWIPE_WAIT;
}

int main(void) {
    Swipe s;
    // Starts: straight, a bit slanted, very fast, very slow
    CHECK(drag(&s, 100, 0, 10) == SWIPE_GO);
    CHECK(drag(&s, 100, 40, 10) == SWIPE_GO);
    CHECK(drag(&s, 100, -40, 10) == SWIPE_GO);
    CHECK(drag(&s, 300, 20, 3) == SWIPE_GO);
    CHECK(drag(&s, 60, 5, 120) == SWIPE_GO);
    // Doesn't: a tap, scrolling, a slanted scroll, to the left
    CHECK(drag(&s, 0, 0, 5) == SWIPE_WAIT);
    CHECK(drag(&s, 5, 4, 5) == SWIPE_WAIT);
    CHECK(drag(&s, 0, 100, 10) == SWIPE_NO);
    CHECK(drag(&s, 0, -100, 10) == SWIPE_NO);
    CHECK(drag(&s, 60, 100, 10) == SWIPE_NO);
    CHECK(drag(&s, 80, 78, 10) == SWIPE_NO);
    CHECK(drag(&s, -10, 0, 5) == SWIPE_NO);
    // It decides in time: before a list scrolls (10 points) if it's clearly sideways, and always within 34
    for (int angle = 0; angle < 360; angle++) {
        float dx = cosf(angle * M_PI / 180), dy = sinf(angle * M_PI / 180);
        swipe_down(&s, 10, 200, 0);
        int answer = SWIPE_WAIT, at = 0;
        while (answer == SWIPE_WAIT && at < 1000)
            at++, answer = swipe_move(&s, 10 + dx * at / 10, 200 + dy * at / 10, at / 600.);
        CHECK(at <= 340);
        if (fabsf(fabsf(dy) * 1.5f - dx) > .02f)
            CHECK((answer == SWIPE_GO) == (dx > 0 && fabsf(dy) * 1.5f < dx));
        if (dx > 0 && fabsf(dy) < .5f)
            CHECK(at <= 99);
    }
    // The page starts at 0 without a jump, follows one to one, and stays on the screen
    swipe_down(&s, 10, 200, 0);
    swipe_move(&s, 18, 200, .1);
    CHECK(swipe_shift(&s, 375) == 0);
    swipe_move(&s, 118, 200, .2);
    CHECK(swipe_shift(&s, 375) == 100);
    swipe_move(&s, 500, 200, .3);
    CHECK(swipe_shift(&s, 375) == 375);
    swipe_move(&s, -20, 200, .4);
    CHECK(swipe_shift(&s, 375) == 0);
    // Speed: 10 points in each 1/60 are 600 a second, a finger that rested has none, back is negative
    swipe_down(&s, 0, 0, 5);
    for (int i = 1; i <= 30; i++)
        swipe_move(&s, i * 10, 0, 5 + i / 60.);
    CHECK(fabsf(swipe_speed(&s, 5 + 30 / 60.) - 600) < 5);
    CHECK(swipe_speed(&s, 5.65) == 0);
    for (int i = 1; i <= 10; i++)
        swipe_move(&s, 300 - i * 10, 0, 5.5 + i / 60.);
    CHECK(fabsf(swipe_speed(&s, 5.5 + 10 / 60.) + 600) < 5);
    swipe_down(&s, 0, 0, 5);
    CHECK(swipe_speed(&s, 5) == 0);
    // Letting go
    CHECK(swipe_finishes(200, 375, 0));
    CHECK(!swipe_finishes(180, 375, 0));
    CHECK(swipe_finishes(40, 375, 500));
    CHECK(!swipe_finishes(300, 375, -500));
    CHECK(swipe_finishes(300, 375, -100));
    CHECK(!swipe_finishes(0, 375, 0));
    // The rest: never abrupt, never slower than iOS 6's own animation, always ends exactly
    for (float left = 1; left <= 667; left += 1)
        for (float speed = -3000; speed <= 6000; speed += 500) {
            float time = swipe_time(left, 667, speed);
            CHECK(time >= .1f && time <= .3501f);
        }
    CHECK(swipe_time(0, 375, 0) == 0);
    CHECK(swipe_time(10, 0, 0) == 0);
    // The curve for the rest is part * (2 - part): at the start twice the average speed, at the end none
    for (float t = 0; t <= 1; t += .01f) {
        float a = 3 * t * (1 - t) * (1 - t), b = 3 * t * t * (1 - t), c = t * t * t;
        float part = a * SWIPE_CURVE_X1 + b * SWIPE_CURVE_X2 + c, way = a * SWIPE_CURVE_Y1 + b * SWIPE_CURVE_Y2 + c;
        CHECK(fabsf(way - part * (2 - part)) < .0001f);
    }
    // A very long drag doesn't run out of room
    swipe_down(&s, 0, 0, 0);
    for (int i = 1; i < (1 << 20) + 100; i++)
        swipe_note(&s, i % 300, i / 60.);
    CHECK(s.count >= 8 && s.count < 1 << 20);
    puts(failed ? "FAILED" : "all right");
    return failed != 0;
}
