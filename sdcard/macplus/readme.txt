NEXTMacPlus: the folder for the Mac's ROMs and disks
====================================================

ROMs (not supplied: dump your own Mac's ROM)
  boot0.rom   Mac Plus ROM, 128 KB   (Mac Plus and Mac 512Ke)
  boot1.rom   Mac SE ROM, 256 KB     (Mac SE)
  boot2.rom   Mac 128K/512K ROM, 64 KB
  (the same names as MiSTer's MacPlus core uses)

Floppies: .dsk images, 400K (409600 bytes) or 800K (819200 bytes).
Hard disks: .img .vhd .hda .hdv images for SCSI 6, SCSI 5 or the HD20.
They can be in any folder on the card; the menu remembers them.

Menu: F12 on a PS/2 keyboard, EXTEND+ENTER on the Next's keyboard,
or the Drive button. NMI resets the Mac; hold RESET to go back to the Next.

With 4 MB of memory (Machine, Memory) the ROM is copied into the Next's
flash, after this core, the first time each model uses it.

Settings are kept in nextmacplus.cfg in this folder.
