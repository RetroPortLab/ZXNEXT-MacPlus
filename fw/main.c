// NEXTMacPlus control firmware: loads the Mac's ROM from the SD card into
// the SRAM (or, with 4 MB of RAM, into the configuration flash: flash.c),
// starts the Mac, serves its floppy, SCSI and HD20 disk images
// (disks.c), and runs the OSD menu.  (NEXTMegaCD's firmware, made over for
// the Mac: its menu, settings file and file list are the same.)
//
// GPL-3.0
#include "lib.h"
#include "hw.h"
#include "osd.h"
#include "icons.h"
#include "input.h"
#include "fatfs/ff.h"
#include "disks.h"
#include "flash.h"
#include "rtc.h"

#define VERSION "NEXTMacPlus 0.7.10"
#define MACHINE "Mac Plus"

// SRAM (word addresses: rtl/sdram_map.vh)
#define ROM_BASE    0x150000u
#define ROM_SLOT(n) (ROM_BASE + (uint32_t)(n) * 0x40000u)

// Drives: 0: and 1: are the first FAT32 or exFAT partition of SD0 (the card the
// Next boots from) and SD1; 2: and 3: are SD0's partitions 2 and 3, 4: and 5:
// SD1's (AmigaNext's layout, two partitions a card fewer: each drive costs
// 848 bytes of the control CPU's 56 KB).
PARTITION VolToPart[FF_VOLUMES] = { {0,0}, {1,0}, {0,2}, {0,3}, {1,2}, {1,3} };
static FATFS fs[FF_VOLUMES];
static int sd_mounted;
static int card_ok[FF_VOLUMES];   // per drive: mounted
static int home_card;            // the card with /macplus: the default drive

// ------------------------------------------------------------ settings
enum { MODEL_PLUS, MODEL_SE, MODEL_512K, MODEL_128K, MODEL_512KE, MODELS };
static const char *const model_names[MODELS] = { "Mac Plus", "Mac SE", "Mac 512K", "Mac 128K", "Mac 512Ke" };
static const char *const model_cfg[MODELS] = { "plus", "se", "512k", "128k", "512ke" };
// the ROM each model starts from (MiSTer's names, in /macplus) and the slot it goes to
static const uint8_t model_rom[MODELS] = { 0, 1, 2, 2, 0 };
static const uint32_t rom_size[3] = { 0x20000, 0x40000, 0x10000 };

static char disk_path[D_SLOTS][PATH_LEN];
static uint8_t model;
static uint8_t turbo;            // 16 MHz
static uint8_t fdwrite;          // floppy writes allowed
static uint8_t mspeed;           // the core's mouse speed index (MacPlus.sv's OSD order)
static uint8_t joymouse = 1;     // a joystick moves the mouse
static uint8_t tint;             // 0 white, 1 amber, 2 green, 3 paper
static uint8_t scanlines;
static uint8_t hdmi720 = 1;
static uint8_t vga_mode;         // VGA connector: 0 as the Next is set up, 1 31 kHz, 2 15 kHz RGB
static int8_t  next_rgb = -1;    // the Next's config.ini: 1 scandoubler=0 (RGB), 0 VGA, -1 not found
static uint8_t deflicker = 1;    // 15 kHz: lines mixed in pairs
static uint8_t hdmi_audio = 1;
static uint8_t autoload = 1;
static uint8_t mem4;             // 4 MB (Plus, SE, 512Ke): the ROM from the flash

static int running;
static char status_msg[34];

// MacPlus.sv's mouse speeds: index -> host counts per Mac pixel
static const uint8_t mouse_div_of[16] = { 8, 1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15, 16 };

static const char *cfg_name(void) { return "/macplus/nextmacplus.cfg"; }
static int atoi_(const char *v) { int n = 0; while (*v >= '0' && *v <= '9') n = n * 10 + *v++ - '0'; return n; }
static const char *const slot_key[D_SLOTS] = { "scsi6", "scsi5", "floppy1", "floppy2", "", "hd20" };

static const struct { const char *key; uint8_t *v; uint8_t max; } cfg_num[] = {
	{ "turbo", &turbo, 1 }, { "floppy_write", &fdwrite, 1 }, { "mouse_speed", &mspeed, 15 }, { "joystick_mouse", &joymouse, 1 },
	{ "tint", &tint, 3 }, { "scanlines", &scanlines, 3 }, { "hdmi_audio", &hdmi_audio, 1 }, { "autoload", &autoload, 1 },
	{ "memory_4mb", &mem4, 1 }, { "deflicker", &deflicker, 1 },
};
#define CFG_NUMS (sizeof(cfg_num) / sizeof(cfg_num[0]))

static void cfg_save(void)
{
	FIL fl; UINT n; char *line = (char *)scratch;
	if (f_open(&fl, cfg_name(), FA_WRITE | FA_CREATE_ALWAYS) != FR_OK) return;
	snprintf_(line, sizeof(scratch), "model=%s\nhdmi_video=%s\nvga=%s\n", model_cfg[model], hdmi720 ? "720p" : "480p",
	          vga_mode == 1 ? "31k" : vga_mode == 2 ? "15k" : "auto");
	for (int s = 0; s < D_SLOTS; s++) if (slot_key[s][0]) {
		int l = strlen(line); snprintf_(line + l, sizeof(scratch) - l, "%s=%s\n", slot_key[s], disk_path[s]);
	}
	for (unsigned i = 0; i < CFG_NUMS; i++) { int l = strlen(line); snprintf_(line + l, sizeof(scratch) - l, "%s=%u\n", cfg_num[i].key, *cfg_num[i].v); }
	f_write(&fl, line, strlen(line), &n);
	f_close(&fl);
}

// The Next's own video setting (NextZXOS keeps it): scandoubler=0 is 15 kHz
// RGB for SCART, 1 is 31 kHz VGA (NEXTMegaCD's)
static __attribute__((noinline)) void next_cfg_load(void)
{
	FIL f; UINT n;
	if (f_open(&f, "0:/machines/next/config.ini", FA_READ) != FR_OK &&
	    f_open(&f, "1:/machines/next/config.ini", FA_READ) != FR_OK) return;
	char *data = (char *)scratch;
	f_read(&f, data, sizeof(scratch) - 1, &n);
	data[n] = 0;
	f_close(&f);
	for (char *l = data; *l; ) {
		char *e = strchr(l, '\n'); if (e) *e = 0;
		char *c = strchr(l, ';'); if (c) *c = 0;
		while (*l == ' ' || *l == '\t') l++;
		if (!memcmp(l, "scandoubler", 11)) {
			char *v = strchr(l, '=');
			if (v) { v++; while (*v == ' ') v++; next_rgb = *v == '0'; }
		}
		if (!e) break;
		l = e + 1;
	}
}

static __attribute__((noinline)) void cfg_load(void)
{
	FIL fl; UINT n;
	if (f_open(&fl, cfg_name(), FA_READ) != FR_OK) return;
	char *data = (char *)scratch;
	f_read(&fl, data, sizeof(scratch) - 1, &n);
	data[n] = 0;
	f_close(&fl);
	for (char *l = data; *l; ) {
		char *e = strchr(l, '\n'); if (e) *e = 0;
		char *r = strchr(l, '\r'); if (r) *r = 0;
		char *v = strchr(l, '=');
		if (v) {
			*v++ = 0;
			if (!strcmp(l, "model")) { for (int i = 0; i < MODELS; i++) if (!strcmp(v, model_cfg[i])) model = i; }
			else if (!strcmp(l, "hdmi_video")) hdmi720 = !strcmp(v, "720p");
			else if (!strcmp(l, "vga")) vga_mode = !strcmp(v, "31k") ? 1 : !strcmp(v, "15k") ? 2 : 0;
			else {
				for (int s = 0; s < D_SLOTS; s++) if (slot_key[s][0] && !strcmp(l, slot_key[s])) strlcpy_(disk_path[s], v, PATH_LEN);
				for (unsigned i = 0; i < CFG_NUMS; i++) if (!strcmp(l, cfg_num[i].key)) { int x = atoi_(v); *cfg_num[i].v = x > cfg_num[i].max ? cfg_num[i].max : x; }
			}
		}
		if (!e) break;
		l = e + 1;
	}
}

// ------------------------------------------------------------ core control
static uint32_t cfg_shadow;

// 15 kHz RGB on the VGA connector (HDMI then 480p, without the menu)
static int vga_rgb(void) { return vga_mode == 2 || (vga_mode == 0 && next_rgb == 1); }

static void set_video(void)
{
	VIDEO = (scanlines & 3) | ((uint32_t)(tint & 3) << 2) | ((uint32_t)(deflicker & 1) << 4) | ((uint32_t)hdmi720 << 14);
	MISC  = (hdmi_audio ? 0 : MISC_DVI) | (vga_rgb() ? MISC_RGB15K : 0);
	input_joymouse(joymouse, mouse_div_of[mspeed & 15]);
}

static void core_write(void)
{
	uint32_t c = cfg_shadow & (CC_RUN | CC_DOWNLOAD | CC_MEM4);
	c |= CC_MODEL(model) | CC_MOUSE(mspeed & 15);
	if (turbo)   c |= CC_TURBO;
	if (fdwrite) c |= CC_FDWRITE;
	cfg_shadow = c;
	CORE_CFG = c;
}

// ------------------------------------------------------------ the ROM
static int can_4mb(void) { return model == MODEL_PLUS || model == MODEL_SE || model == MODEL_512KE; }
static void menu_open(void);
static void draw_footer(const char *text, int warn);
static void flash_progress(const char *t)
{
	if (!osd_visible()) menu_open();
	draw_footer(t, 0);
	osd_update();
}

// the ROM into the SRAM (CC_DOWNLOAD set), or with 4 MB into the flash; with
// 4 MB and the flash not usable, the Mac starts with 1 MB and the menu says why
static int rom_load(void)
{
	FIL fl; UINT n;
	int slot = model_rom[model];
	char name[24];
	snprintf_(name, sizeof(name), "/macplus/boot%d.rom", slot);
	if (f_open(&fl, name, FA_READ) != FR_OK) { snprintf_(status_msg, sizeof(status_msg), "Put boot%d.rom in /macplus", slot); return 0; }
	uint32_t want = rom_size[slot], a = 0;
	cfg_shadow &= ~CC_MEM4;
	flash_play_off();
	if (mem4 && can_4mb()) {
		const char *why;
		if (f_size(&fl) < want) { f_close(&fl); snprintf_(status_msg, sizeof(status_msg), "boot%d.rom is too short", slot); return 0; }
		if (flash_rom(&fl, slot, want, &why, flash_progress)) {
			f_close(&fl);
			cfg_shadow |= CC_MEM4;
			printf_("rom: boot%d.rom from the flash, 4 MB\n", slot);
			return 1;
		}
		printf_("rom: %s\n", why);
		strlcpy_(status_msg, why, sizeof(status_msg));
		mem4 = 0;                       // (the menu shows 1 MB, and why)
		f_lseek(&fl, 0);
		flash_play_off();
	}
	DL_ADDR = ROM_SLOT(slot);
	while (a < want) {
		if (f_read(&fl, scratch, 2048, &n) != FR_OK || !n) break;
		if (n & 1) scratch[n++] = 0xFF;
		for (UINT i = 0; i < n && a + i < want; i += 2) DL_DATA = ((uint32_t)scratch[i] << 8) | scratch[i + 1];
		a += n;
	}
	f_close(&fl);
	while (DL_BUSY & 1) ;
	if (a < want) { snprintf_(status_msg, sizeof(status_msg), "boot%d.rom is too short", slot); return 0; }
	printf_("rom: boot%d.rom, %u KB\n", slot, (unsigned)(want >> 10));
	return 1;
}

// ------------------------------------------------------------ disks
static const char *basename_(const char *p) { const char *s = strrchr(p, '/'); return s ? s + 1 : p; }

static void draw_footer(const char *text, int warn);
static int menu_sel_of_slot(int slot);
static int mount(int slot, const char *path)
{
	const char *why = 0;
	if (!disk_mount(slot, path, &why)) { strlcpy_(status_msg, why, sizeof(status_msg)); return 0; }
	// a floppy image is read whole into the SRAM by the core: serve it now
	if (slot == D_FD1 || slot == D_FD2) {
		uint32_t t = millis();
		while (!disk_busy() && millis() - t < 200) disk_poll();
		while (disk_busy() && millis() - t < 20000) disk_poll();
	}
	return 1;
}

static void unmount(int slot) { disk_unmount(slot); disk_path[slot][0] = 0; }

// hold the Mac, load its ROM, then let it run with the disks in
static int mac_start(void)
{
	status_msg[0] = 0;
	running = 0;
	cfg_shadow = (cfg_shadow & ~CC_RUN) | CC_DOWNLOAD;
	core_write();
	int ok = rom_load();
	cfg_shadow &= ~CC_DOWNLOAD;
	core_write();
	if (!ok) return 0;
	// the disks: SCSI and HD20 first, then the floppies (the 128K and 512K
	// have no SCSI; their ROM never asks)
	for (int s = 0; s < D_SLOTS; s++) {
		if (!disk_path[s][0]) { if (disk_mounted(s)) disk_unmount(s); continue; }
		if (!mount(s, disk_path[s])) disk_path[s][0] = 0;
	}
	delay_ms(2);
	cfg_shadow |= CC_RUN;
	core_write();
	running = 1;
	return 1;
}

static void mac_reset(void)
{
	if (!running) { mac_start(); return; }
	cfg_shadow &= ~CC_RUN;
	core_write();
	delay_ms(20);
	cfg_shadow |= CC_RUN;
	core_write();
}

// ------------------------------------------------------------ file list
// (NEXTMegaCD's: only the lines on the screen are held, a window of WIN
// entries in the scratch buffer, so a folder can hold any number of files)
#define WIN  13
#define SLOT 130
#define SLOTP(i) ((char *)scratch + (i) * SLOT)
#define WKEY  SLOTP(WIN)
#define WCAND SLOTP(WIN + 1)
#define FNAME(n) (SLOTP((n) - menu_top) + 1)
#define ISDIR(n) (SLOTP((n) - menu_top)[0] < 2)
#define ISEJECT(n) (SLOTP((n) - menu_top)[0] == 0 && !strcmp(FNAME(n), "\x01"))
static int menu_mode, menu_sel, menu_top;
static int file_count, wn, wrank;
static uint8_t wmode, wkeyed;
static char cur_dir[128] = "/macplus";
static int pick_slot;             // the drive the file list is choosing for

static char *mk_entry(char *e, int cls, const char *name) { e[0] = cls; strlcpy_(e + 1, name, SLOT - 1); return e; }
static int ecmp(const char *a, const char *b) { return a[0] != b[0] ? a[0] - b[0] : strcasecmp(a + 1, b + 1); }

static void win_add(int cls, const char *name)
{
	char *c = mk_entry(WCAND, cls, name);
	int i;
	file_count++;
	if (wkeyed) {
		int d = ecmp(c, WKEY);
		if (wmode == 2 ? d >= 0 : wmode ? d < 0 : d <= 0) { if (wmode != 2) wrank++; return; }
	}
	if (wmode != 2) {
		for (i = wn; i > 0 && ecmp(c, SLOTP(i - 1)) < 0; i--) ;
		if (i >= WIN) return;
		if (wn < WIN) wn++;
		memmove(SLOTP(i + 1), SLOTP(i), (wn - 1 - i) * SLOT);
	}
	else {
		for (i = 0; i < wn && ecmp(c, SLOTP(i)) > 0; i++) ;
		if (wn < WIN) { memmove(SLOTP(i + 1), SLOTP(i), (wn - i) * SLOT); wn++; }
		else { if (!i) return; i--; memmove(SLOTP(0), SLOTP(1), i * SLOT); }
	}
	memcpy(SLOTP(i), c, SLOT);
}

static int at_root(const char *p)
{
	if (p[0] && p[1] == ':') p += 2;
	return !p[0] || !strcmp(p, "/");
}
static int is_card_name(const char *n) { return n[0] >= '0' && n[0] < '0' + FF_VOLUMES && n[1] == ':' && !n[2]; }
// "SD card 0", or "SD0 part 2" for a card's further partitions
static const char *drive_name(const char *n)
{
	static char b[16];
	int v = n[0] - '0';
	if (v < 2) snprintf_(b, sizeof(b), "SD card %d", v);
	else snprintf_(b, sizeof(b), "SD%d part %d", VolToPart[v].pd, VolToPart[v].pt);
	return b;
}

static int ext_ok(const char *name)
{
	const char *e = strrchr(name, '.');
	if (!e) return 0;
	if (pick_slot == D_FD1 || pick_slot == D_FD2) return !strcasecmp(e, ".dsk");
	return !strcasecmp(e, ".img") || !strcasecmp(e, ".vhd") || !strcasecmp(e, ".hda") || !strcasecmp(e, ".hdv");
}

static void win_load(const char *key, int mode)
{
	DIR d; FILINFO fi;
	wkeyed = key != 0; wmode = mode;
	if (key) memmove(WKEY, key, SLOT);
	file_count = wn = wrank = 0;
	if (disk_mounted(pick_slot)) win_add(0, "\x01");          // "Eject": sorts first
	if (!at_root(cur_dir)) win_add(0, "..");
	else {
		// at a drive's root: the other drives (cards and their further partitions)
		int here = (cur_dir[0] && cur_dir[1] == ':') ? cur_dir[0] - '0' : home_card;
		for (int v = 0; v < FF_VOLUMES; v++)
			if (card_ok[v] && v != here) { char dn[3] = { '0' + v, ':', 0 }; win_add(0, dn); }
	}
	if (f_opendir(&d, cur_dir[0] ? cur_dir : "/") != FR_OK) return;
	while (f_readdir(&d, &fi) == FR_OK && fi.fname[0]) {
		if (fi.fattrib & (AM_HID | AM_SYS)) continue;
		int dir = (fi.fattrib & AM_DIR) != 0;
		if (!dir && !ext_ok(fi.fname)) continue;
		win_add(dir ? 1 : 2, fi.fname);
	}
	f_closedir(&d);
}

static void win_start(const char *name)
{
	if (name) {
		win_load(mk_entry(WKEY, 2, name), 1);
		menu_top = wrank;
		if (wn) { menu_sel = menu_top; return; }
	}
	win_load(0, 0);
	menu_sel = menu_top = 0;
}

// ------------------------------------------------------------ menu
enum { M_MAIN, M_FILES, M_MACH, M_INPUT, M_VIDEO };
enum { MI_FD1, MI_FD2, MI_SCSI6, MI_SCSI5, MI_HD20, MI_RESET, MI_MACH, MI_INPUT, MI_VIDEO, MI_AUTO, MI_EXIT, MAIN_ITEMS };
enum { VI_TINT, VI_HDMI, VI_SCAN, VI_AUDIO, VI_VGA, VI_DEFL, VI_BACK, VIDEO_ITEMS };
enum { HI_MODEL, HI_SPEED, HI_FDWRITE, HI_MEM, HI_BACK, MACH_ITEMS };
enum { II_MSPEED, II_JOY, II_BACK, INPUT_ITEMS };
static const uint8_t item_slot[5] = { D_FD1, D_FD2, D_SCSI6, D_SCSI5, D_HD20 };

static int scroll_t, scroll_on;
static const char *scrolled(const char *s, int room)
{
	int max = (int)strlen(s) - room;
	if (max <= 0) return s;
	scroll_on = 1;
	if (scroll_t > max + 10) scroll_t = 0;
	int pos = scroll_t < 5 ? 0 : scroll_t - 5;
	return s + (pos > max ? max : pos);
}

static void draw_title(const char *page)
{
	char line[40];
	const char *m = model_names[model];
	snprintf_(line, sizeof(line), " %s", page ? page : VERSION);
	int n = strlen(line), at = OSD_COLS - (int)strlen(m) - 1;
	if (n < at) { while (n < at) line[n++] = ' '; line[n] = 0; strlcat_(line, m, sizeof(line)); }
	osd_print(0, line, 0);
	osd_style(0, ST_TITLE);
}

static void draw_footer(const char *text, int warn)
{
	char line[40];
	snprintf_(line, sizeof(line), " %s", text);
	osd_print(15, line, 0);
	osd_style(15, warn ? ST_WARN : ST_FOOT);
}

static const char *const scan_names[4] = { "off", "light (25%)", "medium (50%)", "dark (75%)" };
static const char *const tint_names[4] = { "white", "amber", "green", "paper" };
static const char *const item_names[5] = { "Floppy 1", "Floppy 2", "SCSI disk 6", "SCSI disk 5", "HD20" };

static int has_scsi(void) { return model == MODEL_PLUS || model == MODEL_SE; }

static void draw_menu(void)
{
	char v[40];
	osd_clear();
	scroll_on = 0;
	if (menu_mode == M_MAIN) {
		draw_title(0);
		for (int i = 0; i < MAIN_ITEMS; i++) {
			int sel = i == menu_sel, l = 1 + i;
			switch (i) {
			case MI_FD1: case MI_FD2: case MI_SCSI6: case MI_SCSI5: case MI_HD20: {
				int s = item_slot[i];
				const char *g = disk_mounted(s) ? basename_(disk_path[s]) : "empty";
				osd_item(l, i < MI_SCSI6 ? IC_FLOPPY : IC_HDD, item_names[i], sel ? scrolled(g, 18) : g, sel, 0);
				if ((i == MI_SCSI6 || i == MI_SCSI5) && !has_scsi()) osd_style(l, ST_DIM);
				break; }
			case MI_RESET: osd_item(l, IC_RESET, "Reset the Mac", 0, sel, 0); break;
			case MI_MACH:  osd_item(l, IC_MACHINE, "Machine", model_names[model], sel, 0); break;
			case MI_INPUT: osd_item(l, IC_JOYSTICK, "Mouse and joystick", 0, sel, 0); break;
			case MI_VIDEO: osd_item(l, IC_VIDEO, "Picture and sound", 0, sel, 0); break;
			case MI_AUTO:  osd_item(l, IC_FLOPPY, "Disks at start", autoload ? "the last ones" : "none", sel, 1); break;
			case MI_EXIT:  osd_item(l, IC_EXIT, "Exit menu", 0, sel, 0); break;
			}
		}
		osd_rule(1 + MI_HD20); osd_rule(1 + MI_INPUT); osd_rule(1 + MI_AUTO);
		if (!sd_mounted) draw_footer("No SD card (FAT32 or exFAT)", 1);
		else if (status_msg[0]) draw_footer(status_msg, 1);
		else if (disk_busy()) draw_footer("Reading the floppy...", 0);
		else if (menu_sel == MI_AUTO) draw_footer("\x1e \x1f change   Esc close", 0);
		else if (menu_sel <= MI_HD20 && disk_mounted(item_slot[menu_sel])) draw_footer("\x1e eject   Enter change disk", 0);
		else {
			// 0.7.4: the hard disks' work (the card's speed against the Mac's asking)
			uint32_t kbs, busy, mb;
			char t[34];
			if (disk_stats(&kbs, &busy, &mb)) { snprintf_(t, sizeof(t), "HD %u KB/s  card %u%%  %u MB", (unsigned)kbs, (unsigned)busy, (unsigned)mb); draw_footer(t, 0); }
			else draw_footer("Enter select   Esc close", 0);
		}
	}
	else if (menu_mode == M_MACH) {
		draw_title("Machine");
		osd_item(1 + HI_MODEL,   IC_MACHINE, "Model", model_names[model], menu_sel == HI_MODEL, 1);
		osd_item(1 + HI_SPEED,   IC_CPU, "CPU speed", turbo ? "16 MHz" : "8 MHz (real)", menu_sel == HI_SPEED, 1);
		osd_item(1 + HI_FDWRITE, IC_FLOPPY, "Floppy writes", fdwrite ? "allowed" : "off (protected)", menu_sel == HI_FDWRITE, 1);
		osd_item(1 + HI_MEM,     IC_RAM, "Memory", (mem4 && can_4mb()) ? "4 MB" : model == MODEL_128K ? "128 KB" : (model == MODEL_512K || model == MODEL_512KE) ? "512 KB" : "1 MB", menu_sel == HI_MEM, can_4mb());
		if (!can_4mb()) osd_style(1 + HI_MEM, ST_DIM);
		osd_item(1 + HI_BACK,    IC_EXIT, "Back", 0, menu_sel == HI_BACK, 0);
		osd_rule(1 + HI_MEM);
		if (status_msg[0]) draw_footer(status_msg, 1);
		else draw_footer(menu_sel == HI_MODEL || menu_sel == HI_MEM ? "Restarts the Mac" : menu_sel == HI_BACK ? "Enter select   Esc back" : "\x1e \x1f change   Esc back", 0);
	}
	else if (menu_mode == M_VIDEO) {
		int rgb = vga_rgb(), m720 = hdmi720 && !rgb;
		draw_title("Picture and sound");
		osd_item(1 + VI_TINT, IC_VIDEO, "Screen", tint_names[tint & 3], menu_sel == VI_TINT, 1);
		osd_item(1 + VI_HDMI, IC_VIDEO, "HDMI video", rgb ? "480p (VGA is 15 kHz)" : hdmi720 ? "720p (VGA off)" : "480p", menu_sel == VI_HDMI, !rgb);
		if (rgb) osd_style(1 + VI_HDMI, ST_DIM);
		osd_item(1 + VI_SCAN, IC_VIDEO, "Scanlines", m720 ? scan_names[scanlines & 3] : "(720p only)", menu_sel == VI_SCAN, m720);
		if (!m720) osd_style(1 + VI_SCAN, ST_DIM);
		osd_item(1 + VI_AUDIO, IC_AUDIO, "HDMI audio", hdmi_audio ? "on" : "off (DVI)", menu_sel == VI_AUDIO, 1);
		osd_item(1 + VI_VGA, IC_VIDEO, "VGA", vga_mode == 1 ? "31 kHz" : vga_mode == 2 ? "15 kHz RGB" : rgb ? "as Next: RGB" : "as Next: 31 kHz", menu_sel == VI_VGA, 1);
		osd_item(1 + VI_DEFL, IC_VIDEO, "Deflicker", rgb ? (deflicker ? "on" : "off") : "(15 kHz only)", menu_sel == VI_DEFL, rgb);
		if (!rgb) osd_style(1 + VI_DEFL, ST_DIM);
		osd_item(1 + VI_BACK, IC_EXIT, "Back", 0, menu_sel == VI_BACK, 0);
		osd_rule(1 + VI_DEFL);
		draw_footer(menu_sel == VI_BACK ? "Enter select   Esc back" : "\x1e \x1f change   Esc back", 0);
	}
	else if (menu_mode == M_INPUT) {
		draw_title("Mouse and joystick");
		snprintf_(v, sizeof(v), "%u%s", mouse_div_of[mspeed & 15], mspeed == 0 ? " (normal)" : "");
		osd_item(1 + II_MSPEED, IC_JOYSTICK, "Mouse slowness", v, menu_sel == II_MSPEED, 1);
		osd_item(1 + II_JOY,    IC_JOYSTICK, "Joystick as mouse", joymouse ? "on" : "off", menu_sel == II_JOY, 1);
		osd_item(1 + II_BACK,   IC_EXIT, "Back", 0, menu_sel == II_BACK, 0);
		osd_rule(1 + II_JOY);
		draw_footer(input_mouse_seen() ? "PS/2 mouse: found" : "PS/2 mouse: none found", 0);
	}
	else {
		char t[40];
		snprintf_(t, sizeof(t), "Choose: %s", item_names[menu_sel_of_slot(pick_slot)]);
		draw_title(t);
		for (int i = 0; i < 13; i++) {
			int n = menu_top + i;
			if (i >= wn) break;
			const char *ic = ISEJECT(n) ? IC_EJECT : ISDIR(n) ? (strcmp(FNAME(n), "..") ? IC_FOLDER : IC_PARENT) : (pick_slot == D_FD1 || pick_slot == D_FD2) ? IC_FLOPPY : IC_HDD;
			const char *nm = ISEJECT(n) ? "Eject the disk" : !strcmp(FNAME(n), "..") ? "Parent folder" :
			                 is_card_name(FNAME(n)) ? drive_name(FNAME(n)) : FNAME(n);
			if (n == menu_sel) {
				strlcpy_(v, scrolled(nm, 28), 29);
				nm = v;
			}
			osd_item(2 + i, ic, nm, 0, n == menu_sel, 0);
		}
		osd_scrollbar(2, 13, menu_top, 13, file_count);
		snprintf_(v, sizeof(v), " %s", cur_dir[0] ? cur_dir : "/");
		osd_print(1, v, 0);
		osd_style(1, ST_DIM);
		osd_rule(1);
		if (!file_count) osd_item(3, 0, "No disk images here", 0, 0, 0);
		draw_footer((pick_slot == D_FD1 || pick_slot == D_FD2) ? ".dsk: 400K or 800K floppies" : ".img .vhd .hda hard disks", 0);
	}
	osd_update();
}

static void menu_open(void)
{
	input_release_all();
	menu_mode = M_MAIN; menu_sel = 0;
	osd_show(1);
	draw_menu();
}

static void menu_close(void) { osd_show(0); }

static void open_files(int slot)
{
	pick_slot = slot;
	menu_mode = M_FILES;
	const char *p = disk_path[slot];
	if (p[0]) {
		strlcpy_(cur_dir, p, sizeof(cur_dir));
		char *s = strrchr(cur_dir, '/'); if (s) *s = 0; else cur_dir[0] = 0;
		DIR d; if (f_opendir(&d, cur_dir[0] ? cur_dir : "/") != FR_OK) strcpy(cur_dir, "/macplus"); else f_closedir(&d);
	}
	win_start(p[0] ? basename_(p) : 0);
}

static int menu_sel_of_slot(int slot)
{
	for (int i = 0; i < 5; i++) if (item_slot[i] == slot) return i;
	return 0;
}

static __attribute__((noinline)) void menu_key(int k)
{
	scroll_t = 0;
	if (menu_mode == M_MAIN) {
		switch (k) {
		case MK_UP:   menu_sel = (menu_sel + MAIN_ITEMS - 1) % MAIN_ITEMS; break;
		case MK_DOWN: menu_sel = (menu_sel + 1) % MAIN_ITEMS; break;
		case MK_ESC: case MK_BACK: menu_close(); return;
		case MK_LEFT: case MK_RIGHT: case MK_ENTER:
			switch (menu_sel) {
			case MI_FD1: case MI_FD2: case MI_SCSI6: case MI_SCSI5: case MI_HD20:
				if (k == MK_ENTER || k == MK_RIGHT) open_files(item_slot[menu_sel]);
				// left ejects the disk straight from here (the file list's
				// "Eject the disk" does the same)
				else if (disk_mounted(item_slot[menu_sel]) && !disk_busy()) { status_msg[0] = 0; unmount(item_slot[menu_sel]); cfg_save(); }
				break;
			case MI_RESET: if (k == MK_ENTER) { mac_reset(); menu_close(); return; } break;
			case MI_MACH:  if (k == MK_ENTER || k == MK_RIGHT) { menu_mode = M_MACH; menu_sel = 0; } break;
			case MI_INPUT: if (k == MK_ENTER || k == MK_RIGHT) { menu_mode = M_INPUT; menu_sel = 0; } break;
			case MI_VIDEO: if (k == MK_ENTER || k == MK_RIGHT) { menu_mode = M_VIDEO; menu_sel = 0; } break;
			case MI_AUTO:  autoload = !autoload; cfg_save(); break;
			case MI_EXIT:  if (k == MK_ENTER) { menu_close(); return; } break;
			}
			break;
		}
	}
	else if (menu_mode == M_MACH) {
		int d = k == MK_LEFT ? -1 : 1;
		switch (k) {
		case MK_UP:   menu_sel = (menu_sel + MACH_ITEMS - 1) % MACH_ITEMS; if (menu_sel == HI_MEM && !can_4mb()) menu_sel--; break;
		case MK_DOWN: menu_sel = (menu_sel + 1) % MACH_ITEMS; if (menu_sel == HI_MEM && !can_4mb()) menu_sel++; break;
		case MK_ESC: case MK_BACK: menu_mode = M_MAIN; menu_sel = MI_MACH; break;
		case MK_LEFT: case MK_RIGHT: case MK_ENTER:
			if (menu_sel == HI_MODEL) {
				model = (model + (d < 0 ? MODELS - 1 : 1)) % MODELS;
				cfg_save();
				draw_footer("Starting...", 0); osd_update();
				mac_start();
			}
			else if (menu_sel == HI_SPEED)   { turbo = !turbo; core_write(); cfg_save(); }
			else if (menu_sel == HI_FDWRITE) { fdwrite = !fdwrite; core_write(); cfg_save(); }
			else if (menu_sel == HI_MEM) {
				mem4 = !mem4;
				draw_footer("Starting...", 0); osd_update();
				mac_start();
				cfg_save();
			}
			else if (k == MK_ENTER) { menu_mode = M_MAIN; menu_sel = MI_MACH; }
			break;
		}
	}
	else if (menu_mode == M_VIDEO) {
		int d = k == MK_LEFT ? -1 : 1, rgb = vga_rgb();
		switch (k) {
		case MK_UP:   do menu_sel = (menu_sel + VIDEO_ITEMS - 1) % VIDEO_ITEMS;
		              while ((menu_sel == VI_HDMI && rgb) || (menu_sel == VI_SCAN && (rgb || !hdmi720)) || (menu_sel == VI_DEFL && !rgb)); break;
		case MK_DOWN: do menu_sel = (menu_sel + 1) % VIDEO_ITEMS;
		              while ((menu_sel == VI_HDMI && rgb) || (menu_sel == VI_SCAN && (rgb || !hdmi720)) || (menu_sel == VI_DEFL && !rgb)); break;
		case MK_ESC: case MK_BACK: menu_mode = M_MAIN; menu_sel = MI_VIDEO; break;
		case MK_LEFT: case MK_RIGHT: case MK_ENTER:
			switch (menu_sel) {
			case VI_TINT:  tint = (tint + d) & 3; break;
			case VI_HDMI:  if (!rgb) hdmi720 = !hdmi720; break;
			case VI_SCAN:  if (hdmi720 && !rgb) scanlines = (scanlines + d) & 3; break;
			case VI_AUDIO: hdmi_audio = !hdmi_audio; break;
			case VI_VGA:   vga_mode = (vga_mode + (d < 0 ? 2 : 1)) % 3; break;
			case VI_DEFL:  if (rgb) deflicker = !deflicker; break;
			case VI_BACK:  if (k == MK_ENTER) { menu_mode = M_MAIN; menu_sel = MI_VIDEO; } break;
			}
			set_video(); cfg_save();
			break;
		}
	}
	else if (menu_mode == M_INPUT) {
		switch (k) {
		case MK_UP:   menu_sel = (menu_sel + INPUT_ITEMS - 1) % INPUT_ITEMS; break;
		case MK_DOWN: menu_sel = (menu_sel + 1) % INPUT_ITEMS; break;
		case MK_ESC: case MK_BACK: menu_mode = M_MAIN; menu_sel = MI_INPUT; break;
		case MK_LEFT: case MK_RIGHT: case MK_ENTER:
			if (menu_sel == II_MSPEED) {
				// in order of slowness: the index of 1, 2, ... 16 (8 is index 0)
				int div = mouse_div_of[mspeed & 15] + (k == MK_LEFT ? -1 : 1);
				if (div < 1) div = 16; if (div > 16) div = 1;
				for (int i = 0; i < 16; i++) if (mouse_div_of[i] == div) mspeed = i;
				core_write(); set_video(); cfg_save();
			}
			else if (menu_sel == II_JOY) { joymouse = !joymouse; set_video(); cfg_save(); }
			else if (k == MK_ENTER) { menu_mode = M_MAIN; menu_sel = MI_INPUT; }
			break;
		}
	}
	else {
		switch (k) {
		case MK_UP:
			if (menu_sel <= 0) break;
			if (--menu_sel < menu_top) {
				int e = menu_top + wn - 1;
				win_load(SLOTP(wn - 1), 2); menu_top = e - wn;
				if (wn < WIN) { win_load(0, 0); menu_top = 0; }
			}
			break;
		case MK_DOWN:
			if (menu_sel >= file_count - 1) break;
			if (++menu_sel >= menu_top + wn) { win_load(SLOTP(0), 0); menu_top++; }
			break;
		case MK_LEFT:
			if (menu_top < WIN) win_start(0);
			else { win_load(SLOTP(0), 2); menu_top -= wn; menu_sel = menu_top; }
			break;
		case MK_RIGHT:
			if (menu_top + wn < file_count) { menu_top += wn; win_load(SLOTP(wn - 1), 0); menu_sel = menu_top; }
			else if (file_count) menu_sel = file_count - 1;
			break;
		case MK_ESC: case MK_BACK: menu_mode = M_MAIN; menu_sel = menu_sel_of_slot(pick_slot); break;
		case MK_ENTER:
			if (!file_count) break;
			if (ISEJECT(menu_sel)) {
				unmount(pick_slot); cfg_save();
				menu_mode = M_MAIN; menu_sel = menu_sel_of_slot(pick_slot);
			}
			else if (ISDIR(menu_sel)) {
				if (!strcmp(FNAME(menu_sel), "..")) { char *s = strrchr(cur_dir, '/'); if (s) *s = 0; }
				else if (is_card_name(FNAME(menu_sel))) strlcpy_(cur_dir, FNAME(menu_sel), sizeof(cur_dir));
				else { strlcat_(cur_dir, "/", sizeof(cur_dir)); strlcat_(cur_dir, FNAME(menu_sel), sizeof(cur_dir)); }
				win_start(0);
			}
			else {
				static char path[PATH_LEN];
				snprintf_(path, sizeof(path), "%s/%s", cur_dir, FNAME(menu_sel));
				draw_footer("Loading...", 0); osd_update();
				status_msg[0] = 0;
				int slot = pick_slot;
				menu_mode = M_MAIN; menu_sel = menu_sel_of_slot(slot);
				if (mount(slot, path)) {
					strlcpy_(disk_path[slot], path, PATH_LEN);
					cfg_save();
					menu_close();
					return;
				}
				disk_path[slot][0] = 0;
			}
			break;
		default:
			if (k > 0 && k < 0x100) { char l[2] = { (char)k, 0 }; win_start(l); }
			break;
		}
	}
	draw_menu();
}

// The menu with a joystick: directions move (repeating while held),
// fire 1 = Enter, fire 2 = back.  Either port.
static void joy_menu_poll(void)
{
	static uint32_t prev, t_next;
	uint32_t in = INPUTS, j = (in & 0x3F) | ((in >> 8) & 0x3F);
	uint32_t now = millis(), pressed = j & ~prev;
	if (pressed & 0x08) input_menu_push(MK_UP);
	if (pressed & 0x04) input_menu_push(MK_DOWN);
	if (pressed & 0x02) input_menu_push(MK_LEFT);
	if (pressed & 0x01) input_menu_push(MK_RIGHT);
	if (pressed & 0x10) input_menu_push(MK_ENTER);
	if (pressed & 0x20) input_menu_push(MK_ESC);
	if (pressed & 0x0F) t_next = now + 400;
	else if ((j & 0x0C) && (int32_t)(now - t_next) >= 0) {
		input_menu_push((j & 0x08) ? MK_UP : MK_DOWN);
		t_next = now + 80;
	}
	prev = j;
}

// ------------------------------------------------------------ main
static __attribute__((noinline)) void pick_home_card(void)
{
	FILINFO fi;
	int has0 = card_ok[0] && f_stat("0:/macplus", &fi) == FR_OK;
	int has1 = card_ok[1] && f_stat("1:/macplus", &fi) == FR_OK;
	home_card = (!has0 && has1) || (!card_ok[0] && card_ok[1]);
	f_chdrive(home_card ? "1:" : "0:");
}

int main(void)
{
	POST = 0x01;
	printf_("\n" VERSION "\n");
	CORE_CFG = 0;
	set_video();
	osd_show(0);
	input_init();

	for (int tries = 0; tries < 3 && !card_ok[0]; tries++) {
		card_ok[0] = f_mount(&fs[0], "0:", 1) == FR_OK;
		if (!card_ok[0]) delay_ms(200);
	}
	card_ok[1] = f_mount(&fs[1], "1:", 1) == FR_OK;
	// a card's further partitions (an exFAT one beside the Next's FAT32 one, say);
	// none on a card without a partition table
	for (int v = 2; v < FF_VOLUMES; v++) {
		int c = VolToPart[v].pd;
		if (!card_ok[c] || fs[c].volbase == 0) continue;
		char dn[3] = { '0' + v, ':', 0 };
		card_ok[v] = f_mount(&fs[v], dn, 1) == FR_OK;
		if (card_ok[v] && fs[v].volbase == fs[c].volbase) { f_unmount(dn); card_ok[v] = 0; }   // the card's first again
		if (card_ok[v]) printf_("sd: SD%d part %d mounted\n", c, VolToPart[v].pt);
	}
	sd_mounted = card_ok[0] | card_ok[1];
	pick_home_card();
	POST = sd_mounted ? 0x02 : 0x42;
	if (sd_mounted) { next_cfg_load(); cfg_load(); }
	if (!autoload) for (int s = 0; s < D_SLOTS; s++) disk_path[s][0] = 0;
	set_video();
	core_write();

	// the Mac's clock: from the Next's (else it starts at 1970)
	uint32_t now;
	if (rtc_read(&now)) { MAC_TIME = now; printf_("rtc: %u\n", now); }
	else printf_("rtc: none\n");

	int ok = sd_mounted && mac_start();
	if (!ok || status_msg[0]) menu_open();   // (and when 4 MB could not be had: the menu says why)

	uint32_t disk_seen = 0;
	for (;;) {
		input_poll();
		disk_poll();
		POST = 0x80 | ((millis() >> 9) & 0x3F);
		if (input_take_menu_toggle()) { if (osd_visible()) menu_close(); else menu_open(); }
		if (input_take_reset()) mac_reset();
		// the Mac ejected a floppy: forget it, as a real drive would
		uint32_t ds = (DISK_STAT >> 4) & 3;
		for (int i = 0; i < 2; i++) {
			int s = i ? D_FD2 : D_FD1;
			if ((disk_seen & (1u << i)) && !(ds & (1u << i)) && !disk_busy() && disk_mounted(s)) { unmount(s); cfg_save(); }
		}
		disk_seen = ds;
		if (osd_visible()) {
			joy_menu_poll();
			int k; while ((k = input_menu_key())) menu_key(k);
			static uint32_t scroll_next;
			static uint32_t stats_next;
			if (menu_mode == M_MAIN && (int32_t)(millis() - stats_next) >= 0) { stats_next = millis() + 1000; draw_menu(); }
			if (scroll_on && osd_visible() && (int32_t)(millis() - scroll_next) >= 0) {
				scroll_next = millis() + 220;
				scroll_t++;
				draw_menu();
			}
		}
	}
}
