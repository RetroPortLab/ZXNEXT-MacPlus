#ifndef FLASH_H
#define FLASH_H
// The Mac's ROMs in the Next's configuration flash, for the 4 MB option (the
// SRAM is all RAM then; see flash.c)
#include "fatfs/ff.h"
// f: the ROM file, open at its start; rom: 0 Plus, 1 SE, 2 the 64K ROM;
// len: its size.  Writes it into the flash if it is not there yet, then
// leaves the flash in the mode where the core reads the ROM from it.
// Returns 0 with the reason in *why, or 1.
int  flash_rom(FIL *f, int rom, uint32_t len, const char **why, void (*progress)(const char *));
// back to a flash that takes commands (before the ROM is read from the SRAM
// again, or leaving the core).  Only with the Mac held.
void flash_play_off(void);
#endif
