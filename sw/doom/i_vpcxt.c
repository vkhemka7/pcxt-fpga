/*-----------------------------------------------------------------------------
 *
 *
 *  Copyright (C) 2023-2025 Frenkel Smeijers
 *
 *  This program is free software; you can redistribute it and/or
 *  modify it under the terms of the GNU General Public License
 *  as published by the Free Software Foundation; either version 2
 *  of the License, or (at your option) any later version.
 *
 *  This program is distributed in the hope that it will be useful,
 *  but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License
 *  along with this program; if not, write to the Free Software
 *  Foundation, Inc., 59 Temple Place - Suite 330, Boston, MA
 *  02111-1307, USA.
 *
 * DESCRIPTION:
 *      Video code for VGA Mode 13h 320x200 256 colors, PC/XT build: 240x128 view,
 *      columns, spans and fills drawn by our GPU's Doom engine (I/O 2C0h, docs/gpu_design.md
 *      stage 5), or by the same engine in C when there is no GPU.
 *      Modified for the ECE 385 PC/XT project from Doom8088's i_vvga13.c (GPL-2).
 *
 *-----------------------------------------------------------------------------*/
 
#include <conio.h>
#include <dos.h>
#include <stdint.h>
#include <stdio.h>

#include "compiler.h"

#include "i_system.h"
#include "i_video.h"
#include "m_random.h"
#include "r_defs.h"
#include "v_video.h"
#include "w_wad.h"
#include "doomdef.h"
#include "r_main.h"

#include "globdata.h"


extern const int16_t CENTERY;

// The screen is [SCREENWIDTH * SCREENHEIGHT];
static uint8_t __far* _s_screen;
static uint8_t __far* vgascreen;


static int16_t palettelumpnum;


#define GPU_PORT   0x2C0
#define GPU_STATUS (GPU_PORT + 2)
#define GPU_CTRL   (GPU_PORT + 4)

static boolean  gpu;                               // the GPU draws (F9 switches it at run time)
static boolean  gpufound;                          // a GPU answered at start-up
static void D_LoadColormaps(void);
static uint16_t badcols, badspans;                 // draws outside the view (skipped), reported at exit
static uint16_t gpuwords;                          // words sent since the FIFO last had room for 512
static boolean  cmaploaded;
static const uint8_t __far* engcmap;               // C engine: the colormaps it was given (34h)

static uint32_t D_Phys(const void __far* p)
{
	return (((uint32_t)D_FP_SEG(p)) << 4) + D_FP_OFF(p);
}

static uint8_t __far* D_Far(uint32_t a)
{
	return D_MK_FP((uint16_t)(a >> 4), (uint16_t)(a & 15));
}

static void D_Room(uint16_t n)
{
	if (gpuwords + n > 500)
	{
		while (!(inp(GPU_STATUS) & 0x20))          // wait for 512 free words in the FIFO
			;
		gpuwords = 0;
	}
	gpuwords += n;
}

#define D_OUT(w) outpw(GPU_PORT, (uint16_t)(w))

//
// -gpulog n: for frame n, record every GPU command word the renderer issues (whether or not a GPU is there)
// and, at the end of the 3D view, save PC memory and the words: GPUMEM.BIN (640 KB), GPUCMD.BIN, GPUINFO.TXT.
// tools/doom_gpu_check.py replays the words on the GPU model and compares with what the C engine drew.
//
static uint16_t __far* gpulog;
static uint16_t __far* gpusrc;                     // per command: sum of its source bytes when it was issued
static uint16_t gpulogn, gpulogmax, gpusrcn;
static boolean  gpulogging;
static uint16_t framecount;

static void D_Log(const uint16_t* w, uint8_t n, const uint8_t __far* src, uint16_t srclen)
{
	if (!gpulogging || gpulogn + n > gpulogmax)
		return;
	for (uint8_t i = 0; i < n; i++)
		gpulog[gpulogn++] = w[i];
	uint16_t sum = 0;
	for (uint16_t i = 0; i < srclen; i++)
		sum += src[i] * (uint16_t)(i + 1);         // position-weighted: a reordered column changes it
	gpusrc[gpusrcn++] = sum;
}

void I_GpuFence(void)
{
	if (gpu)
	{
		while (inp(GPU_STATUS) & 0x01)             // busy
			;
		gpuwords = 0;
	}
}



void I_ReloadPalette(void)
{
	char lumpName[8] = "PLAYPAL";
	if (_g_gamma != 0)
	{
		lumpName[7] = '0' + _g_gamma;
	}

	palettelumpnum = W_GetNumForName(lumpName);
}


#define PEL_WRITE_ADR   0x3c8
#define PEL_DATA        0x3c9


static const uint8_t colors[14][3] =
{
	// normal
	{0, 0, 0},

	// red
	{0x07, 0, 0},
	{0x0e, 0, 0},
	{0x15, 0, 0},
	{0x1c, 0, 0},
	{0x23, 0, 0},
	{0x2a, 0, 0},
	{0x31, 0, 0},
	{0x3b, 0, 0},

	// yellow
	{0x06, 0x05, 0x02},
	{0x0d, 0x0b, 0x04},
	{0x14, 0x11, 0x06},
	{0x1a, 0x17, 0x08},

	// green
	{0, 0x08, 0}
};


static void I_UploadNewPalette(int8_t pal)
{
	// This is used to replace the current 256 colour cmap with a new one
	// Used by 256 colour PseudoColor modes

	const uint8_t __far* palette_lump = W_TryGetLumpByNum(palettelumpnum);
	if (palette_lump != NULL)
	{
		const byte __far* palette = &palette_lump[pal * 256 * 3];
		outp(PEL_WRITE_ADR, 0);
		for (int_fast16_t i = 0; i < 256 * 3; i++)
			outp(PEL_DATA, (*palette++) >> 2);

		Z_ChangeTagToCache(palette_lump);
	}
	else
	{
		outp(PEL_WRITE_ADR, 0);
		outp(PEL_DATA, colors[pal][0]);
		outp(PEL_DATA, colors[pal][1]);
		outp(PEL_DATA, colors[pal][2]);
	}
}


void I_InitGraphicsHardwareSpecificCode(void)
{
	I_SetScreenMode(0x13);
	I_ReloadPalette();
	I_UploadNewPalette(0);

	__djgpp_nearptr_enable();
	vgascreen = D_MK_FP(0xa000, ((SCREENWIDTH_VGA - SCREENWIDTH) / 2) + (((SCREENHEIGHT_VGA - SCREENHEIGHT) / 2) * SCREENWIDTH_VGA) + __djgpp_conventional_base);

	_s_screen = Z_MallocStatic(SCREENWIDTH * SCREENHEIGHT);
	_fmemset(_s_screen, 0, SCREENWIDTH * SCREENHEIGHT);

	// Our GPU answers on port 2C4h (bit 0 = show the GPU picture); a PC without it reads FFh there.
	outp(GPU_CTRL, 0);
	uint8_t r0 = inp(GPU_CTRL);
	outp(GPU_CTRL, 1);
	uint8_t r1 = inp(GPU_CTRL);
	gpufound = (r0 == 0 && r1 == 1);
	gpu      = gpufound && !M_CheckParm("-nogpu");

	if (gpufound)
	{
		D_Room(6);
		D_OUT(0x003F); D_OUT(SCREENWIDTH);          // column stride
		D_OUT(0x0001); D_OUT(0);                    // both banks black around the 240x160 picture
		D_OUT(0x0003);
		D_OUT(0x0001); D_OUT(0);
		I_GpuFence();
		outp(GPU_CTRL, gpu ? 1 : 0);               // -nogpu: the CPU draws, into the normal VGA picture
	}
}


static boolean drawStatusBar = true;


static void I_DrawBuffer(uint8_t __far* buffer)
{
	if (gpu)                                       // blit into the back bank, show it at the next vertical blank
	{
		uint32_t s = D_Phys(buffer);
		D_Room(8);
		D_OUT(0x0033); D_OUT(s); D_OUT(s >> 16); D_OUT(SCREENWIDTH); D_OUT(SCREENHEIGHT); D_OUT(SCREENWIDTH);
		D_OUT(((SCREENWIDTH_VGA - SCREENWIDTH) / 2) + ((SCREENHEIGHT_VGA - SCREENHEIGHT) / 2) * SCREENWIDTH_VGA);
		D_OUT(0x0003);
		return;
	}

	uint8_t __far* src = buffer;
	uint8_t __far* dst = vgascreen;

	for (uint_fast8_t y = 0; y < SCREENHEIGHT - ST_HEIGHT; y++)
	{
		_fmemcpy(dst, src, SCREENWIDTH);
		dst += SCREENWIDTH_VGA;
		src += SCREENWIDTH;
	}

	if (drawStatusBar)
	{
		for (uint_fast8_t y = 0; y < ST_HEIGHT; y++)
		{
			_fmemcpy(dst, src, SCREENWIDTH);
			dst += SCREENWIDTH_VGA;
			src += SCREENWIDTH;
		}
	}
	drawStatusBar = true;
}


boolean I_GpuDrawing(void)
{
	return gpu;
}


//
// F9: switch between our GPU and the CPU drawing, while the game runs, to show the difference. The picture
// is the same; the frame counter (turned on here, in the status bar's ammo field and on the hex displays as
// the POST code) shows the speed.
//
void I_ToggleGpu(void)
{
	_g_fps_show = true;
	if (!gpufound)
	{
		_g_player.message = "NO GPU: THE CPU DRAWS";
		return;
	}

	I_GpuFence();
	gpu = !gpu;
	drawStatusBar = true;                          // the next copy redraws all of it
	if (gpu)
	{
		D_LoadColormaps();                         // texture memory may have changed meanwhile
		outp(GPU_CTRL, 1);
		_g_player.message = "GPU ON: OUR GPU DRAWS";
	}
	else
	{
		outp(GPU_CTRL, 0);                         // show the VGA memory the CPU copies frames into
		_g_player.message = "GPU OFF: THE 8088 DRAWS";
	}
}


void I_ShutdownGraphics(void)
{
	if (badcols || badspans)
		printf("PC/XT renderer: %u columns and %u spans outside the view were skipped\n", badcols, badspans);
	if (gpu)
	{
		I_GpuFence();
		outp(GPU_CTRL, 0);                         // back to the normal VGA picture
	}
	I_SetScreenMode(3);
}


static int8_t newpal;


//
// I_SetPalette
//
void I_SetPalette(int8_t pal)
{
	newpal = pal;
}


//
// I_FinishUpdate
//

#define NO_PALETTE_CHANGE 100

//
// -shot n1 n2 ...: save frames n1, n2, ... (counted from the first) as SHOTnnnn.RAW: 768 bytes of
// palette (VGA 6-bit values) and SCREENWIDTH x SCREENHEIGHT pixels. For testing (tools/doom_shots.py).
//
#include <stdio.h>
#include <stdlib.h>

static void I_Screenshot(void)
{
	static int16_t shotarg = -1;
	static uint16_t frame;

	if (shotarg == -1)
		shotarg = M_CheckParm("-shot");
	frame++;
	if (!shotarg)
		return;

	for (int16_t i = shotarg + 1; M_GetParm(i) != NULL && M_GetParm(i)[0] != '-'; i++)
	{
		if ((uint16_t)atoi(M_GetParm(i)) == frame)
		{
			I_GpuFence();
			char name[] = "SHOT0000.RAW";
			name[4] = '0' + (frame / 1000) % 10;
			name[5] = '0' + (frame / 100) % 10;
			name[6] = '0' + (frame / 10) % 10;
			name[7] = '0' + frame % 10;
			FILE* f = fopen(name, "wb");
			if (f)
			{
				const uint8_t __far* pal = W_TryGetLumpByNum(palettelumpnum);
				static uint8_t line[256];
				for (int16_t c = 0; c < 3; c++)
				{
					for (int16_t k = 0; k < 256; k++)
						line[k] = pal ? pal[c * 256 + k] >> 2 : 0;
					fwrite(line, 1, 256, f);
				}
				if (pal)
					Z_ChangeTagToCache(pal);
				for (int16_t y = 0; y < SCREENHEIGHT; y++)
				{
					_fmemcpy(line, _s_screen + y * SCREENWIDTH, SCREENWIDTH);
					fwrite(line, 1, SCREENWIDTH, f);
				}
				fclose(f);
			}
		}
	}
}


static void D_WriteFar(FILE* f, const uint8_t __far* p, uint32_t n)
{
	static uint8_t buf[256];
	while (n)
	{
		uint16_t k = n > sizeof(buf) ? sizeof(buf) : (uint16_t)n;
		_fmemcpy(buf, p, k);
		fwrite(buf, 1, k, f);
		p = D_Far(D_Phys(p) + k);
		n -= k;
	}
}

void I_GpuLogEnd(void)                             // end of the 3D view (R_RenderPlayerView)
{
	if (!gpulogging)
		return;
	gpulogging = false;
	I_GpuFence();

	FILE* f = fopen("GPUMEM.BIN", "wb");
	if (f)
	{
		D_WriteFar(f, D_Far(0), 0xA0000);
		fclose(f);
	}
	f = fopen("GPUCMD.BIN", "wb");
	if (f)
	{
		D_WriteFar(f, (const uint8_t __far*)gpulog, (uint32_t)gpulogn * 2);
		fclose(f);
	}
	f = fopen("GPUSRC.BIN", "wb");
	if (f)
	{
		D_WriteFar(f, (const uint8_t __far*)gpusrc, (uint32_t)gpusrcn * 2);
		fclose(f);
	}
	f = fopen("GPUINFO.TXT", "w");
	if (f)
	{
		fprintf(f, "frame %u\nscreen %lu\nwords %u\nwidth %u\nviewheight %u\nfull %u\n", framecount + 1,
		        D_Phys(_s_screen), gpulogn, SCREENWIDTH, VIEWWINDOWHEIGHT, gpulogn + 10 > gpulogmax ? 1 : 0);
		fclose(f);
	}
}


void I_FinishUpdate(void)
{
	if (newpal != NO_PALETTE_CHANGE)
	{
		I_UploadNewPalette(newpal);
		newpal = NO_PALETTE_CHANGE;
	}

	I_DrawBuffer(_s_screen);
	I_Screenshot();

	framecount++;
	static int16_t logarg = -1;
	if (logarg == -1)
		logarg = M_CheckParm("-gpulog");
	if (logarg && M_GetParm(logarg + 1) && (uint16_t)atoi(M_GetParm(logarg + 1)) == framecount + 1)
	{
		gpulogmax = 14000;
		gpulog = Z_MallocStatic(gpulogmax * 2);
		gpusrc = Z_MallocStatic(gpulogmax / 4 * 2);
		gpulogn = 0;
		gpusrcn = 0;
		gpulogging = true;
		uint32_t cs = D_Phys((const uint8_t __far*)fullcolormap);
		uint16_t w1[2] = {0x003F, SCREENWIDTH};
		uint16_t w2[4] = {0x0034, (uint16_t)cs, (uint16_t)(cs >> 16), 34 * 256};
		D_Log(w1, 2, (const uint8_t __far*)fullcolormap, 0);   // stride and colormap load come first in the log
		D_Log(w2, 4, (const uint8_t __far*)fullcolormap, 34 * 256);
	}
}


//
// A column is a vertical slice/span from a wall texture that,
//  given the DOOM style restrictions on the view orientation,
//  will always have constant z depth.
// Thus a special case loop for very fast rendering can
//  be used. It has also been used with Wolfenstein 3D.
//

#define COLEXTRABITS (8 - 1)
#define COLBITS (8 + 1)

//
// The GPU's Doom engine. Every column, span and fill is one command to the GPU (I/O 2C0h); the GPU draws
// it into _s_screen in PC memory through the RAM cache, exactly as the C loops below would. A finished frame
// is blitted into the GPU's back bank and shown at the next vertical blank (no tearing, no CPU copy).
// Without the GPU (or with -nogpu) the same commands run in C, so this build also runs on any VGA PC and
// in DOSBox. Before the CPU touches _s_screen, or memory a queued command may still read, it calls
// I_GpuFence(), which waits until the GPU has finished every command.
//

#if defined DBG_TAGS
static void D_CheckDest(uint32_t d, uint32_t last, const char* what)
{
	uint32_t s0 = D_Phys(_s_screen);
	if (d < s0 || last >= s0 + (uint32_t)SCREENWIDTH * SCREENHEIGHT)
		I_Error("%s writes outside the frame: %lx..%lx, frame %lx", what, d, last, s0);
}
#else
#define D_CheckDest(d, last, what)
#endif

static void D_LoadColormaps(void)
{
	uint32_t s = D_Phys((const uint8_t __far*)fullcolormap);
	cmaploaded = true;
	engcmap = D_Far(s);                            // for the C engine (F9 can switch to it at any time)
	if (gpu)
	{
		D_Room(4);
		D_OUT(0x0034); D_OUT(s); D_OUT(s >> 16); D_OUT(34 * 256);
	}
}

static void D_Column(uint8_t __far* dst, const uint8_t* cmap, int16_t count, const byte __far* src, uint16_t frac, uint16_t step)
{
	if (!cmaploaded)
		D_LoadColormaps();

	uint32_t d  = D_Phys(dst);
	uint32_t s  = D_Phys(src);
	uint16_t cm = (uint16_t)(cmap - fullcolormap) >> 8;
	D_CheckDest(d, d + (uint32_t)(count - 1) * SCREENWIDTH, "column");
	if (gpulogging)
	{
		uint16_t w[8] = {0x0030, (uint16_t)d, (cm << 8) | (uint16_t)(d >> 16), count, (uint16_t)s, (uint16_t)(s >> 16), frac, step};
		D_Log(w, 8, src, 128);
	}

	if (gpu)
	{
		D_Room(8);
		D_OUT(0x0030); D_OUT(d); D_OUT((cm << 8) | (uint16_t)(d >> 16)); D_OUT(count);
		D_OUT(s); D_OUT(s >> 16); D_OUT(frac); D_OUT(step);
	}
	else
	{
		const uint8_t __far* c = engcmap + cm * 256;
		uint8_t __far* dp = D_Far(d);
		const uint8_t __far* sp = D_Far(s);
		while (count--)
		{
			*dp = c[sp[(frac >> COLBITS) & 127]];
			dp += SCREENWIDTH;
			frac += step;
		}
	}
}

static void D_Span(uint8_t __far* dst, const uint8_t* cmap, uint16_t count, const byte __far* src, uint32_t position, uint32_t step)
{
	if (!cmaploaded)
		D_LoadColormaps();

	uint32_t d  = D_Phys(dst);
	uint32_t s  = D_Phys(src);
	uint16_t cm = (uint16_t)(cmap - fullcolormap) >> 8;
	D_CheckDest(d, d + count - 1, "span");
	if (gpulogging)
	{
		uint16_t w[10] = {0x0031, (uint16_t)d, (cm << 8) | (uint16_t)(d >> 16), count, (uint16_t)s, (uint16_t)(s >> 16),
		                  (uint16_t)position, (uint16_t)(position >> 16), (uint16_t)step, (uint16_t)(step >> 16)};
		D_Log(w, 10, src, 4096);
	}

	if (gpu)
	{
		D_Room(10);
		D_OUT(0x0031); D_OUT(d); D_OUT((cm << 8) | (uint16_t)(d >> 16)); D_OUT(count);
		D_OUT(s); D_OUT(s >> 16); D_OUT(position); D_OUT(position >> 16); D_OUT(step); D_OUT(step >> 16);
	}
	else
	{
		const uint8_t __far* c = engcmap + cm * 256;
		uint8_t __far* dp = D_Far(d);
		const uint8_t __far* sp = D_Far(s);
		while (count--)
		{
			*dp++ = c[sp[((uint16_t)(position >> 4) & 0x0fc0) | (uint16_t)(position >> 26)]];
			position += step;
		}

	}
}

static void D_Fill(uint8_t __far* dst, uint8_t colour, int16_t count)
{
	uint32_t d = D_Phys(dst);
	D_CheckDest(d, d + (uint32_t)(count - 1) * SCREENWIDTH, "fill");
	if (gpulogging)
	{
		uint16_t w[4] = {0x0032, (uint16_t)d, ((uint16_t)colour << 8) | (uint16_t)(d >> 16), (uint16_t)count};
		D_Log(w, 4, (const uint8_t __far*)w, 0);
	}

	if (gpu)
	{
		D_Room(4);
		D_OUT(0x0032); D_OUT(d); D_OUT(((uint16_t)colour << 8) | (uint16_t)(d >> 16)); D_OUT(count);
	}
	else
	{
		uint8_t __far* dp = D_Far(d);
		while (count--)
		{
			*dp = colour;
			dp += SCREENWIDTH;
		}
	}
}


void R_DrawColumnSprite(const draw_column_vars_t *dcvars)
{
	int16_t count = (dcvars->yh - dcvars->yl) + 1;

	// Zero length, column does not exceed a pixel.
	if (count <= 0)
		return;

	if (dcvars->yl < 0 || dcvars->yh >= SCREENHEIGHT || dcvars->x < 0 || dcvars->x >= SCREENWIDTH)
	{
		badcols++;
		return;
	}

	uint8_t __far* dst = _s_screen + (dcvars->yl * SCREENWIDTH) + dcvars->x;

	const uint16_t fracstep = dcvars->fracstep;
	uint16_t frac = (dcvars->texturemid >> COLEXTRABITS) + (dcvars->yl - CENTERY) * fracstep;

	D_Column(dst, dcvars->colormap, count, dcvars->source, frac, fracstep);
}


void R_DrawColumnWall(const draw_column_vars_t *dcvars)
{
	R_DrawColumnSprite(dcvars);
}


void R_DrawColumn(const draw_column_vars_t *dcvars)   // the sky, with textured floors (r_sky.c)
{
	R_DrawColumnSprite(dcvars);
}


void R_DrawColumnFlat(uint8_t col, const draw_column_vars_t *dcvars)
{
	int16_t count = (dcvars->yh - dcvars->yl) + 1;

	// Zero length, column does not exceed a pixel.
	if (count <= 0)
		return;

	if (dcvars->yl < 0 || dcvars->yh >= SCREENHEIGHT || dcvars->x < 0 || dcvars->x >= SCREENWIDTH)
	{
		badcols++;
		return;
	}

	D_Fill(_s_screen + (dcvars->yl * SCREENWIDTH) + dcvars->x, col, count);
}


#define FUZZOFF 120 /* SCREENWIDTH / 2 so it fits in an int8_t */
#define FUZZTABLE 50

static const int8_t fuzzoffset[FUZZTABLE] =
{
	FUZZOFF,-FUZZOFF,FUZZOFF,-FUZZOFF,FUZZOFF,FUZZOFF,-FUZZOFF,
	FUZZOFF,FUZZOFF,-FUZZOFF,FUZZOFF,FUZZOFF,FUZZOFF,-FUZZOFF,
	FUZZOFF,FUZZOFF,FUZZOFF,-FUZZOFF,-FUZZOFF,-FUZZOFF,-FUZZOFF,
	FUZZOFF,-FUZZOFF,-FUZZOFF,FUZZOFF,FUZZOFF,FUZZOFF,FUZZOFF,-FUZZOFF,
	FUZZOFF,-FUZZOFF,FUZZOFF,FUZZOFF,-FUZZOFF,-FUZZOFF,FUZZOFF,
	FUZZOFF,-FUZZOFF,-FUZZOFF,-FUZZOFF,-FUZZOFF,FUZZOFF,FUZZOFF,
	FUZZOFF,FUZZOFF,-FUZZOFF,FUZZOFF,FUZZOFF,-FUZZOFF,FUZZOFF
};

//
// Framebuffer postprocessing.
// Creates a fuzzy image by copying pixels
//  from adjacent ones to left and right.
// Used with an all black colormap, this
//  could create the SHADOW effect,
//  i.e. spectres and invisible players.
//
void R_DrawFuzzColumn(const draw_column_vars_t *dcvars)
{
	int16_t dc_yl = dcvars->yl;
	int16_t dc_yh = dcvars->yh;

	// Adjust borders. Low...
	if (dc_yl <= 0)
		dc_yl = 1;

	// .. and high.
	if (dc_yh >= VIEWWINDOWHEIGHT - 1)
		dc_yh = VIEWWINDOWHEIGHT - 2;

	int16_t count = (dc_yh - dc_yl) + 1;

	// Zero length, column does not exceed a pixel.
	if (count <= 0)
		return;

	const uint8_t* colormap = &fullcolormap[6 * 256];

	uint8_t __far* dest = _s_screen + (dc_yl * SCREENWIDTH) + dcvars->x;

	static int16_t fuzzpos = 0;

	I_GpuFence();                                  // reads the pixels around it: the GPU must be done

	if (gpulogging)                                // -gpulog: mark the pixels the CPU draws here (not a GPU command)
	{
		uint32_t fd = D_Phys(dest);
		uint16_t w[4] = {0x007E, (uint16_t)fd, (uint16_t)(fd >> 16), (uint16_t)count};
		D_Log(w, 4, (const uint8_t __far*)dest, 0);
	}

	do
	{
		*dest = colormap[dest[fuzzoffset[fuzzpos] * 2]];
		dest += SCREENWIDTH;

		fuzzpos++;
		if (fuzzpos >= FUZZTABLE)
			fuzzpos = 0;

	} while(--count);
}


#if !defined FLAT_SPAN
void R_DrawSpan(uint16_t y, uint16_t x1, uint16_t x2, const draw_span_vars_t *dsvars)
{
	if (x2 <= x1)
		return;
	if (x2 > VIEWWINDOWWIDTH || y >= VIEWWINDOWHEIGHT)
	{
		badspans++;
		return;
	}
	uint16_t count = (x2 - x1);

	D_Span(_s_screen + (y * SCREENWIDTH) + x1, dsvars->colormap, count, dsvars->source, dsvars->position, dsvars->step);
}
#endif


//
// V_ClearViewWindow
//
void V_ClearViewWindow(void)
{
	I_GpuFence();
	_fmemset(_s_screen, 0, SCREENWIDTH * (SCREENHEIGHT - ST_HEIGHT));
}


void V_InitDrawLine(void)
{
	// Do nothing
}


void V_ShutdownDrawLine(void)
{
	// Do nothing
}


//
// V_DrawLine()
//
// Draw a line in the frame buffer.
// Classic Bresenham w/ whatever optimizations needed for speed
//
// Passed the frame coordinates of line, and the color to be drawn
// Returns nothing
//
void V_DrawLine(int16_t x0, int16_t y0, int16_t x1, int16_t y1, uint8_t color)
{
	I_GpuFence();
	int16_t dx = abs(x1 - x0);
	int16_t sx = x0 < x1 ? 1 : -1;

	int16_t dy = -abs(y1 - y0);
	int16_t sy = y0 < y1 ? 1 : -1;

	int16_t err = dx + dy;

	while (true)
	{
		_s_screen[y0 * SCREENWIDTH + x0] = color;

		if (x0 == x1 && y0 == y1)
			break;

		int16_t e2 = 2 * err;

		if (e2 >= dy)
		{
			err += dy;
			x0  += sx;
		}

		if (e2 <= dx)
		{
			err += dx;
			y0  += sy;
		}
	}
}


/*
 * V_DrawBackground tiles a 64x64 patch over the entire screen, providing the
 * background for the Help and Setup screens, and plot text between levels.
 * cphipps - used to have M_DrawBackground, but that was used the framebuffer
 * directly, so this is my code from the equivalent function in f_finale.c
 */
void V_DrawBackground(int16_t backgroundnum)
{
	I_GpuFence();
	/* erase the entire screen to a tiled background */
	const byte __far* src = W_GetLumpByNum(backgroundnum);

	for (int16_t y = 0; y < SCREENHEIGHT; y++)
	{
		for (int16_t x = 0; x < SCREENWIDTH; x += 64)
		{
			uint8_t __far* d = &_s_screen[y * SCREENWIDTH + x];
			const byte __far* s = &src[((y & 63) * 64)];

			size_t len = 64;

			if (SCREENWIDTH - x < 64)
				len = SCREENWIDTH - x;

			_fmemcpy(d, s, len);
		}
	}

	Z_ChangeTagToCache(src);
}


void V_DrawRaw(int16_t num, uint16_t offset)
{
	I_GpuFence();
	const uint8_t __far* lump = W_TryGetLumpByNum(num);

	if (lump != NULL)
	{
		uint16_t lumpLength = W_LumpLength(num);
		_fmemcpy(&_s_screen[offset], lump, lumpLength);
		Z_ChangeTagToCache(lump);
	}
	else
		W_ReadLumpByNum(num, &_s_screen[offset]);
}


void ST_Drawer(void)
{
	if (ST_NeedUpdate())
		ST_doRefresh();
	else
		drawStatusBar = false;
}


void V_DrawPatchNotScaled(int16_t x, int16_t y, const patch_t __far* patch)
{
	I_GpuFence();
	y -= patch->topoffset;
	x -= patch->leftoffset;

	byte __far* desttop = _s_screen + (y * SCREENWIDTH) + x;

	int16_t width = patch->width;

	for (int16_t col = 0; col < width; col++, desttop++)
	{
		const column_t __far* column = (const column_t __far*)((const byte __far*)patch + (uint16_t)patch->columnofs[col]);

		// step through the posts in a column
		while (column->topdelta != 0xff)
		{
			const byte __far* source = (const byte __far*)column + 3;
			byte __far* dest = desttop + (column->topdelta * SCREENWIDTH);

			uint16_t count = column->length;

			if (count == 7)
			{
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++;
			}
			else if (count == 3)
			{
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++;
			}
			else if (count == 5)
			{
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++;
			}
			else if (count == 6)
			{
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++;
			}
			else if (count == 2)
			{
				*dest = *source++; dest += SCREENWIDTH;
				*dest = *source++;
			}
			else
			{
				while (count--)
				{
					*dest = *source++; dest += SCREENWIDTH;
				}
			}

			column = (const column_t __far*)((const byte __far*)column + column->length + 4);
		}
	}
}


void V_DrawPatchScaled(int16_t x, int16_t y, const patch_t __far* patch)
{
	I_GpuFence();
	static const int32_t   DX  = (((int32_t)SCREENWIDTH)<<FRACBITS) / SCREENWIDTH_VGA;
	static const int16_t   DXI = ((((int32_t)SCREENWIDTH_VGA)<<FRACBITS) / SCREENWIDTH) >> 8;
	static const int32_t   DY  = ((((int32_t)SCREENHEIGHT)<<FRACBITS)+(FRACUNIT-1)) / SCREENHEIGHT_VGA;
	static const int16_t   DYI = ((((int32_t)SCREENHEIGHT_VGA)<<FRACBITS) / SCREENHEIGHT) >> 8;

	y -= patch->topoffset;
	x -= patch->leftoffset;

	const int16_t left   = ( x * DX ) >> FRACBITS;
	const int16_t right  = ((x + patch->width)  * DX) >> FRACBITS;
	const int16_t bottom = ((y + patch->height) * DY) >> FRACBITS;

	uint16_t   col = 0;

	for (int16_t dc_x = left; dc_x < right; dc_x++, col += DXI)
	{
		if (dc_x < 0)
			continue;
		else if (dc_x >= SCREENWIDTH)
			break;

		const column_t __far* column = (const column_t __far*)((const byte __far*)patch + (uint16_t)patch->columnofs[col >> 8]);

		// step through the posts in a column
		while (column->topdelta != 0xff)
		{
			int16_t dc_yl = (((y + column->topdelta) * DY) >> FRACBITS);

			if ((dc_yl >= SCREENHEIGHT) || (dc_yl > bottom))
				break;

			int16_t dc_yh = (((y + column->topdelta + column->length) * DY) >> FRACBITS);

			byte __far* dest = _s_screen + (dc_yl * SCREENWIDTH) + dc_x;

			int16_t frac = 0;

			const byte __far* source = (const byte __far*)column + 3;

			int16_t count = dc_yh - dc_yl;
			while (count--)
			{
				*dest = source[frac >> 8];
				dest += SCREENWIDTH;
				frac += DYI;
			}

			column = (const column_t __far*)((const byte __far*)column + column->length + 4);
		}
	}
}


static uint16_t __far* frontbuffer;
static  int16_t __far* wipe_y_lookup;


void wipe_StartScreen(void)
{
	I_GpuFence();
	frontbuffer = Z_TryMallocStatic(SCREENWIDTH * SCREENHEIGHT);
	if (frontbuffer)
	{
		// copy back buffer to front buffer
		_fmemcpy(frontbuffer, _s_screen, SCREENWIDTH * SCREENHEIGHT);
	}
}


static boolean wipe_ScreenWipe(int16_t ticks)
{
	boolean done = true;

	uint16_t __far* backbuffer = (uint16_t __far*)_s_screen;

	while (ticks--)
	{
		I_DrawBuffer((uint8_t __far*)frontbuffer);
		I_GpuFence();                              // the GPU reads frontbuffer, which the CPU changes next
		for (int16_t i = 0; i < SCREENWIDTH / 2; i++)
		{
			if (wipe_y_lookup[i] < 0)
			{
				wipe_y_lookup[i]++;
				done = false;
				continue;
			}

			// scroll down columns, which are still visible
			if (wipe_y_lookup[i] < SCREENHEIGHT)
			{
				/* cph 2001/07/29 -
				 *  The original melt rate was 8 pixels/sec, i.e. 25 frames to melt
				 *  the whole screen, so make the melt rate depend on SCREENHEIGHT
				 *  so it takes no longer in high res
				 */
				int16_t dy = (wipe_y_lookup[i] < 16) ? wipe_y_lookup[i] + 1 : SCREENHEIGHT / 25;
				// At most dy shall be so that the column is shifted by SCREENHEIGHT (i.e. just invisible)
				if (wipe_y_lookup[i] + dy >= SCREENHEIGHT)
					dy = SCREENHEIGHT - wipe_y_lookup[i];

				uint16_t __far* s = &frontbuffer[i] + ((SCREENHEIGHT - dy - 1) * (SCREENWIDTH / 2));

				uint16_t __far* d = &frontbuffer[i] + ((SCREENHEIGHT - 1) * (SCREENWIDTH / 2));

				// scroll down the column. Of course we need to copy from the bottom... up to
				// SCREENHEIGHT - yLookup - dy

				for (int16_t j = SCREENHEIGHT - wipe_y_lookup[i] - dy; j; j--)
				{
					*d = *s;
					d += -(SCREENWIDTH / 2);
					s += -(SCREENWIDTH / 2);
				}

				// copy new screen. We need to copy only between y_lookup and + dy y_lookup
				s = &backbuffer[i]  + wipe_y_lookup[i] * SCREENWIDTH / 2;
				d = &frontbuffer[i] + wipe_y_lookup[i] * SCREENWIDTH / 2;

				for (int16_t j = 0 ; j < dy; j++)
				{
					*d = *s;
					d += (SCREENWIDTH / 2);
					s += (SCREENWIDTH / 2);
				}

				wipe_y_lookup[i] += dy;
				done = false;
			}
		}
	}

	return done;
}


static void wipe_initMelt()
{
	wipe_y_lookup = Z_MallocStatic((SCREENWIDTH / 2) * sizeof(int16_t));

	// setup initial column positions (y<0 => not ready to scroll yet)
	wipe_y_lookup[0] = -(M_Random() % 16);
	for (int8_t i = 1; i < SCREENWIDTH / 2; i++)
	{
		int8_t r = (M_Random() % 3) - 1;

		wipe_y_lookup[i] = wipe_y_lookup[i - 1] + r;

		if (wipe_y_lookup[i] > 0)
			wipe_y_lookup[i] = 0;
		else if (wipe_y_lookup[i] == -16)
			wipe_y_lookup[i] = -15;
	}
}


//
// D_Wipe
//
// CPhipps - moved the screen wipe code from D_Display to here
// The screens to wipe between are already stored, this just does the timing
// and screen updating

void D_Wipe(void)
{
	if (!frontbuffer)
		return;

	wipe_initMelt();

	boolean done;
	int32_t wipestart = I_GetTime() - 1;

	do
	{
		int32_t nowtime;
		int16_t tics;
		do
		{
			nowtime = I_GetTime();
			tics = nowtime - wipestart;
		} while (!tics);

		wipestart = nowtime;
		done = wipe_ScreenWipe(tics);

		M_Drawer();                   // menu is drawn even on top of wipes

	} while (!done);

	Z_Free(frontbuffer);
	Z_Free(wipe_y_lookup);
}
