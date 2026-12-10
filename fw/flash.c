// NEXTMacPlus: the Mac's ROMs in the Next's configuration flash (0.7).
//
// With 4 MB of RAM the whole SRAM is the Mac's, so its ROM is read from the
// flash instead, by next/flash_qread.v, while the Mac runs.  NEXTSNES's
// flash.c (which keeps the end of a 4 MB game there) made over for the Mac.
//
// What is written, and where:
//   - only in this core's own slot: the slot is found by looking for the
//     core's bitstream (compared with /machines/macplus/core3.bit) at the
//     slot starts, and the ROM goes in its last 256 KB, with a 4 KB sector
//     before it holding a mark.  0.7.4: one place for all the models (it
//     was 512 KB, a place each, until the 0.7.3 bitstream grew past it), so
//     changing the model rewrites it (a few seconds, once per change);
//   - only if that area is past the end of the bitstream, and either blank
//     (all FF), carrying the mark (ours already) or holding a Mac ROM where
//     0.7 to 0.7.3 put the Plus's (ours, from before the mark moved);
//   - and next/host_soc.v refuses, in hardware, any program or erase below
//     0x01100000, where the Next's own firmware and cores are, and any
//     command but the ones used here.
// A ROM already there (same checksum as the file) is not written again.
//
// The plain SPI side shares the SD card's SPI engine: SPI_CTRL bit 2 routes
// the clock (through STARTUPE2 to CCLK), the chip select and MISO to it.
// While the Mac reads the flash it is in its continuous read mode and takes
// no commands: flash_play_off() ends that, and is called before anything
// else here and before the core hands back to the Next.
//
// GPL-3.0
#include "lib.h"
#include "hw.h"
#include "flash.h"

#define FL_DIV     1u              // 31.3 MHz / 4 = 7.8 MHz
#define SLOT       0x220000u       // a core slot (2176 KB); this core's own is found, not assumed
#define FLOOR      0x01100000u     // slot 8: nothing is written below it
#define FL_SIZE    0x02000000u
#define AREA       0x40000u        // the ROM's place at the end of the slot (256 KB: the SE's is the biggest)
#define CORE_BIT   "/machines/macplus/core3.bit"
static const char mark[16] = "NEXTMacPlus ROMs";

#define buf   (scratch + 1024)     // 512 bytes
static uint8_t playing;

static inline uint8_t xfer(uint8_t b)
{
	while (SPI_DATA & 0x100) ;
	SPI_DATA = b;
	while (SPI_DATA & 0x100) ;
	return (uint8_t)SPI_DATA;
}

static void fcs(int sel) { SPI_CTRL = (FL_DIV << 8) | 4u | (sel ? 0u : 1u); }

static void cmd_a(uint8_t c, uint32_t a) { fcs(1); xfer(c); xfer(a >> 24); xfer(a >> 16); xfer(a >> 8); xfer(a); }

// n bytes (a multiple of 4, up to 512) from address a
static void fl_read(uint32_t a, uint8_t *d, int n)
{
	cmd_a(0x13, a);
	SPI_BURST = n;
	uint32_t *w = (uint32_t *)d;
	for (int i = 0; i < n / 4; i++) w[i] = SPI_BURST;
	fcs(0);
}

// write enable, the command, and wait for it to finish (an erase: up to 2 s)
static int fl_write(uint8_t c, uint32_t a, const uint8_t *d, int n)
{
	fcs(1); xfer(0x06); fcs(0);
	cmd_a(c, a);
	for (int i = 0; i < n; i++) xfer(d[i]);
	fcs(0);
	uint32_t t = millis();
	for (;;) {
		fcs(1); xfer(0x05); uint8_t s = xfer(0xFF); fcs(0);
		if (!(s & 1)) return 1;
		if (millis() - t > 4000) return 0;
	}
}

// a checksum of len bytes: from the file (f) or from the flash (at a)
static uint32_t sum_of(FIL *f, uint32_t a, uint32_t len)
{
	uint32_t s1 = 1, s2 = 0;
	UINT n;
	for (uint32_t o = 0; o < len; o += 512) {
		uint32_t want = len - o > 512 ? 512 : len - o;
		if (f) { if (f_read(f, buf, want, &n) != FR_OK || n != want) return 0; }
		else fl_read(a + o, buf, 512);
		for (uint32_t i = 0; i < want; i++) { s1 += buf[i]; s2 += s1; }
	}
	return (s2 << 16) ^ s1;
}

// a Mac ROM's own checksum (its first long: the sum of its 16-bit words
// after it) is right for a 128 KB ROM at a: the Plus ROM 0.7 to 0.7.3 left
static int mac_rom_at(uint32_t a)
{
	uint32_t sum = 0, want = 0;
	for (uint32_t o = 0; o < 0x20000; o += 512) {
		fl_read(a + o, buf, 512);
		for (int i = o ? 0 : 4; i < 512; i += 2) sum += (uint32_t)(buf[i] << 8 | buf[i + 1]);
		if (!o) want = (uint32_t)buf[0] << 24 | (uint32_t)buf[1] << 16 | (uint32_t)buf[2] << 8 | buf[3];
	}
	return want != 0xFFFFFFFFu && sum == want;
}

static int find_sync(const uint8_t *b, int n)
{
	for (int i = 0; i + 4 <= n; i++)
		if (b[i] == 0xAA && b[i + 1] == 0x99 && b[i + 2] == 0x55 && b[i + 3] == 0x66) return i;
	return -1;
}

void flash_play_off(void)
{
	if (playing) {
		// a continuous read with the enhance bits 00 ends the mode
		AK_CS = 3;
		AK_DATA = 0; AK_DATA = 0;
		while (AK_STATUS & 1) ;
		playing = 0;
	}
	AK_CS = 0;
	// (and FF: as an address and enhance bits it ends the mode too, as a
	// command it does nothing)
	fcs(0); xfer(0xFF);             // STARTUPE2 swallows the first three CCLK edges after configuration
	fcs(1); xfer(0xFF); xfer(0xFF); fcs(0);
}

int flash_rom(FIL *f, int rom, uint32_t len, const char **why, void (*progress)(const char *))
{
	static uint32_t data;           // where the ROMs go (0: not looked for yet)
	UINT n;
	flash_play_off();
	*why = "Flash: not the expected chip";
	fcs(1); xfer(0x9F); uint8_t id = xfer(0xFF); id += xfer(0xFF); id += xfer(0xFF); fcs(0);
	if (id != (uint8_t)(0xC2 + 0x20 + 0x19)) return 0;

	if (!data) {
		// this core's slot: the one whose bitstream is core3.bit's
		FIL c;
		*why = "4 MB: no machines/macplus/core3";
		if (f_open(&c, CORE_BIT, FA_READ) != FR_OK) return 0;
		f_read(&c, buf, 512, &n);
		int fs = find_sync(buf, n);
		uint32_t blen = f_size(&c) - fs;
		if (fs >= 0) { f_lseek(&c, fs + 0x40000); f_read(&c, buf + 256, 256, &n); }
		f_close(&c);
		*why = "4 MB: reinstall the core first";      // (core3.bit is not what is in the flash)
		if (fs < 0 || n != 256) return 0;
		uint32_t at = 0, end = 0;
		for (uint32_t s = FLOOR; s + SLOT <= FL_SIZE && !at; s += SLOT)
			for (uint32_t o = 0; o < 0x1000 && !at; o += 252) {      // (252: a sync word across two reads is still found)
				fl_read(s + o, buf, 256);
				int k = find_sync(buf, 256);
				if (k < 0) continue;
				end = s + o + k + blen;
				fl_read(s + o + k + 0x40000, buf, 256);
				if (!memcmp(buf, buf + 256, 256)) at = s;
				break;
			}
		if (!at) return 0;
		*why = "4 MB: no room left in the flash";
		if (((end + 0xFFF) & ~0xFFFu) > at + SLOT - AREA - 0x1000) return 0;
		data = at + SLOT - AREA;
	}

	(void)rom;
	uint32_t base = data;
	uint32_t want = sum_of(f, 0, len);
	*why = "ROM file could not be read";
	if (!want) return 0;
	if (want != sum_of(0, base, len)) {
		// not there yet.  The area must be ours already or blank
		fl_read(data - 0x1000, buf, 16);
		int ours = !memcmp(buf, mark, 16);
		if (!ours && !mac_rom_at(data)) {
			*why = "4 MB: flash area is in use";
			for (uint32_t a = data - 0x1000; a < data + AREA; a += 512) {
				fl_read(a, buf, 512);
				for (int i = 0; i < 512; i++) if (buf[i] != 0xFF) return 0;
			}
		}
		*why = "4 MB: flash write failed";
		progress("Writing the ROM to flash");
		if (!ours && !fl_write(0x21, data - 0x1000, 0, 0)) return 0;            // 4 KB: the mark
		for (uint32_t a = base; a < base + len; a += 0x10000) if (!fl_write(0xDC, a, 0, 0)) return 0;
		if (!ours && !fl_write(0x12, data - 0x1000, (const uint8_t *)mark, 16)) return 0;
		f_lseek(f, f_tell(f) - len);
		for (uint32_t o = 0; o < len; o += 256) {
			memset(buf, 0xFF, 256);
			if (f_read(f, buf, len - o > 256 ? 256 : len - o, &n) != FR_OK) return 0;
			if (!fl_write(0x12, base + o, buf, 256)) return 0;
		}
		if (want != sum_of(0, base, len)) return 0;
	}

	// continuous mode (a read with the enhance bits A5), then the Mac's reads
	// (each at base + the ROM offset)
	SPI_CTRL = (FL_DIV << 8) | 1u;
	AK_CS = 5;
	AK_DATA = base >> 16; AK_DATA = base & 0xFFFF;
	while (AK_STATUS & 1) ;
	AK_CS = 15;
	AK_DATA = base >> 16; AK_DATA = base & 0xFFFF;
	playing = 1;
	return 1;
}
