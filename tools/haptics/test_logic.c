// cc -Wall -Wextra -Werror tools/haptics/test_logic.c -o /tmp/test_logic && /tmp/test_logic
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include "haptic_logic.h"

static int failed;
#define CHECK(what) do { if (!(what)) { failed++; printf("line %d: %s\n", __LINE__, #what); } } while (0)

// Moves a slider of 280 points at this speed (points per second), 60 times a second. Gives what was felt, added up.
static int taps;
static int drag(Slide *s, const void *what, double *now, float from, float to, float speed) {
    int sum = 0;
    taps = 0;
    for (float at = from;; at += (to > from ? speed : -speed) / 60) {
        int over = to > from ? at >= to : at <= to;
        float x = over ? to : at;
        int hard = slide_moves(s, what, x, x <= 0 ? 1 : x >= 280 ? 2 : 0, *now += 1 / 60.);
        sum += hard;
        taps += hard > 0;
        if (over)
            return sum;
    }
}
static void sliders(void) {
    static int a, b; // two sliders
    double now = 1000;
    Slide s = {0};
    // Slowly to an end: once, and as weak as it gets. Fast: strong. In between: in between.
    CHECK(drag(&s, &a, &now, 100, 280, 60) == 30 && taps == 1);
    CHECK(drag(&s, &a, &now, 280, 0, 5000) == 60 && taps == 1);
    CHECK(drag(&s, &a, &now, 0, 140, 900) == 0);
    int hard = drag(&s, &a, &now, 140, 280, 900);
    CHECK(taps == 1 && hard >= 40 && hard <= 45);
    // Resting or pressing on at the end isn't felt again
    for (int i = 0; i < 60; i++)
        CHECK(!slide_moves(&s, &a, 280, 2, now += 1 / 60.));
    CHECK(drag(&s, &a, &now, 279, 280, 60) == 30);
    // A slider that starts at an end was there before, and another one doesn't take over what this one did
    CHECK(!slide_moves(&s, &b, 0, 1, now += 1));
    CHECK(!slide_moves(&s, &b, 40, 0, now += 1 / 60.));
    CHECK(slide_moves(&s, &b, 0, 1, now += 1 / 60.) == 60);
    CHECK(!slide_moves(&s, &a, 280, 2, now += 1));
    // From one end to the other in one go, long after the last step, and twice at the same moment
    CHECK(slide_moves(&s, &a, 0, 1, now += 1 / 60.) == 60);
    CHECK(slide_moves(&s, &a, 280, 2, now += 5) == 30);
    CHECK(slide_moves(&s, &a, 0, 1, now) == 30);
    // Always within Apple's bounds
    for (float speed = 1; speed < 100000; speed *= 1.3f) {
        drag(&s, &a, &now, 0, 140, 600);
        hard = drag(&s, &a, &now, 140, 280, speed);
        CHECK(taps == 1 && hard >= 30 && hard <= 60);
    }
}

// Pulls the list to these heights, given in percent. Counts how often it lands and starts the engine.
static int lands, starts;
static void pull(const int *way, int count) {
    int sheet = 0;
    lands = starts = 0;
    for (int i = 0; i < count; i++) {
        int moves = sheet_moves(&sheet, way[i] / 100.f);
        lands += moves == SHEET_LANDS;
        starts += moves == SHEET_READY;
    }
}
#define PULL(...) pull((const int[]){__VA_ARGS__}, sizeof (int[]){__VA_ARGS__} / sizeof(int))
static void sheets(void) {
    PULL(0, 5, 20, 40, 60, 80, 99, 100);
    CHECK(lands == 1 && starts == 1);
    PULL(0, 30, 70, 100, 97, 94, 98, 100, 99, 100, 100); // it bounces
    CHECK(lands == 1 && starts == 1);
    PULL(0, 30, 60, 40, 10, 0); // let go halfway
    CHECK(lands == 0 && starts == 1);
    PULL(0, 50, 100, 60, 100); // back up and down again
    CHECK(lands == 2 && starts == 1);
    PULL(0, 50, 100, 50, 0, 50, 100); // closed and opened
    CHECK(lands == 2 && starts == 2);
    PULL(0, 100, 100, 0, 100); // without an animation nothing lands
    CHECK(lands == 0 && starts == 0);
    PULL(0, 60, 104, 100, 98, 100); // further than the end
    CHECK(lands == 1);
}

// Turns the compass, and says whether every mark on the way was felt once
static int turn(Needle *n, double from, double to, double step) {
    int felt = 0, marks = 0;
    needle_moves(n, fmod(from + 3600, 360));
    for (double at = from, last = from; step > 0 ? at <= to : at >= to; last = at, at += step) {
        felt += needle_moves(n, fmod(at + 3600, 360));
        marks += abs((int)floor(at / 30) - (int)floor(last / 30));
    }
    return felt == marks;
}
static void compass(void) {
    // Twice around in both directions, whatever the steps are
    for (double step = .1; step < 29; step += .37) {
        Needle n = {0};
        CHECK(turn(&n, 5.01, 725, step));
        CHECK(turn(&n, 725.01, 5, -step));
    }
    // The first heading says nothing, and none after a pause without one
    Needle n = {0};
    CHECK(!needle_moves(&n, 90));
    CHECK(!needle_moves(&n, -1));
    CHECK(!needle_moves(&n, 200));
    CHECK(needle_moves(&n, 211));
    // It trembles at a mark
    int felt = 0;
    for (int i = 0; i < 500; i++)
        felt += needle_moves(&n, 240 + (i * 7919 % 50 - 25) / 10.);
    CHECK(felt == 1);
    // And at north
    needle_moves(&n, 350);
    felt = 0;
    for (int i = 0; i < 500; i++)
        felt += needle_moves(&n, fmod(360 + (i * 7919 % 50 - 25) / 10., 360));
    CHECK(felt == 1);
    // Turned away and back
    CHECK(turn(&n, 2.5, 10, 1));
    CHECK(turn(&n, 10.5, -5, -1));
    // Several marks in one step are one tap
    CHECK(needle_moves(&n, 100) == 1);
}

int main(void) {
    sliders();
    sheets();
    compass();
    printf("%d failed\n", failed);
    return failed != 0;
}
