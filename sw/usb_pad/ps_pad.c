// ps_pad.c: enumerating and polling a PlayStation controller with the Lab 6.2 MAX3421E driver.
//
// The course driver only knows boot keyboards and mice: its probes stop at the first interface, and
// its kbdPoll() always reads endpoint 1. A DualSense has three audio interfaces before its HID
// interface (number 3, interrupt IN endpoint 84h, 64-byte reports), so this file has its own probe
// (matched by Sony vendor/product ID) and its own IN transfer to the right endpoint number.
// Over USB both the DualSense and the DualShock 4 send input reports as soon as they are configured;
// no output or feature report is needed.
#include "lw_usb/project_config.h"           // first: its BOOL enum declares TRUE/FALSE, which xil_types.h would
#include <xil_printf.h>                       // otherwise have #defined to 1U/0U already
#include "ps_pad.h"
#include "pad_map.h"

extern DEV_RECORD devtable[];                 // transfer.c

static EP_RECORD pad_ep[2];                   // 0: control, 1: interrupt IN
static BYTE pad_addr;
static BYTE pad_epnum;                        // endpoint number (without the direction bit)
static BYTE cfgbuf[512];                      // configuration descriptor (static: the stack is only 1 KB)

BYTE pad_probe(BYTE addr)
{
    BYTE dev[18];
    BYTE rcode, conf, intf, ep, interval;
    unsigned maxpkt, total;
    int kind;

    rcode = XferGetDevDescr(addr, 0, 18, dev);
    if (rcode) return PAD_NONE;
    kind = pad_kind(dev[8] | (dev[9] << 8), dev[10] | (dev[11] << 8));
    if (kind == PAD_NONE) return PAD_NONE;

    rcode = XferGetConfDescr(addr, 0, 9, 0, cfgbuf);         // header first, for the total length
    if (rcode) return PAD_NONE;
    total = cfgbuf[2] | (cfgbuf[3] << 8);
    if (total > sizeof(cfgbuf)) total = sizeof(cfgbuf);
    rcode = XferGetConfDescr(addr, 0, total, 0, cfgbuf);
    if (rcode) return PAD_NONE;
    if (!pad_find_hid_in(cfgbuf, total, &conf, &intf, &ep, &maxpkt, &interval)) {
        xil_printf("pad: no HID interrupt IN endpoint\n");
        return PAD_NONE;
    }

    pad_ep[0] = *devtable[addr].epinfo;                      // keep endpoint 0's packet size
    pad_ep[1].epAddr = ep;
    pad_ep[1].Attr = 0x03;
    pad_ep[1].MaxPktSize = maxpkt;
    pad_ep[1].Interval = interval;
    pad_ep[1].sndToggle = bmSNDTOG0;
    pad_ep[1].rcvToggle = bmRCVTOG0;                         // first packet after SET_CONFIGURATION is DATA0
    devtable[addr].epinfo = pad_ep;
    devtable[addr].devclass = 0;

    rcode = XferSetConf(addr, 0, conf);
    if (rcode) {
        xil_printf("pad: SET_CONFIGURATION failed %x\n", rcode);
        return PAD_NONE;
    }
    pad_addr = addr;
    pad_epnum = ep & 0x0F;
    xil_printf("pad: %s, interface %d, endpoint %x, %d bytes\n",
               kind == PAD_DUALSENSE ? "DualSense" : "DualShock 4", intf, ep, maxpkt);
    return (BYTE)kind;
}

BYTE pad_poll(BYTE *buf, BYTE *len)
{
    BYTE rcode, n;
    *len = 0;
    MAXreg_wr(rPERADDR, pad_addr);
    MAXreg_wr(rHCTL, pad_ep[1].rcvToggle);                   // expected data toggle
    rcode = XferDispatchPkt(tokIN, pad_epnum);               // retries NAKs up to USB_NAK_LIMIT, then returns hrNAK
    if (rcode) return rcode;
    if ((MAXreg_rd(rHIRQ) & bmRCVDAVIRQ) == 0) return 0xF0;  // no data although ACKed
    n = MAXreg_rd(rRCVBC);
    if (n > 64) n = 64;
    MAXbytes_rd(rRCVFIFO, n, buf);
    MAXreg_wr(rHIRQ, bmRCVDAVIRQ);                           // free the receive buffer
    pad_ep[1].rcvToggle = (MAXreg_rd(rHRSL) & bmRCVTOGRD) ? bmRCVTOG1 : bmRCVTOG0;
    *len = n;
    return 0;
}
