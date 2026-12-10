// NEXTMacPlus: the time from the Next's real-time clock (a DS1307-style chip
// on I2C, address 0x68, its registers 0-6 in BCD), bit-banged through
// host_soc's register 0x2A, given to the Mac's clock (rtl/rtc.v) at start-up.
#include "hw.h"
#include "rtc.h"

static inline uint32_t cycles(void) { uint32_t c; __asm__ volatile ("rdcycle %0" : "=r"(c)); return c; }
static void wait5(void) { uint32_t c0 = cycles(); while (cycles() - c0 < 160) ; }   // ~5 us: 100 kHz

static uint32_t low;   // [1] SDA, [0] SCL pulled low
static void lines(uint32_t l) { low = l; I2C = l; wait5(); }
static void scl(int hi) { lines(hi ? low & ~1u : low | 1u); if (hi) { uint32_t t = millis(); while (!(I2C & 1) && millis() - t < 2) ; } }
static void sda(int hi) { lines(hi ? low & ~2u : low | 2u); }

static void i2c_start(void) { sda(1); scl(1); sda(0); scl(0); }
static void i2c_stop(void) { sda(0); scl(1); sda(1); }

static int put(uint32_t b)   // 1 = acked
{
	for (int i = 7; i >= 0; i--) { sda((b >> i) & 1); scl(1); scl(0); }
	sda(1); scl(1);
	int ack = !(I2C & 2);
	scl(0);
	return ack;
}

static uint32_t get(int ack)
{
	uint32_t b = 0;
	sda(1);
	for (int i = 0; i < 8; i++) { scl(1); b = (b << 1) | ((I2C >> 1) & 1); scl(0); }
	sda(!ack); scl(1); scl(0); sda(1);
	return b;
}

static int bcd(uint32_t v, int lo, int hi)   // -1 when not a BCD number in range
{
	if ((v & 15) > 9 || (v >> 4) > 9) return -1;
	int n = (v >> 4) * 10 + (v & 15);
	return n < lo || n > hi ? -1 : n;
}

static uint32_t days_from_civil(int y, int m, int d)   // since 1970-01-01
{
	y -= m <= 2;
	int era = y / 400, yoe = y - era * 400;
	int doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
	int doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
	return (uint32_t)(era * 146097 + doe - 719468);
}

int rtc_read(uint32_t *unix_local)
{
	uint8_t r[7];
	low = 0; I2C = 0; wait5();
	i2c_stop();
	i2c_start();
	int ok = put(0xD0) && put(0);
	if (ok) {
		i2c_start();
		ok = put(0xD1);
		if (ok) for (int i = 0; i < 7; i++) r[i] = get(i < 6);
	}
	i2c_stop();
	I2C = 0;
	if (!ok) return 0;

	int s = bcd(r[0] & 0x7F, 0, 59), mi = bcd(r[1], 0, 59), h;
	if (r[2] & 0x40) {   // 12-hour, [5] PM
		h = bcd(r[2] & 0x1F, 1, 12);
		if (h >= 0) h = h % 12 + (r[2] & 0x20 ? 12 : 0);
	} else h = bcd(r[2] & 0x3F, 0, 23);
	int d = bcd(r[4], 1, 31), mo = bcd(r[5], 1, 12), y = bcd(r[6], 0, 99);
	if (s < 0 || mi < 0 || h < 0 || d < 0 || mo < 0 || y < 0) return 0;
	if (r[0] & 0x80) return 0;   // the clock is halted: never set
	*unix_local = days_from_civil(2000 + y, mo, d) * 86400u + h * 3600u + mi * 60u + s;
	return 1;
}
