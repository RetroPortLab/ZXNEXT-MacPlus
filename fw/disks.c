// NEXTMacPlus: the disk images, as MiSTer's ARM side serves them to the
// MacPlus core (hps_io's block interface: Main_MiSTer's user_io.cpp).
//
// The core asks for a 512-byte block of a slot's image (sd_rd, or sd_wr
// for a write) at a block number (sd_lba); the answer is the "ack", during
// which the block's 256 words go into, or come out of, the core's buffer.
// A floppy image is read whole into the SRAM by the core when it is
// mounted (rtl/floppy_loader.v: 1600 blocks for 800K), and written back a
// block at a time when the Mac writes to it; the SCSI disks and the HD20
// ask for their blocks as the Mac reads them.
//
// GPL-3.0
#include "lib.h"
#include "hw.h"
#include "fatfs/ff.h"
#include "disks.h"

static FIL f[D_SLOTS];
static uint8_t open_[D_SLOTS], ro_[D_SLOTS];
// fast seek tables for the big images (a fragmented file that needs more
// than the table has seeks the slow way)
#define CLMT 64
static DWORD clmt[3][CLMT];
static uint32_t blk[128];         // a block, word aligned

int disk_mounted(int slot)  { return open_[slot]; }
int disk_readonly(int slot) { return ro_[slot]; }

void disk_unmount(int slot)
{
	if (open_[slot]) f_close(&f[slot]);
	open_[slot] = 0;
	IMG_SIZE = 0;
	IMG_MOUNT = (uint32_t)slot;
}

int disk_mount(int slot, const char *path, const char **why)
{
	if (open_[slot]) { f_close(&f[slot]); open_[slot] = 0; }
	int ro = 0;
	if (f_open(&f[slot], path, FA_READ | FA_WRITE) != FR_OK) {
		if (f_open(&f[slot], path, FA_READ) != FR_OK) { *why = "Can't open the file"; return 0; }
		ro = 1;
	}
	uint32_t size = f_size(&f[slot]);
	if (slot == D_FD1 || slot == D_FD2) {
		if (size != 819200 && size != 409600) { f_close(&f[slot]); *why = "Not a 400K/800K .dsk"; return 0; }
	}
	else {
		if (size < 512 * 32) { f_close(&f[slot]); *why = "Too small for a disk"; return 0; }
		int t = slot == D_HD20 ? 2 : slot;
		f[slot].cltbl = clmt[t];
		clmt[t][0] = CLMT;
		if (f_lseek(&f[slot], CREATE_LINKMAP) != FR_OK) f[slot].cltbl = 0;
	}
	open_[slot] = 1;
	ro_[slot] = ro;
	IMG_SIZE = size;
	IMG_MOUNT = (uint32_t)slot | (ro ? 0x100u : 0);
	printf_("disk %d: %s, %u KB%s\n", slot, path, (unsigned)(size >> 10), ro ? " (read only)" : "");
	return 1;
}

static void serve_read(int slot)
{
	BLK_SEL = (uint32_t)slot;
	uint32_t lba = BLK_LBA;
	UINT n = 0;
	if (!open_[slot] || f_lseek(&f[slot], lba * 512u) != FR_OK || f_read(&f[slot], blk, 512, &n) != FR_OK) n = 0;
	if (n < 512) memset((uint8_t *)blk + n, 0, 512 - n);
	BLK_SEL = (uint32_t)slot | 0x100u;
	for (int i = 0; i < 128; i++) {
		uint32_t w = blk[i];
		BLK_DATA = w & 0xFFFF;            // the first byte in the low half, as MiSTer's
		BLK_DATA = w >> 16;
	}
	BLK_SEL = (uint32_t)slot;
}

static void serve_write(int slot)
{
	BLK_SEL = (uint32_t)slot;
	uint32_t lba = BLK_LBA;
	BLK_SEL = (uint32_t)slot | 0x100u;
	for (int i = 0; i < 128; i++) {
		uint32_t lo = BLK_DATA & 0xFFFF;
		uint32_t hi = BLK_DATA & 0xFFFF;
		blk[i] = lo | (hi << 16);
	}
	BLK_SEL = (uint32_t)slot;
	UINT n;
	if (open_[slot] && !ro_[slot] && f_lseek(&f[slot], lba * 512u) == FR_OK) {
		// (a whole, aligned block goes straight to the card: nothing else
		// of the file changes, so there is nothing to sync)
		f_write(&f[slot], blk, 512, &n);
	}
}

void disk_poll(void)
{
	uint32_t r = BLK_REQ;
	if (!r) return;
	for (int s = 0; s < D_SLOTS; s++) {
		if (r & (1u << s)) serve_read(s);
		else if (r & (0x100u << s)) serve_write(s);
	}
}

int disk_busy(void) { return (DISK_STAT >> 6) & 3; }
