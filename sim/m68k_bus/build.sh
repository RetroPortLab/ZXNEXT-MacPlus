#!/bin/sh
# build.sh TURBO MEM4 SRAMCTL(file with the controller, included) outdir
R=$(cd "$(dirname "$0")/../.." && pwd)
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-BLKANDNBLK --top-module tb -GTURBO=$1 -GMEM4=$2 -GSE=$3 tb.sv $R/rtl/fx68k/fx68k.sv $R/rtl/fx68k/fx68kAlu.sv $R/rtl/fx68k/uaddrPla.sv $R/rtl/addrController_top.v $R/rtl/addrDecoder.v $R/rtl/videoTimer.v $R/rtl/cpu_wait.v $R/next/rom_flash.v $R/next/flash_qread.v -I$R/rtl -Mdir obj_$1_$2_$3 -o v >/dev/null 2>&1
# rom.hex: m68k-linux-gnu-as -m68000 prog.s -o prog.o && m68k-linux-gnu-objcopy -O binary prog.o prog.bin,
# then one byte per line padded to 128 KB.  microrom.mem / nanorom.mem from rtl/fx68k in the run folder.
# Run obj_T_M_S/v: the last line gives the errors counted by the program and its passes.
