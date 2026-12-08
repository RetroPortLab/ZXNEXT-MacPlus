# NEXTMacPlus Vivado build (non-project mode)
#
#   Vivado Tcl Shell:   cd C:/nextmacplus/vivado
#                       source build.tcl
#   Command Prompt:     vivado -mode batch -source build.tcl
#
# Output: build/nextmacplus.bit.  Needs Vivado 2020.2 or newer (the free
# edition covers the XC7A35T).  The menu firmware comes ready-built
# (fw/hex/fw_?.hex); a newer fw/build/fw_?.hex from your own build is used
# instead.

set start_dir [pwd]
catch {close_design -quiet}
catch {close_project -quiet}
set part xc7a35tcsg324-2
set root [file normalize [file dirname [info script]]/..]
set out  [file normalize [file dirname [info script]]/build]
set name nextmacplus
puts "NEXTMacPlus: Macintosh Plus build"
file mkdir $out

# ---- the Next's cores screen shows the name in core.cfg: keep the firmware
# version (fw/main.c) on the end of it
set fh [open $root/fw/main.c r]; set fwsrc [read $fh]; close $fh
if {[regexp {#define VERSION "NEXTMacPlus ([0-9.]+)"} $fwsrc -> fwver]} {
	set cfgfile $root/sdcard/machines/macplus/core.cfg
	set fh [open $cfgfile r]; fconfigure $fh -translation binary; set cfgtxt [read $fh]; close $fh
	if {[regexp -line {^name=([^\r\n]*)} $cfgtxt -> corename]} {
		regsub {\s+[0-9]+(\.[0-9]+)+\s*$} $corename "" corename
		regsub -line {^name=[^\r\n]*} $cfgtxt "name=$corename $fwver" newtxt
		if {$newtxt ne $cfgtxt} {
			set fh [open $cfgfile w]; fconfigure $fh -translation binary; puts -nonewline $fh $newtxt; close $fh
		}
		puts "core.cfg: name=$corename $fwver"
	}
}

# ---- sources: MiSTer's MacPlus (rtl/, its 68000 in rtl/fx68k)
set rtl $root/rtl
read_vhdl $rtl/via6522.vhd
read_verilog -sv [list \
	$rtl/fx68k/fx68k.sv $rtl/fx68k/fx68kAlu.sv $rtl/fx68k/uaddrPla.sv \
	$rtl/dataController_top.sv $rtl/ncr5380.sv $rtl/cd_audio.sv $rtl/ps2_kbd.sv $rtl/adb.sv ]
# (read as SystemVerilog, as MiSTer's Quartus project does: these files use
# SystemVerilog forms such as reg x[20] and declarations in unnamed blocks)
read_verilog -sv [list \
	$rtl/addrController_top.v $rtl/addrDecoder.v $rtl/cpu_wait.v $rtl/videoTimer.v $rtl/videoShifter.v \
	$rtl/iwm.v $rtl/floppy.v $rtl/floppy_cache.v $rtl/floppy_sd_writer.v \
	$rtl/floppy_track_decoder.v $rtl/floppy_track_encoder.v $rtl/floppy_write_committer.v \
	$rtl/scsi.v $rtl/scc.v $rtl/ps2_mouse.v $rtl/rtc.v $rtl/dcd.v $rtl/dcd_disk.v $rtl/dcd_link.v \
	$rtl/disk_pwm_duty.v $rtl/mac_model.v $rtl/cd_mix.v $rtl/dc_blocker_slow.v \
	$rtl/uart/txuart.v $rtl/uart/rxuart.v ]

# ---- the Next side
read_verilog -sv [list $root/next/macnext_core.v]
# (plain Verilog, as in NEXTSNES, whose build these Next-side files come from)
read_verilog [list \
	$root/next/macnext_top.v \
	$root/next/clocks_mac.v \
	$root/next/video_mac.v \
	$root/next/next_io.v \
	$root/next/host_soc.v \
	$root/next/flash_qread.v \
	$root/next/rom_flash.v \
	$root/next/picorv32.v \
	$root/next/osd.v ]
read_verilog -sv [glob $root/next/hdmi/*.sv]

# the 68000's microcode ROMs ($readmemb in fx68k.sv, by file name: copied
# where synthesis runs)
foreach f {microrom.mem nanorom.mem} { file copy -force $rtl/fx68k/$f $out/ }

# the firmware: 14 block RAMs of 1K words, fw_a.hex ... (the newer of a
# local fw/build and the committed fw/hex copy)
set fwdir $root/fw/hex
if {[file exists $root/fw/build/fw_a.hex] && [file mtime $root/fw/build/fw_a.hex] > [file mtime $fwdir/fw_a.hex]} {
	set fwdir $root/fw/build
}
puts "firmware: $fwdir/fw_*.hex"
set mems [list $out/microrom.mem $out/nanorom.mem]
foreach f [glob $fwdir/fw_?.hex] { file copy -force $f $out/; lappend mems $out/[file tail $f] }
read_mem $mems

read_xdc $root/vivado/nextmacplus_ks3.xdc

cd $out

# ---- synthesis
synth_design -top macnext_top -part $part -flatten_hierarchy rebuilt -directive Default -include_dirs [list $rtl]
write_checkpoint -force $out/post_synth.dcp
report_utilization -file $out/utilization_synth.rpt
# (per module too, so a design that won't place can still be read)
report_utilization -hierarchical -hierarchical_depth 4 -file $out/utilization_synth_hier.rpt

# ---- implementation
opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force $out/post_route.dcp
report_utilization    -file $out/utilization.rpt
report_utilization -hierarchical -hierarchical_depth 4 -file $out/utilization_hier.rpt
report_timing_summary -file $out/timing.rpt -max_paths 20
report_drc            -file $out/drc.rpt

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
puts "NEXTMacPlus: worst setup slack $wns ns"
if {$wns < 0} { puts "WARNING: timing not met, see build/timing.rpt" }

# ---- bitstream
set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]
write_bitstream -force $out/$name.bit
puts "NEXTMacPlus: wrote $out/$name.bit"
close_design -quiet

cd $start_dir
