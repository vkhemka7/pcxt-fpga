// Host test of sw/pad_map.c (the controller-to-keys code that runs on the MicroBlaze).
//   cc -Wall -o /tmp/test_pad_map tools/test_pad_map.c sw/pad_map.c && /tmp/test_pad_map
// Prints ALL PASSED or the failing checks.
#include <stdio.h>
#include <string.h>
#include "../sw/pad_map.h"

static int fails = 0, checks = 0;
#define CHECK(c, msg) do { checks++; if (!(c)) { fails++; printf("FAIL line %d: %s\n", __LINE__, msg); } } while (0)

// a USB DualSense report 01h with the given sticks, triggers, D-pad and button bytes
static void ds_report(pm_u8 *r, pm_u8 lx, pm_u8 ly, pm_u8 rx, pm_u8 ry, pm_u8 l2, pm_u8 r2,
                      pm_u8 b0, pm_u8 b1, pm_u8 b2)
{
    memset(r, 0, 64);
    r[0] = 0x01; r[1] = lx; r[2] = ly; r[3] = rx; r[4] = ry; r[5] = l2; r[6] = r2;
    r[7] = 0x5A;                                   // sequence counter: must be ignored
    r[8] = b0; r[9] = b1; r[10] = b2;
}

static int has(const pm_u8 k[6], pm_u8 u)
{
    for (int i = 0; i < 6; i++) if (k[i] == u) return 1;
    return 0;
}

static int nkeys(const pm_u8 k[6])
{
    int n = 0;
    for (int i = 0; i < 6; i++) if (k[i]) n++;
    return n;
}

static void run(const pm_u8 *r, int kind, pm_u8 *mods, pm_u8 keys[6])
{
    pad_state_t st;
    int ok = pad_parse(kind, r, 64, &st);
    CHECK(ok, "report parses");
    pad_to_keys(&st, mods, keys);
}

int main(void)
{
    pm_u8 r[64], mods, keys[6];

    // ids
    CHECK(pad_kind(0x054C, 0x0CE6) == PAD_DUALSENSE, "DualSense id");
    CHECK(pad_kind(0x054C, 0x09CC) == PAD_DS4, "DS4 id");
    CHECK(pad_kind(0x046D, 0xC21D) == PAD_NONE, "other vendor");

    // at rest: nothing
    pad_map_reset();
    ds_report(r, 128, 128, 128, 128, 0, 0, 0x08, 0, 0);
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(mods == 0 && nkeys(keys) == 0, "rest = no keys");

    // small stick drift stays quiet
    ds_report(r, 150, 100, 110, 160, 30, 50, 0x08, 0, 0);
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(mods == 0 && nkeys(keys) == 0, "drift = no keys");

    // buttons
    ds_report(r, 128, 128, 128, 128, 0, 0, 0x08 | 0x20, 0, 0);          // Cross
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(has(keys, 0x28) && nkeys(keys) == 1, "Cross = Enter");
    ds_report(r, 128, 128, 128, 128, 0, 0, 0x08 | 0x10 | 0x80, 0x20, 0);   // Square, Triangle, Options
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(has(keys, 0x2C) && has(keys, 0x2B) && has(keys, 0x29) && nkeys(keys) == 3, "Square Space, Triangle Tab, Options Esc");
    ds_report(r, 128, 128, 128, 128, 0, 0, 0x08 | 0x40, 0x01 | 0x02 | 0x10, 0x02);  // Circle, L1, R1, Create, touchpad
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(mods == 0x04, "Circle = Alt");
    CHECK(has(keys, 0x2F) && has(keys, 0x30) && has(keys, 0x1C) && has(keys, 0x2B), "L1 [, R1 ], Create Y, touchpad Tab");

    // triggers with hysteresis
    pad_map_reset();
    ds_report(r, 128, 128, 128, 128, 0, 200, 0x08, 0x08, 0);           // R2 pressed far
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(mods == 0x01, "R2 = Ctrl");
    ds_report(r, 128, 128, 128, 128, 0, 80, 0x08, 0x08, 0);            // between the thresholds: stays on
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(mods == 0x01, "R2 at 80 still held");
    ds_report(r, 128, 128, 128, 128, 0, 40, 0x08, 0, 0);               // released
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(mods == 0x00, "R2 released below 60");
    ds_report(r, 128, 128, 128, 128, 90, 90, 0x08, 0x0C, 0);           // both at 90 from off: not yet
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(mods == 0x00, "triggers at 90 from off stay off");
    ds_report(r, 128, 128, 128, 128, 255, 0, 0x08, 0x04, 0);           // L2 = run
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(mods == 0x02, "L2 = Shift");
    ds_report(r, 128, 128, 128, 128, 0, 0, 0x08, 0x40, 0);             // L3 = run too
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(mods == 0x02, "L3 = Shift");

    // sticks with hysteresis
    pad_map_reset();
    ds_report(r, 128, 20, 128, 128, 0, 0, 0x08, 0, 0);                 // left stick up
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(has(keys, 0x52) && nkeys(keys) == 1, "left stick up = Up");
    ds_report(r, 128, 80, 128, 128, 0, 0, 0x08, 0, 0);                 // d = -48: still held
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(has(keys, 0x52), "stick at -48 still held");
    ds_report(r, 128, 100, 128, 128, 0, 0, 0x08, 0, 0);                // d = -28: released
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(nkeys(keys) == 0, "stick at -28 released");
    ds_report(r, 128, 80, 128, 128, 0, 0, 0x08, 0, 0);                 // d = -48 from released: off
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(nkeys(keys) == 0, "stick at -48 from released stays off");
    ds_report(r, 255, 255, 0, 128, 0, 0, 0x08, 0, 0);                  // down-right, right stick left
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(has(keys, 0x51) && has(keys, 0x37) && has(keys, 0x50) && nkeys(keys) == 3,
          "left stick down-right = Down + '.', right stick left = Left");
    ds_report(r, 0, 128, 255, 128, 0, 0, 0x08, 0, 0);
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(has(keys, 0x36) && has(keys, 0x4F) && nkeys(keys) == 2, "left stick left = ',', right stick right = Right");

    // D-pad, all eight directions
    pad_map_reset();
    {
        static const pm_u8 want[8][2] = { {0x52, 0}, {0x52, 0x4F}, {0x4F, 0}, {0x51, 0x4F},
                                          {0x51, 0}, {0x51, 0x50}, {0x50, 0}, {0x52, 0x50} };
        for (int h = 0; h < 8; h++) {
            ds_report(r, 128, 128, 128, 128, 0, 0, (pm_u8)h, 0, 0);
            run(r, PAD_DUALSENSE, &mods, keys);
            int ok = has(keys, want[h][0]) && (want[h][1] == 0 ? nkeys(keys) == 1 : has(keys, want[h][1]) && nkeys(keys) == 2);
            CHECK(ok, "D-pad direction");
        }
    }
    // D-pad up and stick up together: Up once
    ds_report(r, 128, 0, 128, 128, 0, 0, 0x00, 0, 0);
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(has(keys, 0x52) && nkeys(keys) == 1, "Up not doubled");

    // more than six keys: the first six by priority
    pad_map_reset();
    ds_report(r, 0, 0, 255, 128, 0, 0, 0x08 | 0x10 | 0x20 | 0x80, 0x01 | 0x02 | 0x10 | 0x20, 0);
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(nkeys(keys) == 6 && has(keys, 0x52) && has(keys, 0x4F) && has(keys, 0x36) && has(keys, 0x28)
          && has(keys, 0x2C) && has(keys, 0x29), "seven-plus keys: arrows and Enter first");

    // Bluetooth DualSense report 31h (the Mac test tool may see it): one extra byte
    pad_map_reset();
    memset(r, 0, 64);
    r[0] = 0x31; r[1] = 0x10; r[2] = 128; r[3] = 128; r[4] = 128; r[5] = 128; r[9] = 0x08 | 0x20;
    run(r, PAD_DUALSENSE, &mods, keys);
    CHECK(has(keys, 0x28) && nkeys(keys) == 1, "Bluetooth 31h report");

    // DualShock 4 USB report: buttons before the triggers
    pad_map_reset();
    memset(r, 0, 64);
    r[0] = 0x01; r[1] = 128; r[2] = 128; r[3] = 128; r[4] = 128;
    r[5] = 0x08 | 0x20; r[6] = 0x08; r[7] = 0xFC | 0x00; r[8] = 0; r[9] = 255;   // Cross, R2 bit, counter bits set, R2 full
    run(r, PAD_DS4, &mods, keys);
    CHECK(has(keys, 0x28) && mods == 0x01 && nkeys(keys) == 1, "DS4: Cross = Enter, R2 = Ctrl, counter ignored");

    // other report IDs are skipped
    {
        pad_state_t st;
        memset(r, 0, 64); r[0] = 0x05;
        CHECK(!pad_parse(PAD_DUALSENSE, r, 64, &st), "report 05h skipped");
    }

    // configuration descriptor like a DualSense: audio interfaces 0-2 (one with an isochronous IN
    // endpoint and one with an interrupt IN decoy), then HID interface 3 with endpoints 84h IN, 03h OUT
    {
        static const pm_u8 cfg[] = {
            0x09, 0x02, 0x00, 0x00, 0x04, 0x01, 0x00, 0xC0, 0xFA,          // configuration 1, 4 interfaces
            0x09, 0x04, 0x00, 0x00, 0x00, 0x01, 0x01, 0x00, 0x00,          // interface 0: audio control
            0x0A, 0x24, 0x01, 0x00, 0x01, 0x49, 0x00, 0x02, 0x01, 0x02,    // class-specific header
            0x07, 0x05, 0x85, 0x03, 0x08, 0x00, 0x04,                      // interrupt IN in a non-HID interface: decoy
            0x09, 0x04, 0x01, 0x00, 0x00, 0x01, 0x02, 0x00, 0x00,          // interface 1 alt 0: audio out
            0x09, 0x04, 0x01, 0x01, 0x01, 0x01, 0x02, 0x00, 0x00,          // interface 1 alt 1
            0x07, 0x24, 0x01, 0x01, 0x01, 0x01, 0x00,
            0x09, 0x05, 0x01, 0x09, 0x88, 0x01, 0x04, 0x00, 0x00,          // isochronous OUT
            0x09, 0x04, 0x02, 0x00, 0x00, 0x01, 0x02, 0x00, 0x00,          // interface 2 alt 0: audio in
            0x09, 0x04, 0x02, 0x01, 0x01, 0x01, 0x02, 0x00, 0x00,          // interface 2 alt 1
            0x09, 0x05, 0x82, 0x05, 0x44, 0x00, 0x04, 0x00, 0x00,          // isochronous IN
            0x09, 0x04, 0x03, 0x00, 0x02, 0x03, 0x00, 0x00, 0x00,          // interface 3: HID, no boot subclass
            0x09, 0x21, 0x11, 0x01, 0x00, 0x01, 0x22, 0x11, 0x01,          // HID descriptor
            0x07, 0x05, 0x84, 0x03, 0x40, 0x00, 0x06,                      // interrupt IN 84h, 64 bytes
            0x07, 0x05, 0x03, 0x03, 0x40, 0x00, 0x06,                      // interrupt OUT 03h
        };
        pm_u8 conf = 0, intf = 0, ep = 0, iv = 0;
        unsigned mp = 0;
        int ok = pad_find_hid_in(cfg, sizeof cfg, &conf, &intf, &ep, &mp, &iv);
        CHECK(ok && conf == 1 && intf == 3 && ep == 0x84 && mp == 64 && iv == 6, "DualSense-like descriptor: interface 3, endpoint 84h");
        CHECK(!pad_find_hid_in(cfg, 9 * 2 + 10, &conf, &intf, &ep, &mp, &iv), "cut short: not found");
        pm_u8 bad[sizeof cfg];
        memcpy(bad, cfg, sizeof cfg);
        bad[9] = 0;                                                         // zero length: must not loop forever
        CHECK(!pad_find_hid_in(bad, sizeof bad, &conf, &intf, &ep, &mp, &iv), "zero-length descriptor stops");
    }

    if (fails) printf("%d of %d checks FAILED\n", fails, checks);
    else printf("ALL PASSED (%d checks)\n", checks);
    return fails != 0;
}
