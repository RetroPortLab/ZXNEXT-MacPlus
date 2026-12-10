// NEXTMacPlus: the disk images (disks.c)
#ifndef DISKS_H
#define DISKS_H

#include <stdint.h>

// the core's slots (next/macnext_core.v)
enum { D_SCSI6 = 0, D_SCSI5 = 1, D_FD1 = 2, D_FD2 = 3, D_HD20 = 5, D_SLOTS = 6 };

int  disk_mount(int slot, const char *path, const char **why);   // 1 = mounted
void disk_unmount(int slot);
int  disk_mounted(int slot);
int  disk_readonly(int slot);
void disk_poll(void);             // often: serve the core's block requests
int  disk_stats(uint32_t *kbs, uint32_t *busy, uint32_t *total_mb);   // hard disks: KB/s and % of the firmware's time, last second; MB so far
int  disk_busy(void);             // a floppy image is still being loaded

#endif
