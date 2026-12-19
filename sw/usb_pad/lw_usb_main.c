// lw_usb_main.c for the ECE 385 PC/XT project.
// Based on the course-provided Lab 6.2 main program. What it does now:
//   - a USB keyboard or a PlayStation controller (DualSense or DualShock 4, by cable) on the board's
//     USB port. The controller's buttons and sticks become keyboard keys (pad_map.c, made for Doom8088).
//   - either way one boot-keyboard report goes to the FPGA: GPIO channel 1 = keys 0-3, channel 2 =
//     key 4 | key 5 << 8 | modifiers << 16 | status << 24 | toggle << 31. The toggle flips once per
//     report and is written last; rtl/chipset/hid_to_xt.sv turns the reports into XT scancodes.
//     Status (bits 26:24): 0 nothing, 1 keyboard, 2 DualSense, 3 DualShock 4, 7 USB error. The FPGA
//     shows it on LEDs 11-13.
//   - plugging and unplugging is handled: the course MAX3421E_Task() never sees the chip's interrupt
//     (operator precedence in its test), so connect/disconnect is checked here instead, and all keys
//     are released when the device goes away.
// Files: this one, ps_pad.c/.h, pad_map.c/.h, and the course lw_usb/ folder unchanged.
#include <stdio.h>
#include "platform.h"
#include "lw_usb/GenericMacros.h"
#include "lw_usb/GenericTypeDefs.h"
#include "lw_usb/MAX3421E.h"
#include "lw_usb/USB.h"
#include "lw_usb/usb_ch9.h"
#include "lw_usb/transfer.h"
#include "lw_usb/HID.h"

#include "xparameters.h"
#include <xgpio.h>
#include <xtmrctr.h>
#include "ps_pad.h"
#include "pad_map.h"

extern HID_DEVICE hid_device;
extern BYTE usb_task_state;                   // transfer.c
extern BYTE usb_error;                        // transfer.c
extern XTmrCtr Usb_timer;                     // MAX3421E.c, counts at the 100 MHz MicroBlaze clock

#define ST_NONE   0
#define ST_KBD    1
#define ST_DS     2                           // DualSense
#define ST_DS4    3
#define ST_ERROR  7

static XGpio Gpio_hex;

static BYTE addr = 1; 				//hard-wired USB address (the driver gives the first device address 1)
static u32 report_toggle = 0;			//flips once per report (GPIO channel 2 bit 31)
static u32 status = ST_NONE;
static BYTE cur_mods, cur_keys[6];		//the report the FPGA has now
const char* const devclasses[] = { " Uninitialized", " HID Keyboard", " HID Mouse", " Mass storage" };

static void write_gpio(void)
{
	XGpio_DiscreteWrite(&Gpio_hex, 1, cur_keys[0] | (cur_keys[1] << 8) | (cur_keys[2] << 16) | ((u32)cur_keys[3] << 24));
	XGpio_DiscreteWrite(&Gpio_hex, 2, cur_keys[4] | (cur_keys[5] << 8) | ((u32)cur_mods << 16)
			| (status << 24) | (report_toggle << 31));
}

static void send_report(BYTE mods, const BYTE *keys)	//only if something changed
{
	int i, same = (mods == cur_mods);
	for (i = 0; i < 6; i++) {
		if (keys[i] != cur_keys[i]) same = 0;
		cur_keys[i] = keys[i];
	}
	cur_mods = mods;
	if (same) return;
	report_toggle ^= 1;
	write_gpio();
}

static void release_all(void)
{
	static const BYTE none[6] = { 0 };
	send_report(0, none);
	pad_map_reset();
}

static void set_status(u32 s)
{
	if (s != status) {
		status = s;
		write_gpio();                         //same toggle: the FPGA only takes the new status bits
	}
}

static BYTE bus_state(void)                   //J/K bits; 0 means nothing attached (SE0)
{
	MAXreg_wr(rHCTL, bmSAMPLEBUS);
	return MAXreg_rd(rHRSL) & (bmJSTATUS | bmKSTATUS);
}

BYTE GetDriverandReport() {
	BYTE i;
	BYTE rcode;
	BYTE device = 0xFF;
	BYTE tmpbyte;

	DEV_RECORD* tpl_ptr;
	xil_printf("Reached USB_STATE_RUNNING (0x40)\n");
	for (i = 1; i < USB_NUMDEVICES; i++) {
		tpl_ptr = GetDevtable(i);
		if (tpl_ptr->epinfo != NULL) {
			xil_printf("Device: %d", i);
			xil_printf("%s \n", devclasses[tpl_ptr->devclass]);
			device = tpl_ptr->devclass;
		}
	}
	//Query rate and protocol
	rcode = XferGetIdle(addr, 0, hid_device.interface, 0, &tmpbyte);
	if (rcode) {   //error handling
		xil_printf("GetIdle Error. Error code: ");
		xil_printf("%x \n", rcode);
	} else {
		xil_printf("Update rate: ");
		xil_printf("%x \n", tmpbyte);
	}
	xil_printf("Protocol: ");
	rcode = XferGetProto(addr, 0, hid_device.interface, &tmpbyte);
	if (rcode) {   //error handling
		xil_printf("GetProto Error. Error code ");
		xil_printf("%x \n", rcode);
	} else {
		xil_printf("%d \n", tmpbyte);
	}
	return device;
}

int main() {
	BYTE rcode;
	BOOT_KBD_REPORT kbdbuf;
	BYTE padbuf[64], padlen;
	pad_state_t pad;
	BYTE mods, keys[6];
	BYTE running = 0;		//we have reached USB_STATE_RUNNING for the current device
	BYTE device = 0;		//1 keyboard, 2 mouse (from the course probes)
	BYTE pad_kind_now = PAD_NONE;	//PAD_DUALSENSE / PAD_DS4 when a controller was configured
	BYTE errors = 0;		//transfer errors in a row
	BYTE state;
	u32 last_probe = 0;

	init_platform();
	XGpio_Initialize(&Gpio_hex, XPAR_GPIO_USB_KEYCODE_DEVICE_ID);
	XGpio_SetDataDirection(&Gpio_hex, 1, 0x00000000);
	XGpio_SetDataDirection(&Gpio_hex, 2, 0x00000000);
	write_gpio();				//no keys

	xil_printf("initializing MAX3421E...\n");
	MAX3421E_init();
	xil_printf("initializing USB...\n");
	USB_init();
	while (1) {
		state = GetUsbTaskState();

		//connect / disconnect (instead of the course MAX3421E_Task, which never fires)
		if (MAXreg_rd(rHIRQ) & bmCONDETIRQ) {
			MAXreg_wr(rHIRQ, bmCONDETIRQ);
			if (state == USB_STATE_RUNNING || state == USB_STATE_ERROR) {
				if (bus_state() == 0)
					usb_task_state = USB_DETACHED_SUBSTATE_INITIALIZE;	//unplugged
			} else if (state == USB_DETACHED_SUBSTATE_WAIT_FOR_DEVICE) {
				MAX_busprobe();
			}
			//during enumeration the bus reset itself raises this flag: ignore it there
		}
		if (state == USB_DETACHED_SUBSTATE_WAIT_FOR_DEVICE &&
				XTmrCtr_GetValue(&Usb_timer, 0) - last_probe > 10000000) {	//and look every 100 ms anyway
			last_probe = XTmrCtr_GetValue(&Usb_timer, 0);
			MAX_busprobe();
		}

		//our controller probe goes before the course probes (which only accept boot keyboards and mice)
		if (state == USB_STATE_CONFIGURING) {
			pad_kind_now = pad_probe(addr);
			if (pad_kind_now != PAD_NONE)
				usb_task_state = USB_STATE_RUNNING;
		}

		USB_Task();
		state = GetUsbTaskState();

		if (state == USB_STATE_RUNNING) {
			if (!running) {
				running = 1;
				errors = 0;
				if (pad_kind_now != PAD_NONE) {
					device = 0;
					set_status(pad_kind_now == PAD_DUALSENSE ? ST_DS : ST_DS4);
				} else {
					device = GetDriverandReport();
					set_status(device == 1 ? ST_KBD : ST_NONE);
				}
			}
			if (pad_kind_now != PAD_NONE) {
				rcode = pad_poll(padbuf, &padlen);
				if (rcode == 0) {
					errors = 0;
					if (pad_parse(pad_kind_now, padbuf, padlen, &pad)) {
						pad_to_keys(&pad, &mods, keys);
						send_report(mods, keys);
					}
				} else if (rcode != hrNAK) {
					errors++;
				}
			} else if (device == 1) {
				rcode = kbdPoll(&kbdbuf);
				if (rcode == 0) {
					errors = 0;
					send_report(kbdbuf.mod, kbdbuf.keycode);
				} else if (rcode != hrNAK) {
					errors++;
				}
			}
			if (errors >= 20) {		//device gone or confused: release keys, start over
				xil_printf("USB: %d errors in a row, last %x\n", errors, rcode);
				errors = 0;
				if (bus_state()) {		//still plugged in: enumerate again, at address 1 again
					USB_init();
					usb_task_state = USB_STATE_ATTACHED;
				} else {
					usb_task_state = USB_DETACHED_SUBSTATE_INITIALIZE;
				}
			}
		} else {
			if (running) {		//the device went away: nothing may stay pressed
				running = 0;
				release_all();
				pad_kind_now = PAD_NONE;
				device = 0;
				xil_printf("USB device gone (state %x)\n", state);
			}
			if (state == USB_STATE_ERROR) {
				if (status != ST_ERROR) xil_printf("USB error %x\n", usb_error);
				set_status(ST_ERROR);
			} else if ((state & USB_STATE_MASK) == USB_STATE_DETACHED) {
				set_status(ST_NONE);
			}
		}
	}
	cleanup_platform();
	return 0;
}
