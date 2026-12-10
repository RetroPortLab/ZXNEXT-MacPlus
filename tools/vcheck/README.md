Pre-build check (run by Claude, not part of the build): reads the files in
vivado/build.tcl in the same order and modes as Vivado, as one compilation
unit, with slang (pip install pyslang), and checks `default_nettype leaks and
the XDC against the top-level ports.

    python3 -I vcheck.py <core folder> --allow-use-before-declare prims.v

prims.v: stand-ins for the Xilinx primitives and via6522 (VHDL).
