/*-----------------------------------------------------------------------------
 *
 *  ECE 385 PC/XT project: AdLib (OPL2) music for Doom8088.
 *  Written for this project (not taken from another Doom port). GPL-2 like the rest of Doom8088.
 *
 *  Plays Doom's own songs (MUS lumps D_E1M1 .. D_VICTOR) with Doom's own OPL instrument bank (GENMIDI) on any
 *  AdLib-compatible card at 388h, including our FM synthesiser (rtl/audio/opl2.sv). The score advances
 *  140 times a second from Doom8088's timer task scheduler (a_taskmn.c), as MUS songs are timed.
 *
 *  MUS: header "MUS\x1a", score length, score start, ...; events: bit 7 = last of a group (a musdelay follows,
 *  7 bits per byte, high bit = more), bits 6-4 = type (0 release, 1 play [+volume], 2 pitch bend,
 *  3 system, 4 controller, 6 end), bits 3-0 = channel (15 = percussion).
 *  GENMIDI: "#OPL_II#", then 175 instruments of 36 bytes (128 melodic, 47 percussion for notes 35-81):
 *  flags (16 bits; bit 0 = fixed note), fine tuning, fixed note, then two voices of 16 bytes:
 *  modulator 20h 60h 80h E0h KSL level, feedback (C0h), carrier 20h 60h 80h E0h KSL level, -, note offset.
 *  Only the first voice of an instrument is used (9 OPL2 voices are few for two-voice instruments).
 *
 *  Options: -nomusic, -adlibslow (the full delays a real AdLib card needs after each register write),
 *  -opllog (record every OPL register write with its music tick into OPLLOG.BIN, for tools/doom_music_wav.py).
 *
 *-----------------------------------------------------------------------------*/

#include <conio.h>
#include <dos.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "compiler.h"
#include "doomdef.h"
#include "d_main.h"
#include "i_sound.h"
#include "sounds.h"
#include "i_system.h"
#include "w_wad.h"
#include "z_zone.h"

#include "i_adlibt.h"

#define ADLIB          0x388
#define MUSIC_PRIORITY 2
#define MUS_TICRATE    140
#define NVOICES        9

void TS_ScheduleTask(void (*function)(void), int16_t rate, int16_t priority);
void TS_Terminate(int16_t priority);

static boolean present;
static boolean slow;
static const uint8_t __far* genmidi;               // the instrument bank, kept while music plays
static const uint8_t __far* score;                 // the song's score
static int16_t  songlump = -1;
static uint16_t scorestart, scorelen, pos;
static volatile boolean playing;
static boolean  looping;
static uint16_t musdelay;
static uint16_t tick;
static uint8_t  musvolume = 15;

static uint8_t  chaninstr[16], chanvol[16], chanlastvol[16];

typedef struct {
	uint8_t  used, chan, note, vol;
	int16_t  instr;                                // loaded instrument, -1 = none
	uint16_t age, freq;                            // freq: (block << 10) | F-number, for key off
} voice_t;
static voice_t voices[NVOICES];
static uint16_t agecounter;

static uint8_t __far* oplog;                       // -opllog: tick (2 bytes), register, value
static uint16_t oplogn, oplogmax;


static void OPL_Write(uint8_t reg, uint8_t val)
{
	outp(ADLIB, reg);
	for (uint8_t i = slow ? 6 : 1; i; i--)
		inp(ADLIB);
	outp(ADLIB + 1, val);
	for (uint8_t i = slow ? 35 : 1; i; i--)
		inp(ADLIB);

	if (oplog && oplogn + 4 <= oplogmax)
	{
		oplog[oplogn++] = tick;
		oplog[oplogn++] = tick >> 8;
		oplog[oplogn++] = reg;
		oplog[oplogn++] = val;
	}
}


static boolean OPL_Detect(void)                     // the usual AdLib detection, with the chip's timer 1
{
	OPL_Write(0x04, 0x60);
	OPL_Write(0x04, 0x80);
	uint8_t s1 = inp(ADLIB);
	OPL_Write(0x02, 0xff);
	OPL_Write(0x04, 0x21);
	for (uint16_t i = 0; i < 400; i++)
		inp(ADLIB);
	uint8_t s2 = inp(ADLIB);
	OPL_Write(0x04, 0x60);
	OPL_Write(0x04, 0x80);
	return (s1 & 0xe0) == 0x00 && (s2 & 0xe0) == 0xc0;
}


static void OPL_Reset(void)
{
	for (uint16_t r = 0x01; r <= 0xf5; r++)
		OPL_Write(r, 0);
	OPL_Write(0x01, 0x20);                         // waveform select on
	for (uint8_t v = 0; v < NVOICES; v++)
	{
		voices[v].used  = 0;
		voices[v].instr = -1;
	}
}


static uint8_t OpOffset(uint8_t v)                 // register offset of a voice's modulator; carrier = + 3
{
	return (v / 3) * 8 + (v % 3);
}


static const uint8_t __far* Instrument(int16_t i)
{
	return genmidi + 8 + i * 36;
}


static void Voice_Load(uint8_t v, int16_t instr)   // the instrument's first voice into OPL voice v
{
	if (voices[v].instr == instr)
		return;
	voices[v].instr = instr;
	const uint8_t __far* d = Instrument(instr) + 4;
	uint8_t m = OpOffset(v), c = m + 3;
	OPL_Write(0x40 + c, 0x3f);                     // silent while it changes
	OPL_Write(0x20 + m, d[0]);
	OPL_Write(0x60 + m, d[1]);
	OPL_Write(0x80 + m, d[2]);
	OPL_Write(0xe0 + m, d[3]);
	OPL_Write(0x40 + m, (d[4] & 0xc0) | (d[5] & 0x3f));
	OPL_Write(0xc0 + v, d[6]);
	OPL_Write(0x20 + c, d[7]);
	OPL_Write(0x60 + c, d[8]);
	OPL_Write(0x80 + c, d[9]);
	OPL_Write(0xe0 + c, d[10]);
}


static void Voice_Volume(uint8_t v, uint8_t vol)   // vol 0..127 (note x channel x music volume)
{
	const uint8_t __far* d = Instrument(voices[v].instr) + 4;
	uint8_t extra = volumeAtten[vol];
	uint8_t car = (d[12] & 0x3f) + extra;
	if (car > 0x3f)
		car = 0x3f;
	OPL_Write(0x40 + OpOffset(v) + 3, (d[11] & 0xc0) | car);
	if (d[6] & 1)                                  // additive: the modulator is heard too
	{
		uint8_t mod = (d[5] & 0x3f) + extra;
		if (mod > 0x3f)
			mod = 0x3f;
		OPL_Write(0x40 + OpOffset(v), (d[4] & 0xc0) | mod);
	}
}


static void Voice_Off(uint8_t v)
{
	OPL_Write(0xb0 + v, voices[v].freq >> 8);       // key bit clear, block and F-number kept
	voices[v].used = 0;
}


static void Note_Off(uint8_t chan, uint8_t note)
{
	for (uint8_t v = 0; v < NVOICES; v++)
		if (voices[v].used && voices[v].chan == chan && voices[v].note == note)
			Voice_Off(v);
}


static void Channel_Off(uint8_t chan)
{
	for (uint8_t v = 0; v < NVOICES; v++)
		if (voices[v].used && voices[v].chan == chan)
			Voice_Off(v);
}


static void Note_On(uint8_t chan, uint8_t note, uint8_t vol)
{
	int16_t instr;
	int16_t key;
	if (chan == 15)                                // percussion: the instrument is the note
	{
		if (note < 35 || note > 81)
			return;
		instr = 128 + note - 35;
	}
	else
		instr = chaninstr[chan];

	const uint8_t __far* in = Instrument(instr);
	uint16_t flags = in[0] | (in[1] << 8);
	if (flags & 1)
		key = in[3];                               // fixed note
	else
	{
		int16_t offset = (int16_t)(in[4 + 14] | (in[4 + 15] << 8));
		key = note + offset;
	}
	if (key < 0)
		key = 0;
	else if (key > 127)
		key = 127;

	// a free voice, else the one sounding longest
	uint8_t best = 0;
	for (uint8_t v = 0; v < NVOICES; v++)
	{
		if (!voices[v].used)
		{
			best = v;
			goto found;
		}
		if ((uint16_t)(agecounter - voices[v].age) > (uint16_t)(agecounter - voices[best].age))
			best = v;
	}
	Voice_Off(best);
found:
	Voice_Load(best, instr);
	voices[best].used = 1;
	voices[best].chan = chan;
	voices[best].note = note;
	voices[best].age  = agecounter++;

	uint16_t v = (uint16_t)vol * chanvol[chan] / 127 * musvolume / 15;
	Voice_Volume(best, v > 127 ? 127 : v);

	uint16_t f = noteTable[key];
	uint16_t keybits = ((f >> 10) << 2) | ((f & 0x3ff) >> 8);
	OPL_Write(0xa0 + best, f & 0xff);
	OPL_Write(0xb0 + best, 0x20 | keybits);
	voices[best].freq = keybits << 8;              // B0h value without the key bit, for Voice_Off
}


static void Music_Stop(void)
{
	playing = false;
	for (uint8_t v = 0; v < NVOICES; v++)
		if (voices[v].used)
			Voice_Off(v);
}


static void Music_Rewind(void)
{
	pos   = scorestart;
	musdelay = 0;
	for (uint8_t c = 0; c < 16; c++)
	{
		chaninstr[c]   = 0;
		chanvol[c]     = 100;
		chanlastvol[c] = 100;
	}
}


//
// The score, 140 times a second (timer interrupt).
//
static void Music_Tick(void)
{
	tick++;
	if (!playing)
		return;
	if (musdelay)
	{
		if (--musdelay)
			return;
	}

	while (playing && musdelay == 0)
	{
		uint8_t ev   = score[pos++];
		uint8_t chan = ev & 15;
		switch ((ev >> 4) & 7)
		{
			case 0:                                // release
				Note_Off(chan, score[pos++] & 127);
				break;
			case 1:                                // play
			{
				uint8_t b = score[pos++];
				if (b & 0x80)
					chanlastvol[chan] = score[pos++] & 127;
				Note_On(chan, b & 127, chanlastvol[chan]);
				break;
			}
			case 2:                                // pitch bend (not used)
				pos++;
				break;
			case 3:                                // system event
			{
				uint8_t e = score[pos++];
				if (e == 10 || e == 11)            // all sounds / notes off
					Channel_Off(chan);
				break;
			}
			case 4:                                // controller
			{
				uint8_t ctrl = score[pos++];
				uint8_t val  = score[pos++];
				if (ctrl == 0)
					chaninstr[chan] = val & 127;
				else if (ctrl == 3)
					chanvol[chan] = val & 127;
				break;
			}
			case 5:                                // end of measure
				break;
			case 6:                                // end of the score
				Music_Stop();
				if (looping)
				{
					Music_Rewind();
					playing = true;
				}
				return;
			default:
				Music_Stop();
				return;
		}

		if (ev & 0x80)                             // a musdelay follows the last event of a group
		{
			uint16_t d = 0;
			uint8_t b;
			do
			{
				b = score[pos++];
				d = (d << 7) | (b & 127);
			} while (b & 0x80);
			musdelay = d;
		}

		if (pos >= scorestart + scorelen)          // ran off the score
		{
			Music_Stop();
			return;
		}
	}
}


//
// Interface for i_audio.c
//

boolean ADL_Init(void)
{
	if (M_CheckParm("-nomusic"))
		return false;
	slow = M_CheckParm("-adlibslow") != 0;
	present = OPL_Detect();
	if (!present)
		return false;
	OPL_Reset();
	TS_ScheduleTask(Music_Tick, MUS_TICRATE, MUSIC_PRIORITY);
	printf("I_InitMusic: AdLib music at %Xh\n", ADLIB);
	return true;
}


void ADL_Shutdown(void)
{
	if (!present)
		return;
	TS_Terminate(MUSIC_PRIORITY);
	Music_Stop();
	OPL_Reset();
	if (oplog)
	{
		FILE* f = fopen("OPLLOG.BIN", "wb");
		if (f)
		{
			static uint8_t buf[256];
			for (uint16_t i = 0; i < oplogn; i += sizeof(buf))
			{
				uint16_t k = oplogn - i < sizeof(buf) ? oplogn - i : sizeof(buf);
				_fmemcpy(buf, oplog + i, k);
				fwrite(buf, 1, k, f);
			}
			fclose(f);
		}
	}
}


static const char* const songnames[] =
{
	NULL, "D_E1M1", "D_E1M2", "D_E1M3", "D_E1M4", "D_E1M5", "D_E1M6", "D_E1M7", "D_E1M8", "D_E1M9",
	"D_INTER", "D_INTRO", "D_VICTOR", "D_INTROA"
};


void ADL_PlaySong(musicenum_t handle, boolean loop)
{
	if (!present || handle <= mus_None || handle >= NUMMUSIC)
		return;

	if (!genmidi)
	{
		genmidi = W_GetLumpByNum(W_GetNumForName("GENMIDI"));    // stays static
		if (M_CheckParm("-opllog"))
		{
			oplogmax = 60000;
			oplog = Z_TryMallocStatic(oplogmax);
			if (!oplog)
				oplogmax = 0;
		}
	}

	_disable();
	playing = false;
	_enable();

	if (score)
	{
		Z_ChangeTagToCache(score);
		score = NULL;
	}

	songlump = W_GetNumForName(songnames[handle]);
	score = W_GetLumpByNum(songlump);              // static while it plays
	scorelen   = score[4] | (score[5] << 8);
	scorestart = score[6] | (score[7] << 8);
	looping = loop;
	Music_Rewind();

	_disable();
	playing = true;
	_enable();
}


void ADL_StopSong(void)
{
	if (!present)
		return;
	_disable();
	Music_Stop();
	_enable();
	if (score)
	{
		Z_ChangeTagToCache(score);
		score = NULL;
	}
}


void ADL_SetVolume(int16_t volume)                 // 0..15
{
	musvolume = volume < 0 ? 0 : volume > 15 ? 15 : volume;
}
