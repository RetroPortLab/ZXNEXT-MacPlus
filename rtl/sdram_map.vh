//
// sdram_map.vh -- NEXTMacPlus: the memory map in the Next's 4 MB SRAM
// (2M x 16), in words.  This file replaces MiSTer's (which laid the same
// regions out in a 32 MB SDRAM); the names are kept so the MiSTer sources
// that include it build unchanged.
//
//   0x000000  Mac RAM, 1 MB (the Next has no room for the 4 MB option)
//   0x080000  floppy images: internal drive at byte 0, external at byte
//             0x0D0000 (each up to 800K)
//   0x150000  boot ROMs, a slot every 512 KB: 0 Plus (128K), 1 SE (256K),
//             2 the 64K ROM of the 128K and 512K
//
`ifndef SDRAM_MAP_VH
`define SDRAM_MAP_VH

`define SDRAM_RAM_BASE     25'h0000000
`define SDRAM_DISK_BASE    25'h0080000
`define SDRAM_ROM_BASE     25'h0150000

// byte offsets of each floppy image within the disk region
`define DSK_INT_BYTE_OFF   22'h000000
`define DSK_EXT_BYTE_OFF   22'h0D0000

`endif
