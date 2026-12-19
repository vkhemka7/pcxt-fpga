# IBM PC/XT on an FPGA, built from scratch

**A complete x86 personal computer in about 9,300 lines of SystemVerilog.** The CPU, the motherboard chipset, video, sound, a custom 3D GPU and hardware save states all run on a single Xilinx Spartan-7. It boots a real BIOS and FreeDOS, and it runs unmodified 1990s software such as **Doom** and **Microsoft Word 5.5**.

<p align="center">
  <img src="docs/img/doom_title.jpg" width="49%">
  <img src="docs/img/bottle.jpg" width="49%">
</p>

Built by Neelesh Mangalam and Vinayak Khemka at the University of Illinois Urbana-Champaign, Fall 2026.

---

## Highlights

| | |
|---|---|
| **9.3× an original IBM PC** | about 3 MIPS at 25 MHz, measured on the board with our own benchmark |
| **Doom: 2 → 10 fps** | a 5× speedup from changes to the memory system (cache fast path, no idle clock between bus transfers, 128 KB of upper memory) |
| **Custom 3D GPU** | draws Doom's walls, floors and sprites 4–5× faster than the CPU, switchable live with F9 |
| **Hardware save states** | freeze and restore the entire machine (CPU registers plus 1 MB of memory) in about 17 ms |
| **Verified against real silicon** | the CPU passes the SingleStepTests 8088 and 286 suites, which were recorded from real chips |
| **Timing closed** | 56% of LUTs, 98% of block RAM, all setup and hold checks met |

## What we built

**CPU:** an 8088 core written from scratch. It is a multi-cycle FSM that implements the full 8086/8088 instruction set:
- all ModR/M addressing modes and segment prefixes
- REP string ops, MUL/DIV with divide-error traps
- BCD instructions, interrupts, NMI and HLT
- 80186/286 real-mode extensions, so 286 builds of Doom run

**Chipset:** the original IBM motherboard chips, rebuilt from Intel's datasheets:
- 8259 interrupt controller
- 8253 timer
- 8255 PPI
- 8237 DMA registers
- XT keyboard port and the address decoder

**Memory system:**
- 640 KB of PC RAM plus 128 KB of upper memory, all in DDR3
- a 16 KB direct-mapped write-back cache with a single-cycle fast path
- a 3-way round-robin arbiter that shares one DDR3 controller across clock domains

**Polygon GPU:** inspired by the PlayStation 1:
- a 1,024-word command FIFO and double-buffered 320×200 frame buffers
- an edge-function rasteriser at one pixel per clock, with flat, Gouraud and textured triangles
- a 3D transform engine with perspective divide, lighting and ordering-table sort
- dedicated drawing commands for Doom, which read textures straight out of PC memory through the shared cache

**Sound:**
- an AdLib-compatible FM synthesiser written from the Yamaha YM3812 datasheet: 18 operators, envelopes and log-sine tables
- PWM audio out, alongside the PC speaker

**Video:**
- CGA (text and graphics) and VGA mode 13h (256 colours)
- our own TMDS encoder for HDMI output

**Save states:** press F5 and the hardware:
1. parks the CPU at a safe instruction boundary
2. captures its registers
3. flushes the cache
4. copies all of memory to a spare region of DDR3

F8 puts it all back.

**Storage and I/O:**
- our own BIOS option ROM (x86 assembly) that hooks INT 13h/19h/10h so DOS sees our disk device as normal drives
- disk images uploaded over USB-UART at 460.8 kbaud, checksummed per block
- a MicroBlaze running a USB host stack, so a USB keyboard or **PS5 controller** works as the PC's keyboard

## On the board

<p align="center">
  <img src="docs/img/freedos.jpg" width="49%">
  <img src="docs/img/mem.jpg" width="49%">
</p>
<p align="center">
  <img src="docs/img/doom_play.jpg" width="49%">
  <img src="docs/img/word.jpg" width="49%">
</p>
<p align="center">
  <img src="docs/img/savestate.jpg" width="49%">
  <img src="docs/img/speed.jpg" width="49%">
</p>
<p align="center">
  <img src="docs/img/board.jpg" width="40%">
</p>

## Design

<p align="center">
  <img src="docs/diagrams/cpu_blocks.png" width="80%">
</p>

The state diagrams for the CPU, cache, save-state controller and host link are in [`docs/diagrams`](docs/diagrams).

## Repository layout

| Folder | Contents |
|---|---|
| `rtl/` | all hardware: `cpu`, `chipset`, `mem`, `disk`, `video`, `gpu`, `rc3d`, `audio`, `io`, `top` |
| `constraints/` | Urbana board pins and timing |
| `tb/` | testbenches (CPU suite, cache, GPU, FM synth, disk, full system) |
| `rom/` | BIOS option ROM source, GLaBIOS image and font |
| `sw/dos/` | our DOS demos and benchmark (NASM) |
| `sw/doom/` | our GPU-accelerated fork of Doom8088 |
| `sw/usb_pad/` | MicroBlaze USB host app (Vitis) |
| `tools/` | Mac host link, Python reference models (CPU, GPU, FM synth) and asset generators |
| `vivado/` | MicroBlaze block design |

The top level is `rtl/top/pcxt_ddr3_top.sv`.

## Running it

1. Build `pcxt_ddr3_top` in Vivado 2022.2 and program the board.
2. Upload the disks and start the PC:
   ```
   python3 tools/pcxt_host.py -b 460800 -i <floppy.img> --hdd <hdd.img>
   ```
3. Type in the host window. F12 resets the PC, F5 saves state and F8 loads it.

Disk images are not included.

## Credits

- [GLaBIOS](https://github.com/640-KB/GLaBIOS) (GPLv3); see `rom/GLABIOS_LICENSE`
- [Doom8088](https://github.com/FrenkelS/Doom8088) by Frenkel Smeijers (GPLv2), the base of `sw/doom`
- [SingleStepTests](https://github.com/SingleStepTests), used for the CPU test vectors
- UIUC lab material: the DDR3 MIG settings, the MAX3421E USB host example and the VGA timing
- Built with help from Claude (Anthropic)
