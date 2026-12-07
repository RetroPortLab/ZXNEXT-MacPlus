# ZXNEXT-MacPlus v0.4

An Apple Macintosh Plus for the ZX Spectrum Next (KS3, board Issue 5).

## What's new

- First release.
- Mac Plus, Mac SE, Mac 128K, 512K and 512Ke, with 1 MB of memory.
- Two floppy drives, two SCSI hard disks and an HD20 hard disk.
- Picture over HDMI (720p or 480p) or VGA, in white, amber, green or paper.
- PS/2 keyboard and mouse, the Next's own keyboard, or a joystick as the mouse.

## Installing

1. Copy the `machines` and `macplus` folders from this zip to the root of your Next's SD card.
2. Put your own Mac ROM in `\macplus` (not included):
   - `boot0.rom`: Mac Plus ROM (also used for the 512Ke)
   - `boot1.rom`: Mac SE ROM
   - `boot2.rom`: Mac 128K / 512K ROM
3. Put your disk images anywhere on the card:
   - floppies: `.dsk` (400K or 800K)
   - hard disks: `.img`, `.vhd`, `.hda` or `.hdv`
4. Choose **Mac Plus** from the Next's cores menu.

## Using it

**Open the menu:** F12 on a PS/2 keyboard, EXTEND + ENTER on the Next's keyboard, or the Drive button.

In the menu, choose a drive to pick a disk image for it, or Eject. The core remembers your disks and settings for next time.

**Menu items:**
- Floppy 1, Floppy 2, SCSI disk 6, SCSI disk 5, HD20
- Reset the Mac
- Machine: model, CPU speed (8 MHz real, or 16 MHz), floppy writes on or off
- Mouse and joystick: mouse speed, joystick as mouse
- Screen colour, scanlines (720p), HDMI 720p or 480p, HDMI sound
- Disks at start: the last ones, or none

**Next keyboard:**
- CAPS SHIFT is Shift, SYMBOL SHIFT is Command, GRAPH is Option
- EXTEND + V / B / N / M type / \ [ ]

**Buttons:**
- NMI resets the Mac.
- Hold RESET to go back to the Next.

## Credits

- Ported to the ZX Spectrum Next by **Tyke** (Retro Port Lab)
- MacPlus core for MiSTer by Sorgelig and the MiSTer contributors, based on Plus Too by Steve Chamberlin
- 68000 CPU (fx68k) by Jorge Cwik
- FatFs by ChaN
- PicoRV32 by Claire Xenia Wolf
- HDMI transmitter from hdl-util/hdmi by Sameer Puri

Licence: GPL v3.
