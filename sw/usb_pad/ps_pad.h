// ps_pad.h: PlayStation controller (DualSense / DualShock 4, plugged in by cable) on the Lab 6.2
// MAX3421E USB host driver. See ps_pad.c.
#ifndef PS_PAD_H
#define PS_PAD_H

// (no driver headers here: the course HID.h has a broken include guard and must be included only once)

// Called while the driver is in USB_STATE_CONFIGURING, before its own (boot keyboard / mouse) probes.
// If the device at addr is a supported controller, configures it and returns its family
// (PAD_DUALSENSE or PAD_DS4 from pad_map.h); otherwise returns PAD_NONE and changes nothing.
unsigned char pad_probe(unsigned char addr);

// Reads one input report from the controller's interrupt IN endpoint.
// Returns 0 with *len bytes in buf (up to 64), hrNAK if there was no new report, or another error code.
unsigned char pad_poll(unsigned char *buf, unsigned char *len);

#endif
