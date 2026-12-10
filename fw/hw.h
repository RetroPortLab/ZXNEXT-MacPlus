// NEXTMacPlus control processor: hardware registers (see next/host_soc.v)
#ifndef HW_H
#define HW_H

#include <stdint.h>

#define REG(n) (*(volatile uint32_t *)(0x10000000u + ((n) << 2)))

#define HOST_CTRL   REG(0x00)   // bit2 OSD
#define HOST_UIO  1
#define HOST_FPGA 2
#define HOST_OSD  4
#define HOST_DATA   REG(0x01)   // write: an OSD byte/word
#define SPI_DATA    REG(0x02)   // write: send byte; read: [8] busy, [7:0] rx
#define SPI_CTRL    REG(0x03)   // [0] SD CS (1 = deselect), [1] card, [2] flash (CS, clock and MISO), [15:8] divider
#define PS2_KBD     REG(0x04)   // read: [8] valid, [7:0] byte (pops)
#define PS2_MOUSE   REG(0x05)
#define KEYB_LO     REG(0x06)   // Next membrane matrix bits 0..31
#define KEYB_HI     REG(0x07)   // bits 32..55
#define PS2_LINES   REG(0x0A)   // write [3:2] data low, [1:0] clk low; read [3:2] data, [1:0] clk
#define UART        REG(0x0B)   // write byte / read [0] busy
#define MISC        REG(0x0C)   // [2] DVI (no HDMI audio), [7] reboot to the Next
#define INPUTS      REG(0x0D)   // [5:0] joy L, [13:8] joy R, [18:16] buttons
#define MS_TIMER    REG(0x0E)   // milliseconds since power-on
#define DL_ADDR     REG(0x0F)   // ROM download: SRAM word address
#define DL_DATA     REG(0x10)   // ROM download: a word there (the address steps)
#define DL_BUSY     REG(0x11)
#define POST        REG(0x12)   // status code
#define AK_CS       REG(0x13)   // flash quad reads (next/flash_qread.v): [0] on, [1] no command, [2] continuous, [3] play
#define AK_DATA     REG(0x14)   // write: the address, high word then low; read: the samples
#define AK_STATUS   REG(0x15)   // [0] busy
#define SPI_BURST   REG(0x18)   // write: receive N bytes (0xFF out); read: next 32-bit word, first byte in [7:0]
#define JOY_RAW     REG(0x1A)
#define VIDEO       REG(0x1B)   // [1:0] scanlines, [3:2] tint, [4] deflicker, [14] 720p, [15] 480i
#define CORE_CFG    REG(0x1C)
#define CORE_STAT   REG(0x1D)   // [8:0] the Mac's picture lines a frame
#define SPI_CRC     REG(0x1F)   // read: [0] the last burst (data + its 2 CRC bytes) failed CRC16
#define MAC_KEY     REG(0x20)   // [9] pressed, [8] E0, [7:0] PS/2 set 2 code
#define MAC_MOUSE   REG(0x21)   // [23:16] Y, [15:8] X, [7:0] PS/2 packet byte 0
#define BLK_REQ     REG(0x22)   // [13:8] write, [5:0] read: a bit per slot
#define BLK_SEL     REG(0x23)   // [2:0] slot, [8] ack
#define BLK_LBA     REG(0x24)
#define BLK_DATA    REG(0x25)   // a 16-bit word in / out of the slot's buffer
#define IMG_MOUNT   REG(0x26)   // [2:0] slot, [8] read only (size first)
#define IMG_SIZE    REG(0x27)
#define DISK_STAT   REG(0x28)   // [1:0] motors, [3:2] activity, [5:4] disk in, [7:6] loading, [9:8] writing back
#define MAC_TIME    REG(0x29)   // seconds since 1970 (the Mac adds its 1904 epoch)
#define I2C         REG(0x2A)   // write [1:0] pull {SDA, SCL} low; read [1:0] {SDA, SCL}

#define BTN_DRIVE  (1u << 16)   // "Drive" / DivMMC button
#define BTN_NMI    (1u << 17)   // NMI / Multiface button
#define BTN_RESET  (1u << 18)

// core_cfg (next/macnext_core.v)
#define CC_RUN       (1u << 0)
#define CC_MODEL(m)  ((uint32_t)(m) << 1)
#define CC_TURBO     (1u << 5)
#define CC_FDWRITE   (1u << 6)
#define CC_MOUSE(x)  ((uint32_t)(x) << 7)
#define CC_DOWNLOAD  (1u << 12)
#define CC_MEM4      (1u << 13)  // 4 MB, the ROM read from the flash

static inline uint32_t millis(void) { return MS_TIMER; }
void delay_ms(uint32_t ms);

#endif
