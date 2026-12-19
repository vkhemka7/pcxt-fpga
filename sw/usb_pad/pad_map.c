// pad_map.c: PlayStation controller reports to keyboard keys for Doom8088 (and DOS in general).
//
// Doom8088's own keys (README of FrenkelS/Doom8088): arrows walk and turn, Ctrl fires, Enter or Space
// uses, Shift runs, Alt + arrows strafes, "," and "." strafe, Tab is the automap, "[" and "]" change
// weapon, Esc is the menu. The controller presses those keys:
//
//   left stick up/down     Up / Down arrow      move
//   left stick left/right  ,  /  .              strafe
//   right stick left/right Left / Right arrow   turn
//   D-pad                  arrow keys           move and turn; menus
//   R2                     Ctrl                 fire
//   L2, L3                 Shift                run
//   Cross                  Enter                use; menu select; Enter at the DOS prompt
//   Square                 Space                use
//   Circle                 Alt                  hold to strafe with the turn keys
//   Triangle, touchpad     Tab                  automap
//   L1 / R1                [  /  ]              previous / next weapon
//   Options                Esc                  menu
//   Create (Share)         Y                    answers "yes" (quit and new-game questions)
//
// The result is an 8-byte USB boot-keyboard report, which the FPGA turns into XT scancodes exactly
// like a real USB keyboard's (rtl/chipset/hid_to_xt.sv).
#include "pad_map.h"

// HID keyboard usages and modifier bits
#define HK_ENTER  0x28
#define HK_ESC    0x29
#define HK_TAB    0x2B
#define HK_SPACE  0x2C
#define HK_LBRACK 0x2F
#define HK_RBRACK 0x30
#define HK_COMMA  0x36
#define HK_PERIOD 0x37
#define HK_Y      0x1C
#define HK_RIGHT  0x4F
#define HK_LEFT   0x50
#define HK_DOWN   0x51
#define HK_UP     0x52
#define HM_CTRL   0x01
#define HM_SHIFT  0x02
#define HM_ALT    0x04

#define STICK_ON  64           // stick press: more than this far from the centre (128)
#define STICK_OFF 40           // stick release: back within this distance
#define TRIG_ON   100          // trigger press: travel above this
#define TRIG_OFF  60           // trigger release: travel below this

static pm_u8 ly_up, ly_dn, lx_lt, lx_rt, rx_lt, rx_rt, l2_on, r2_on;   // hysteresis state

int pad_kind(unsigned vid, unsigned pid)
{
    if (vid != 0x054C) return PAD_NONE;                      // Sony
    switch (pid) {
    case 0x0CE6: case 0x0DF2: return PAD_DUALSENSE;          // DualSense, DualSense Edge
    case 0x05C4: case 0x09CC: case 0x0BA0: return PAD_DS4;   // DualShock 4 v1, v2, wireless adapter
    default: return PAD_NONE;
    }
}

int pad_parse(int kind, const pm_u8 *rep, int len, pad_state_t *st)
{
    const pm_u8 *p;
    pm_u8 b0, b1, b2;
    if (len < 1) return 0;
    if (kind == PAD_DUALSENSE) {
        // USB report 01h: id, LX, LY, RX, RY, L2, R2, counter, buttons 0-3, ...  (Bluetooth 31h: one extra byte first)
        if (rep[0] == 0x01 && len >= 11)      p = rep + 1;
        else if (rep[0] == 0x31 && len >= 12) p = rep + 2;
        else return 0;
        st->lx = p[0]; st->ly = p[1]; st->rx = p[2]; st->ry = p[3];
        st->l2 = p[4]; st->r2 = p[5];
        b0 = p[7]; b1 = p[8]; b2 = p[9] & 0x07;
    } else if (kind == PAD_DS4) {
        // USB report 01h: id, LX, LY, RX, RY, buttons 0-2, L2, R2, ...  (Bluetooth 11h: two extra bytes first)
        if (rep[0] == 0x01 && len >= 10)      p = rep + 1;
        else if (rep[0] == 0x11 && len >= 12) p = rep + 3;
        else return 0;
        st->lx = p[0]; st->ly = p[1]; st->rx = p[2]; st->ry = p[3];
        b0 = p[4]; b1 = p[5]; b2 = p[6] & 0x03;              // the upper bits of byte 2 are a counter
        st->l2 = p[7]; st->r2 = p[8];
    } else {
        return 0;
    }
    st->hat = b0 & 0x0F;
    st->btn = (unsigned short)((b0 >> 4) | (b1 << 4) | (b2 << 12));
    return 1;
}

static void hyst(pm_u8 v, pm_u8 *neg, pm_u8 *pos)            // one stick axis, both directions
{
    int d = (int)v - 128;
    if (*neg) { if (d > -STICK_OFF) *neg = 0; } else if (d < -STICK_ON) *neg = 1;
    if (*pos) { if (d <  STICK_OFF) *pos = 0; } else if (d >  STICK_ON) *pos = 1;
}

static void trig(pm_u8 v, pm_u8 *on)
{
    if (*on) { if (v < TRIG_OFF) *on = 0; } else if (v > TRIG_ON) *on = 1;
}

static void add(pm_u8 keys[6], int *n, pm_u8 k)              // add a key once; at most six
{
    int i;
    for (i = 0; i < *n; i++) if (keys[i] == k) return;
    if (*n < 6) keys[(*n)++] = k;
}

void pad_map_reset(void)
{
    ly_up = ly_dn = lx_lt = lx_rt = rx_lt = rx_rt = l2_on = r2_on = 0;
}

void pad_to_keys(const pad_state_t *st, pm_u8 *mods, pm_u8 keys[6])
{
    int n = 0, i;
    unsigned b = st->btn;
    pm_u8 h = st->hat;
    pm_u8 up, dn, lt, rt;

    hyst(st->ly, &ly_up, &ly_dn);
    hyst(st->lx, &lx_lt, &lx_rt);
    hyst(st->rx, &rx_lt, &rx_rt);
    trig(st->l2, &l2_on);
    trig(st->r2, &r2_on);

    up = (h == 7 || h == 0 || h == 1) || ly_up;              // D-pad diagonals press both arrows
    rt = (h >= 1 && h <= 3) || rx_rt;
    dn = (h >= 3 && h <= 5) || ly_dn;
    lt = (h >= 5 && h <= 7) || rx_lt;

    for (i = 0; i < 6; i++) keys[i] = 0;
    // most important first: if more than six keys are down, the last ones are left out
    if (up) add(keys, &n, HK_UP);
    if (dn) add(keys, &n, HK_DOWN);
    if (lt) add(keys, &n, HK_LEFT);
    if (rt) add(keys, &n, HK_RIGHT);
    if (lx_lt) add(keys, &n, HK_COMMA);
    if (lx_rt) add(keys, &n, HK_PERIOD);
    if (b & PADB_CROSS)   add(keys, &n, HK_ENTER);
    if (b & PADB_SQUARE)  add(keys, &n, HK_SPACE);
    if (b & PADB_OPTIONS) add(keys, &n, HK_ESC);
    if (b & (PADB_TRIANGLE | PADB_TOUCH)) add(keys, &n, HK_TAB);
    if (b & PADB_L1)      add(keys, &n, HK_LBRACK);
    if (b & PADB_R1)      add(keys, &n, HK_RBRACK);
    if (b & PADB_CREATE)  add(keys, &n, HK_Y);

    *mods = (pm_u8)((r2_on ? HM_CTRL : 0) |
                    ((l2_on || (b & PADB_L3)) ? HM_SHIFT : 0) |
                    ((b & PADB_CIRCLE) ? HM_ALT : 0));
}

int pad_find_hid_in(const pm_u8 *cfg, int len, pm_u8 *conf_value, pm_u8 *intf,
                    pm_u8 *ep_addr, unsigned *max_pkt, pm_u8 *interval)
{
    int i = 0;
    int cur_hid = 0;                                         // inside a HID interface, alternate setting 0
    pm_u8 cur_intf = 0, conf = 1;
    while (i + 2 <= len) {
        pm_u8 bl = cfg[i], ty = cfg[i + 1];
        if (bl < 2 || i + bl > len) break;                   // malformed or cut short
        if (ty == 0x02 && bl >= 6) {                         // configuration
            conf = cfg[i + 5];
        } else if (ty == 0x04 && bl >= 9) {                  // interface
            cur_intf = cfg[i + 2];
            cur_hid = (cfg[i + 5] == 0x03) && (cfg[i + 3] == 0);
        } else if (ty == 0x05 && bl >= 7 && cur_hid) {       // endpoint of the HID interface
            if ((cfg[i + 2] & 0x80) && (cfg[i + 3] & 0x03) == 0x03) {   // interrupt IN
                *conf_value = conf;
                *intf = cur_intf;
                *ep_addr = cfg[i + 2];
                *max_pkt = (unsigned)(cfg[i + 4] | ((cfg[i + 5] & 0x07) << 8));
                *interval = cfg[i + 6];
                return 1;
            }
        }
        i += bl;
    }
    return 0;
}
