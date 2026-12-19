// pad_map.h: PlayStation controller (DualSense / DualShock 4) reports to a USB boot-keyboard report.
// Plain C with no Xilinx or USB-driver headers, so the same file builds for the MicroBlaze and on the
// Mac (tools/pad_check.py loads it to test the mapping on a real controller).
#ifndef PAD_MAP_H
#define PAD_MAP_H

typedef unsigned char pm_u8;

enum { PAD_NONE = 0, PAD_DUALSENSE = 1, PAD_DS4 = 2 };   // controller families

// Buttons, as bits of pad_state_t.btn
#define PADB_SQUARE   0x0001
#define PADB_CROSS    0x0002
#define PADB_CIRCLE   0x0004
#define PADB_TRIANGLE 0x0008
#define PADB_L1       0x0010
#define PADB_R1       0x0020
#define PADB_L2       0x0040
#define PADB_R2       0x0080
#define PADB_CREATE   0x0100   // "Share" on the DualShock 4
#define PADB_OPTIONS  0x0200
#define PADB_L3       0x0400
#define PADB_R3       0x0800
#define PADB_PS       0x1000
#define PADB_TOUCH    0x2000   // touchpad click
#define PADB_MIC      0x4000   // DualSense only

typedef struct {
    pm_u8 lx, ly, rx, ry;      // sticks: 0-255, about 128 at rest, 0 = left / up
    pm_u8 l2, r2;              // trigger travel: 0 released, 255 fully pressed
    pm_u8 hat;                 // D-pad: 0 up, 1 up-right ... 7 up-left, 8 released
    unsigned short btn;        // PADB_* bits
} pad_state_t;

// Sony vendor and product ID to a family (PAD_NONE if not a supported controller).
int pad_kind(unsigned vid, unsigned pid);

// One input report as read from the interrupt IN endpoint (byte 0 = report ID) into st.
// Returns 1 if the report was understood, 0 if not (other report IDs are skipped).
int pad_parse(int kind, const pm_u8 *rep, int len, pad_state_t *st);

// Controller state to a boot-keyboard report: modifier bits and six HID key usages (0 = empty).
// Sticks and triggers use hysteresis, so a key is pressed or released once, never chatters.
void pad_to_keys(const pad_state_t *st, pm_u8 *mods, pm_u8 keys[6]);

// Forget the hysteresis state (call when the controller goes away, after releasing all keys).
void pad_map_reset(void);

// Finds the first HID interface (class 3, alternate setting 0) with an interrupt IN endpoint in a
// configuration descriptor. Returns 1 and fills the outputs if found.
int pad_find_hid_in(const pm_u8 *cfg, int len, pm_u8 *conf_value, pm_u8 *intf,
                    pm_u8 *ep_addr, unsigned *max_pkt, pm_u8 *interval);

#endif
