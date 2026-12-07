// NEXTMacPlus input: the PS/2 keyboard and mouse, the Next's own keyboard,
// a joystick as the mouse, and the Next's buttons.
//
// The Mac core takes keys as MiSTer gives them (hps_io's ps2_key: a PS/2
// set 2 code, E0 or not, pressed or released) and turns them into Mac
// keyboard codes itself (rtl/ps2_kbd.sv): Alt is Command, the Windows key
// Option.  So a PS/2 keyboard's codes go straight through, and the Next's
// own keyboard is first made into PS/2 codes here.  The mouse likewise takes
// a PS/2 mouse's 3-byte packets (hps_io's ps2_mouse).
//
// GPL-3.0
#include "lib.h"
#include "hw.h"
#include "input.h"
#include "osd.h"
#include "flash.h"

// ------------------------------------------------------------ keys to the Mac
// which keys the Mac has been told are down (a bit per code, E0 codes in the
// upper half), so they can all be let go when the menu opens
static uint8_t mac_down[64];

static void mac_key(uint16_t k, int down)      // k: code | 0x100 for E0
{
	uint8_t bit = 1u << (k & 7), *b = &mac_down[(k >> 3) & 63];
	if (down) { if (*b & bit) return; *b |= bit; }
	else      { if (!(*b & bit)) return; *b &= ~bit; }
	MAC_KEY = (down ? 0x200u : 0) | (k & 0x1FF);
}

void input_release_all(void)
{
	for (int k = 0; k < 512; k++) if (mac_down[k >> 3] & (1u << (k & 7))) mac_key(k, 0);
}

// ------------------------------------------------------------ menu key queue
static uint16_t mq[16];
static uint8_t mq_r, mq_w;

static void menu_push(uint16_t k) { uint8_t n = (mq_w + 1) & 15; if (n != mq_r) { mq[mq_w] = k; mq_w = n; } }
void input_menu_push(int k) { menu_push((uint16_t)k); }
int input_menu_key(void) { if (mq_r == mq_w) return 0; int k = mq[mq_r]; mq_r = (mq_r + 1) & 15; return k; }

static int hotkey_menu;
static int hotkey_reset;
int input_take_menu_toggle(void) { int r = hotkey_menu; hotkey_menu = 0; return r; }
int input_take_reset(void)       { int r = hotkey_reset; hotkey_reset = 0; return r; }

// PS/2 set 2 code -> a character, for jumping in the file list
static char key_chr(uint8_t c)
{
	static const uint8_t codes[36] = {
		0x1C,0x32,0x21,0x23,0x24,0x2B,0x34,0x33,0x43,0x3B,0x42,0x4B,0x3A,0x31,0x44,0x4D,0x15,0x2D,
		0x1B,0x2C,0x3C,0x2A,0x1D,0x22,0x35,0x1A,0x45,0x16,0x1E,0x26,0x25,0x2E,0x36,0x3D,0x3E,0x46 };
	for (int i = 0; i < 36; i++) if (codes[i] == c) return i < 26 ? 'a' + i : '0' + i - 26;
	return 0;
}

// a key, from either keyboard: to the menu while it is open, else the Mac
static void key_event(uint16_t k, int down)
{
	if (osd_visible()) {
		if (!down) return;
		switch (k) {
		case 0x175: menu_push(MK_UP); break;
		case 0x172: menu_push(MK_DOWN); break;
		case 0x16B: menu_push(MK_LEFT); break;
		case 0x174: menu_push(MK_RIGHT); break;
		case 0x05A: case 0x15A: case 0x029: menu_push(MK_ENTER); break;
		case 0x076: menu_push(MK_ESC); break;
		case 0x066: menu_push(MK_BACK); break;
		default: if (k < 0x100) { char c = key_chr((uint8_t)k); if (c) menu_push((uint8_t)c); } break;
		}
		return;
	}
	mac_key(k, down);
}

// ------------------------------------------------------------ PS/2 devices
// The Next's PS/2 socket has two channels: the main pins (channel 0) and
// pins 2/6 (channel 1, the other half of a splitter cable).  A mouse can be
// on either, so each channel is identified at start-up (reset: a mouse
// answers AA 00, a keyboard AA) and again whenever a device is plugged in.
// (AmigaNext's.)
enum { DEV_NONE, DEV_KBD, DEV_MOUSE };
static uint8_t ps2_role[2] = { DEV_KBD, DEV_NONE };
int input_mouse_seen(void) { return ps2_role[0] == DEV_MOUSE || ps2_role[1] == DEV_MOUSE; }

static uint32_t ps2_fifo(int ch) { return ch ? PS2_MOUSE : PS2_KBD; }
static void ps2_flush(int ch) { while (ps2_fifo(ch) & 0x100) ; }

static int ps2_recv(int ch, uint32_t ms)
{
	uint32_t t = millis(), v;
	do { if ((v = ps2_fifo(ch)) & 0x100) return v & 0xFF; } while (millis() - t < ms);
	return -1;
}

// host -> device byte, bit-banged on the open-drain lines of one channel
static int ps2_send(int ch, uint8_t v)
{
	const uint32_t CLK = 1u << ch, DAT = 4u << ch;
	uint32_t t;
	PS2_LINES = CLK;                      // clock low: inhibit the device
	delay_ms(1);
	PS2_LINES = CLK | DAT;                // start bit
	PS2_LINES = DAT;                      // release clock: the device clocks the bits in
	int par = 1;
	for (int i = 0; i < 10; i++) {
		int bit = (i < 8) ? (v >> i) & 1 : (i == 8) ? par : 1;
		if (i < 8) par ^= bit;
		t = millis();
		while (PS2_LINES & CLK) if (millis() - t > 30) goto fail;     // clock low
		PS2_LINES = bit ? 0 : DAT;
		t = millis();
		while (!(PS2_LINES & CLK)) if (millis() - t > 30) goto fail;  // clock high
	}
	PS2_LINES = 0;
	t = millis();
	while (PS2_LINES & DAT) if (millis() - t > 30) goto fail;         // ack: device pulls data low
	t = millis();
	while ((PS2_LINES & (CLK | DAT)) != (CLK | DAT)) if (millis() - t > 30) break;
	return 1;
fail:
	PS2_LINES = 0;
	return 0;
}

static int ps2_cmd(int ch, uint8_t v)
{
	for (int tries = 0; tries < 2; tries++) {
		ps2_flush(ch);
		if (!ps2_send(ch, v)) return 0;
		int r;
		uint32_t t = millis();
		while ((r = ps2_recv(ch, 30)) >= 0 && millis() - t < 60) {
			if (r == 0xFA) return 1;
			if (r == 0xFE) break;
		}
	}
	return 0;
}

static int mpkt_n;
static uint8_t mpkt[3];
static uint32_t mpkt_t;

static void mouse_enable(int ch)
{
	ps2_role[ch] = DEV_MOUSE;
	mpkt_n = 0;
	ps2_cmd(ch, 0xF6);                    // defaults: 100 samples/s, 3-byte packets
	ps2_cmd(ch, 0xF4);                    // start streaming
	printf_("ps2: mouse on channel %d\n", ch);
}

static void ps2_probe(int ch)
{
	if (!ps2_cmd(ch, 0xFF)) {
		if (ch == 1) ps2_role[ch] = DEV_NONE;
		return;
	}
	int r = -1;
	uint32_t t = millis();
	while (millis() - t < 1500 && (r = ps2_recv(ch, 50)) != 0xAA) ;
	if (r != 0xAA) return;
	if (ps2_recv(ch, 60) == 0x00) mouse_enable(ch);
	else ps2_role[ch] = DEV_KBD;
}

// a whole packet goes to the Mac as it came (the core reads it as MiSTer's)
static void ps2_mouse_byte(uint8_t b)
{
	uint32_t now = millis();
	if (mpkt_n && now - mpkt_t > 30) mpkt_n = 0;
	mpkt_t = now;
	if (mpkt_n == 0 && !(b & 0x08)) return;
	mpkt[mpkt_n++] = b;
	if (mpkt_n < 3) return;
	mpkt_n = 0;
	if (mpkt[0] & 0xC0) return;                   // overflow: drop
	if (osd_visible()) return;
	MAC_MOUSE = ((uint32_t)mpkt[2] << 16) | ((uint32_t)mpkt[1] << 8) | mpkt[0];
}

static int ps2_e0, ps2_f0, ps2_skip;

static void ps2_kbd_byte(uint8_t b)
{
	if (ps2_skip) { ps2_skip--; return; }
	if (b == 0xE1) { ps2_skip = 7; ps2_e0 = ps2_f0 = 0; return; }   // Pause: 8 bytes, nothing on a Mac
	if (b == 0xE0) { ps2_e0 = 1; return; }
	if (b == 0xF0) { ps2_f0 = 1; return; }
	if (b == 0xAA || b == 0xFA || b == 0xEE || b == 0xFE || b == 0x00 || b == 0xFF) { ps2_e0 = ps2_f0 = 0; return; }
	int down = !ps2_f0, ext = ps2_e0;
	ps2_e0 = ps2_f0 = 0;
	if (ext && (b == 0x12 || b == 0x7C)) return;  // Print Screen's fake shifts
	if (!ext && b == 0x07) { if (down) hotkey_menu = 1; return; }     // F12: menu
	key_event((ext ? 0x100 : 0) | b, down);
}

static uint8_t ps2_last[2];
static uint32_t ps2_last_t[2];

static void ps2_byte(int ch, uint8_t b)
{
	uint32_t now = millis();
	int plugged_mouse = ps2_last[ch] == 0xAA && b == 0x00 && now - ps2_last_t[ch] < 60;
	ps2_last[ch] = b; ps2_last_t[ch] = now;
	if (plugged_mouse) { mouse_enable(ch); return; }
	if (ps2_role[ch] == DEV_MOUSE) ps2_mouse_byte(b);
	else {
		if (ps2_role[ch] == DEV_NONE) ps2_role[ch] = DEV_KBD;
		ps2_kbd_byte(b);
	}
}

// ------------------------------------------------------------ Next membrane
// bit = row*7 + col.  Rows/columns as on the Next (the first of the two
// extra keys is col 6, the second col 5):
//   row0 CS Z X C V | UP EXTEND
//   row1 A S D F G  | GRAPH CAPSLOCK
//   row2 Q W E R T  | INV TRUE
//   row3 1 2 3 4 5  | EDIT BREAK
//   row4 0 9 8 7 6  | " ;
//   row5 P O I U Y  | . ,
//   row6 EN L K J H | RIGHT DELETE
//   row7 SP SS M N B| DOWN LEFT
// As PS/2 set 2 codes (0x100: E0).  CAPS SHIFT is Shift, SYMBOL SHIFT
// Command (Alt), GRAPH Option (the Windows key), INV VIDEO and TRUE VIDEO
// - and =, EDIT Tab, BREAK the ` key.  EXTEND + ENTER opens the menu;
// EXTEND with a letter gives the symbols the Next's keyboard has no keys
// for (below).
#define K(r,c) ((r)*7+(c))
static const uint16_t memb_map[56] = {
	[K(0,0)]=0x012, [K(0,1)]=0x01A, [K(0,2)]=0x022, [K(0,3)]=0x021, [K(0,4)]=0x02A, [K(0,5)]=0,     [K(0,6)]=0x175,
	[K(1,0)]=0x01C, [K(1,1)]=0x01B, [K(1,2)]=0x023, [K(1,3)]=0x02B, [K(1,4)]=0x034, [K(1,5)]=0x058, [K(1,6)]=0x11F,
	[K(2,0)]=0x015, [K(2,1)]=0x01D, [K(2,2)]=0x024, [K(2,3)]=0x02D, [K(2,4)]=0x02C, [K(2,5)]=0x055, [K(2,6)]=0x04E,
	[K(3,0)]=0x016, [K(3,1)]=0x01E, [K(3,2)]=0x026, [K(3,3)]=0x025, [K(3,4)]=0x02E, [K(3,5)]=0x00E, [K(3,6)]=0x00D,
	[K(4,0)]=0x045, [K(4,1)]=0x046, [K(4,2)]=0x03E, [K(4,3)]=0x03D, [K(4,4)]=0x036, [K(4,5)]=0x04C, [K(4,6)]=0x052,
	[K(5,0)]=0x04D, [K(5,1)]=0x044, [K(5,2)]=0x043, [K(5,3)]=0x03C, [K(5,4)]=0x035, [K(5,5)]=0x041, [K(5,6)]=0x049,
	[K(6,0)]=0x05A, [K(6,1)]=0x04B, [K(6,2)]=0x042, [K(6,3)]=0x03B, [K(6,4)]=0x033, [K(6,5)]=0x066, [K(6,6)]=0x174,
	[K(7,0)]=0x029, [K(7,1)]=0x011, [K(7,2)]=0x03A, [K(7,3)]=0x031, [K(7,4)]=0x032, [K(7,5)]=0x16B, [K(7,6)]=0x172,
};
// EXTEND + a key: V /, B \, N [, M ]
static uint16_t memb_ext(int i)
{
	switch (i) {
	case K(0,4): return 0x04A;   // V: /
	case K(7,4): return 0x05D;   // B: backslash
	case K(7,3): return 0x054;   // N: [
	case K(7,2): return 0x05B;   // M: ]
	}
	return 0;
}

static uint32_t memb_prev[2];
static uint16_t memb_sent[56];          // the code sent for each key while held (0 none)

static int bit_(const uint32_t *m, int i) { return (m[i >> 5] >> (i & 31)) & 1; }
static int ones_(uint32_t t) { int n = 0; for (; t; t &= t - 1) n++; return n; }

static void membrane_poll(void)
{
	uint32_t m[2] = { KEYB_LO, KEYB_HI };
	// a floating or misread matrix shows lots of keys at once: ignore it
	if (ones_(m[0]) + ones_(m[1]) > 8) m[0] = m[1] = 0;
	uint32_t ch[2] = { m[0] ^ memb_prev[0], m[1] ^ memb_prev[1] };
	if (!(ch[0] | ch[1])) return;
	int extend = bit_(m, K(0,5));
	for (int i = 0; i < 56; i++) {
		if (!bit_(ch, i) || i == K(0,5)) continue;
		if (bit_(m, i)) {
			uint16_t k = memb_map[i];
			if (extend) {
				if (i == K(6,0)) { hotkey_menu = 1; memb_sent[i] = 0; continue; }
				uint16_t e = memb_ext(i);
				if (e) k = e;
			}
			memb_sent[i] = k;
			if (k) key_event(k, 1);
		}
		else if (memb_sent[i]) {
			key_event(memb_sent[i], 0);
			memb_sent[i] = 0;
		}
	}
	memb_prev[0] = m[0]; memb_prev[1] = m[1];
}

// ------------------------------------------------------------ a joystick as the mouse
// Either port: the directions move the pointer (faster the longer they are
// held), either fire button is the mouse button.  Sent as PS/2 packets, a
// pixel being div counts (the core's mouse speed).
static int jm_on, jm_div = 8;
void input_joymouse(int on, int div) { jm_on = on; jm_div = div ? div : 1; }

static void joymouse_poll(void)
{
	static uint32_t next, held_t;
	static uint8_t btn_prev;
	if (!jm_on || osd_visible()) return;
	uint32_t now = millis();
	if ((int32_t)(now - next) < 0) return;
	next = now + 10;
	uint32_t in = INPUTS, j = (in & 0x3F) | ((in >> 8) & 0x3F);   // {fire2, fire1, up, down, left, right}
	uint8_t btn = (j & 0x30) ? 1 : 0;
	int dirs = j & 0x0F;
	if (!dirs) held_t = now;
	if (!dirs && btn == btn_prev) return;
	int v = 1 + (int)((now - held_t) / 150);
	if (v > 6) v = 6;
	int d = v * jm_div; if (d > 127) d = 127;
	int dx = (j & 0x01) ? d : (j & 0x02) ? -d : 0;
	int dy = (j & 0x08) ? d : (j & 0x04) ? -d : 0;    // PS/2: up is positive
	uint8_t st = 0x08 | btn | (dx < 0 ? 0x10 : 0) | (dy < 0 ? 0x20 : 0);
	MAC_MOUSE = ((uint32_t)(uint8_t)dy << 16) | ((uint32_t)(uint8_t)dx << 8) | st;
	btn_prev = btn;
}

// ------------------------------------------------------------ buttons
static uint32_t btn_prev, reset_t0;

static void buttons_poll(void)
{
	uint32_t b = INPUTS & (BTN_DRIVE | BTN_NMI | BTN_RESET);
	uint32_t pressed = b & ~btn_prev;
	if (pressed & BTN_DRIVE) hotkey_menu = 1;
	if (pressed & BTN_NMI)   hotkey_reset = 1;
	if (pressed & BTN_RESET) reset_t0 = millis();
	if ((b & BTN_RESET) && millis() - reset_t0 > 2000) { CORE_CFG = 0; flash_play_off(); MISC = MISC_REBOOT_NEXT; }   // back to NextZXOS (the Mac held and the flash taking commands again first)
	if ((btn_prev & BTN_RESET) && !(b & BTN_RESET)) hotkey_reset = 1;
	btn_prev = b;
}

// ------------------------------------------------------------ public
void input_init(void)
{
	memset(memb_sent, 0, sizeof(memb_sent));
	memb_prev[0] = memb_prev[1] = 0;
	ps2_probe(0);
	ps2_probe(1);
}

void input_poll(void)
{
	uint32_t v;
	while ((v = PS2_KBD) & 0x100)   ps2_byte(0, (uint8_t)v);
	while ((v = PS2_MOUSE) & 0x100) ps2_byte(1, (uint8_t)v);
	membrane_poll();
	buttons_poll();
	joymouse_poll();
}
