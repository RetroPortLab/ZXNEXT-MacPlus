# NEXTMacPlus 0.1

A Macintosh Plus core for the ZX Spectrum Next KS3 (Artix-7 XC7A35T, Issue 5 board),
ported from MiSTer's [MacPlus core](https://github.com/MiSTer-devel/MacPlus_MiSTer)
(Steve Chamberlin's Plus Too, Sorgelig and others). Ported by Mike Cottrell (Retro Port Lab).

Status: first source drop, not yet built or tested on the board.

## What it is

- 68000 (fx68k) at 8 MHz, or 16 MHz with turbo
- Mac Plus, SE, 128K, 512K and 512Ke (1 MB on the Plus and SE)
- Two floppy drives (400K and 800K .dsk), SCSI disks 6 and 5, HD20
- PS/2 keyboard and mouse, the Next's keyboard, a joystick as the mouse
- HDMI at 720p (picture doubled to 1024×684) or 480p (with VGA); white, amber,
  green or paper screen; scanlines at 720p; HDMI sound
- No CD-ROM (left out to save room)

## On the SD card

```
\machines\macplus\core3.bit   core.cfg   core.nxi
\macplus\boot0.rom            Mac Plus ROM (128 KB)
\macplus\boot1.rom            Mac SE ROM (256 KB)
\macplus\boot2.rom            Mac 128K/512K ROM (64 KB)
\macplus\nextmacplus.cfg      settings (written by the core)
```

The ROMs are not included. Disk images can be anywhere on the card.

## Keys

- Menu: F12 (PS/2), EXTEND+ENTER (Next keyboard) or the Drive button
- Next keyboard: CAPS SHIFT = Shift, SYMBOL SHIFT = Command, GRAPH = Option;
  EXTEND+V/B/N/M = / \ [ ]
- NMI: reset the Mac. Hold RESET: back to the Next.

## Building

Double-click `build_all_0.1.bat`. It finds Vivado (D:\AMDDesignTools\2026.2),
builds `vivado\build\nextmacplus.bit`, makes `release\NEXTMacPlus_0.1.zip`, and
copies the core to any Next SD card it finds.

The firmware (PicoRV32, `fw\`) is prebuilt into `fw\hex\`; rebuild it with
`make` (clang + ld.lld) and copy `fw\build\fw_*.hex` there.

## Layout

- `rtl\` MiSTer's MacPlus sources (fx68k, VIA, IWM, SCSI, SCC, video)
- `next\` the Next side: `macnext_top.v`, `macnext_core.v` (MacPlus.sv's
  wiring), `video_mac.v`, `host_soc.v`, `clocks_mac.v`, the shared HDMI
- `fw\` the control firmware: menu, ROM loader, disk images (FatFs)
- `vivado\` build script and pins

Licence: GPL v3.
