# ZXNEXT-MacPlus v0.7.10

An Apple Macintosh Plus for the ZX Spectrum Next (KS3, board Issue 5).

## What's new

**v0.7.10**
- 15 kHz RGB for TVs and RGB monitors on the VGA connector (with a SCART cable: composite sync on the HSYNC pin), as in the other Next cores. Picture and sound, then VGA: "as Next" follows the Next's own video setting (RGB or VGA), or choose 31 kHz or 15 kHz RGB. In 15 kHz mode the menu shows on the VGA screen, and HDMI keeps showing the Mac at 480p (without the menu).
- Deflicker (on by default, 15 kHz only): thin lines in the Mac's black and white picture no longer flicker on an interlaced screen. The picture is a little softer; switch it off for the sharpest picture.
- The picture and sound settings now have their own page in the menu.

**v0.7.7**
- Fixed: v0.7.6 did not start (a screen of noise). The clock from v0.7.6 now works.

**v0.7.6**
- The Mac's clock now starts at the time and date of the Next's own clock (set it in NextZXOS), instead of January 1970. Files saved on the Mac get the right date.

**v0.7.5**
- With 4 MB the Mac runs faster: the core keeps the parts of the ROM the Mac is using in a small fast memory, instead of reading them from the flash every time. Starting up from a hard disk is quicker.

**v0.7.4**
- Fixed: 4 MB could not be chosen in v0.7.3 ("no room left in the flash"). The ROM now uses less of the flash. Changing the model with 4 MB now copies that model's ROM again, which takes a few seconds.
- While a hard disk is in use, the bottom line of the main menu shows how fast it is being read and how busy the SD card is.

**v0.7.3**
- Large hard disk images (.vhd) that are stored in many pieces on the SD card now start quickly. Before, a big image could take minutes to start the Mac.

**v0.7.2**
- Fixed: the Mac would not start at 16 MHz (a Sad Mac with 0000000E), with any amount of memory.
- Fixed: with 4 MB, restarting from the Mac (Special, Restart) could end in a Sad Mac.

**v0.7.1**
- Fixed: switching the CPU speed to 16 MHz (or back) while the Mac was running could crash it.

**v0.7**
- 4 MB of memory for the Mac Plus, Mac SE and Mac 512Ke: Machine, then Memory. With 4 MB the Mac's ROM is kept in the Next's flash memory, in the space after this core. The first time you use 4 MB with a model, the core copies that model's ROM there from the SD card, which takes a few seconds; after that it starts straight away. With 4 MB the Mac runs a little slower in ROM code, which is read from the flash.
- If 4 MB can't be used (for example the core was not installed from the Next's cores menu), the Mac starts with 1 MB and the menu says why.

**v0.6.4**
- Eject a floppy or hard disk straight from the menu: select the drive and press left. Ejecting a hard disk the Mac is using is like pulling its cable, so quit to the Finder first or reset the Mac after.

**v0.6.3**
- The cores screen shows a photo of a real Macintosh Plus (the picture there was garbled before).

**v0.6.2**
- The first release with the v0.5 changes below: v0.5 itself did not build, and this version fixes that.

**v0.5**
- exFAT SD cards work as well as FAT32, including an exFAT partition next to the Next's FAT32 one. The card the Next starts from must still have FAT32 first.
- Floppy disks are read straight from the SD card as the Mac uses them, instead of being loaded whole when you insert them. Inserting a disk is instant. This frees the Next's memory for 4 MB of Mac memory in a later version.

**v0.4: first release**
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
   - hard disks: `.img`, `.vhd`, `.hda` or `.hdv`. Put a hard disk image you start the Mac from on SCSI disk 6. HD20 is for HD20 images only.
4. Choose **Mac Plus** from the Next's cores menu.

SD cards can be FAT32 or exFAT. The menu's file list shows both cards, and any extra partitions on them, at the top of each card.

## Using it

**Open the menu:** F12 on a PS/2 keyboard, EXTEND + ENTER on the Next's keyboard, or the Drive button.

In the menu, choose a drive to pick a disk image for it. To eject a floppy or hard disk, select its drive and press left (or choose Eject at the top of its file list). The core remembers your disks and settings for next time.

**Menu items:**
- Floppy 1, Floppy 2, SCSI disk 6, SCSI disk 5, HD20
- Reset the Mac
- Machine: model, CPU speed (8 MHz real, or 16 MHz), floppy writes on or off, memory (1 MB or 4 MB on the Plus and SE; 512 KB or 4 MB on the 512Ke)
- Mouse and joystick: mouse speed, joystick as mouse
- Picture and sound: screen colour, HDMI 720p or 480p, scanlines (720p), HDMI sound, VGA (as Next, 31 kHz or 15 kHz RGB), deflicker (15 kHz)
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
