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
// fast seek tables for the big images (FatFs's: a file in up to 31 pieces)
#define CLMT 64
// 0.7.3: and for a file in more pieces than that, an index of its clusters:
// every K-th cluster's number, from one walk of its chain when it is
// mounted.  A seek then starts from the nearest entry before it and walks
// at most K clusters, where FatFs alone walks the chain from the file's
// start on every seek backwards (a 1 GB image in many pieces: seconds a
// block, minutes to start the Mac, and the SCSI disk timing out).
#define IDX 256
static DWORD idx_cl[3][IDX];
// (0.7.9: a slot uses FatFs's table or the index, never both, so the table
// is the start of the index's room: 768 bytes for the firmware)
#define clmt idx_cl
static DWORD idx_k[3];            // clusters an entry; 0: no index (FatFs's table is used, or a small file)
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
		idx_k[t] = 0;
		if (f_lseek(&f[slot], CREATE_LINKMAP) != FR_OK) {
			// too many pieces: index every K-th cluster instead
			f[slot].cltbl = 0;
			uint32_t bcs = (uint32_t)f[slot].obj.fs->csize * 512u;
			uint32_t ncl = (size + bcs - 1) / bcs;
			uint32_t k = (ncl + IDX - 1) / IDX;
			int ok = 1;
			for (uint32_t i = 0; i < IDX && i * k < ncl && ok; i++) {
				ok = f_lseek(&f[slot], (FSIZE_t)i * k * bcs + 1) == FR_OK;   // (+1: the cluster that holds that byte)
				idx_cl[t][i] = f[slot].clust;
			}
			if (ok) idx_k[t] = k;
			f_lseek(&f[slot], 0);
			printf_("disk %d: in many pieces, indexed every %u clusters\n", slot, (unsigned)k);
		}
	}
	open_[slot] = 1;
	ro_[slot] = ro;
	IMG_SIZE = size;
	IMG_MOUNT = (uint32_t)slot | (ro ? 0x100u : 0);
	printf_("disk %d: %s, %u KB%s\n", slot, path, (unsigned)(size >> 10), ro ? " (read only)" : "");
	return 1;
}

// to block lba of a slot's image: from the nearest index entry before it
// when the image has an index (FatFs then walks on from there)
static int seek_blk(int slot, uint32_t lba)
{
	FIL *fp = &f[slot];
	int t = slot == D_HD20 ? 2 : slot;
	FSIZE_t ofs = (FSIZE_t)lba * 512u;
	if (slot <= 1 || slot == D_HD20) {
		uint32_t k = idx_k[t];
		if (k && ofs > 0 && ofs <= fp->obj.objsize) {
			uint32_t bcs = (uint32_t)fp->obj.fs->csize * 512u;
			uint32_t i = (uint32_t)((ofs - 1) / bcs) / k;
			FSIZE_t at = (FSIZE_t)i * k * bcs + 1;
			uint32_t cur = (uint32_t)((fp->fptr - 1) / bcs);
			// (from where the file is, if that is nearer: sequential reads)
			if (!(fp->fptr > 0 && (ofs - 1) / bcs >= cur && cur >= i * k)) {
				fp->fptr = at;
				fp->clust = idx_cl[t][i];
			}
		}
	}
	return f_lseek(fp, ofs) == FR_OK;
}

static void serve_read(int slot)
{
	BLK_SEL = (uint32_t)slot;
	uint32_t lba = BLK_LBA;
	UINT n = 0;
	if (!open_[slot] || !seek_blk(slot, lba) || f_read(&f[slot], blk, 512, &n) != FR_OK) n = 0;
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
	if (open_[slot] && !ro_[slot] && seek_blk(slot, lba)) {
		// (a whole, aligned block goes straight to the card: nothing else
		// of the file changes, so there is nothing to sync)
		f_write(&f[slot], blk, 512, &n);
	}
}

// 0.7.4: how hard the hard disks work, for the menu (blocks and the
// firmware's time serving them, over the last whole second)
#define CLK_HZ 31334400u          // the firmware CPU runs on clk_sys
static uint32_t st_t0, st_blk, st_cyc, st_kbs, st_busy, st_total;
static inline uint32_t cycles(void) { uint32_t c; __asm__ volatile ("rdcycle %0" : "=r"(c)); return c; }

void disk_poll(void)
{
	uint32_t now = millis();
	if (now - st_t0 >= 1000) {
		st_kbs = st_blk / 2;
		st_busy = st_cyc / (CLK_HZ / 100);
		if (st_busy > 100) st_busy = 100;
		st_blk = st_cyc = 0; st_t0 = now;
	}
	uint32_t r = BLK_REQ;
	if (!r) return;
	for (int s = 0; s < D_SLOTS; s++) {
		if (!(r & (0x101u << s))) continue;
		uint32_t c0 = cycles();
		if (r & (1u << s)) serve_read(s);
		else serve_write(s);
		if (s != D_FD1 && s != D_FD2) { st_blk++; st_total++; st_cyc += cycles() - c0; }
	}
}

int disk_stats(uint32_t *kbs, uint32_t *busy, uint32_t *total_mb)
{
	*kbs = st_kbs; *busy = st_busy; *total_mb = st_total >> 11;
	return st_total != 0;
}

int disk_busy(void) { return (DISK_STAT >> 6) & 3; }
