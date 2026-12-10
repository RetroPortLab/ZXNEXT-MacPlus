// NEXTMacPlus clock generation for the ZX Spectrum Next (Artix-7)
//
// NEXTMegaCD's clocks_md.v with the Mac's system clock in place of the Mega
// Drive's.  The output side is the same: integer HDMI clocks off the
// oscillator.
//
//   pllv: 50 MHz x 27 = 1350 MHz VCO
//     clk_pix  = 1350 / 50 = 27.000 MHz   720x480p pixel clock (CEA exact)
//     clk_pix5 = 1350 / 10 = 135.00 MHz   480p HDMI serialiser
//     clk_ph   = clk_pix, +27 deg (2.8 ns) VGA DAC data
//   mmcm: 27 MHz x 43.375 = 1171.125 MHz VCO
//     clk_sys  = 1171.125 / 37.375 = 31.33445 MHz, MiSTer's MacPlus clock
//                (31.3344: 1.5 ppm fast), twice the Mac's 15.6672 MHz dot
//                clock, four times its 7.8336 MHz CPU clock.  It runs the
//                Mac, the control CPU and the SRAM.
//   pll:  27 MHz x 55 = 1485 MHz VCO
//     clk_hd   = 1485 / 20 = 74.250 MHz   1280x720p pixel clock (CEA exact)
//     clk_hd5  = 1485 / 4  = 371.25 MHz   720p HDMI serialiser
//     clk_fl   = 1485 / 18 = 82.500 MHz   quad reads of the configuration
//                flash (flash_qread.v: the ROM when the Mac has 4 MB), as
//                NEXTSNES's
//
// The Mac's picture goes through a frame buffer (video_mac.v), so its
// 60.15 Hz and the output's 60 Hz need no relation.
//
// clk_vid / clk_vid5 are the output's pixel and serialiser clocks: the 480p
// pair, or the 720p pair when sel720 (BUFGMUX_CTRL, glitch free).
//
// GPL-3.0

module clocks_mac
(
	input  clk_50,
	input  sel720,
	output clk_sys,
	output clk_pix,
	output clk_ph,
	output clk_vid,
	output clk_vid5,
	output clk_fl,
	output locked
);

wire clk_50b;
BUFG b50 (.I(clk_50), .O(clk_50b));

// ---- 480p clocks: integer PLL off the oscillator
wire vfb, vfb_buf, v0, v1, v2, locked_v;
PLLE2_BASE #(
	.BANDWIDTH      ("OPTIMIZED"),
	.CLKIN1_PERIOD  (20.0),
	.DIVCLK_DIVIDE  (1),
	.CLKFBOUT_MULT  (27),        // VCO 1350 MHz
	.CLKOUT0_DIVIDE (50),        // 27.000 MHz
	.CLKOUT1_DIVIDE (10),        // 135.00 MHz
	.CLKOUT2_DIVIDE (50),        // 27.000 MHz, delayed
	.CLKOUT2_PHASE  (27.0),
	.STARTUP_WAIT   ("FALSE")
) pllv (
	.CLKIN1  (clk_50b),
	.CLKFBIN (vfb_buf),
	.CLKFBOUT(vfb),
	.CLKOUT0 (v0),
	.CLKOUT1 (v1),
	.CLKOUT2 (v2),
	.CLKOUT3 (), .CLKOUT4 (), .CLKOUT5 (),
	.LOCKED  (locked_v),
	.PWRDWN  (1'b0),
	.RST     (1'b0)
);
BUFG bvfb (.I(vfb), .O(vfb_buf));
BUFG b1   (.I(v0), .O(clk_pix));
BUFG b3   (.I(v2), .O(clk_ph));

// ---- the Mac's clock, from clk_pix
wire clkfb, clkfb_buf, c0, locked_m;
MMCME2_BASE #(
	.BANDWIDTH        ("OPTIMIZED"),
	.CLKIN1_PERIOD    (37.037),
	.DIVCLK_DIVIDE    (1),
	.CLKFBOUT_MULT_F  (43.375),  // VCO 1171.125 MHz
	.CLKFBOUT_PHASE   (0.0),
	.CLKOUT0_DIVIDE_F (37.375),  // 31.33445 MHz: clk_sys
	.CLKOUT0_PHASE    (0.0),
	.STARTUP_WAIT     ("FALSE")
) mmcm (
	.CLKIN1   (clk_pix),
	.CLKFBIN  (clkfb_buf),
	.CLKFBOUT (clkfb),
	.CLKFBOUTB(),
	.CLKOUT0  (c0),
	.CLKOUT0B (),
	.CLKOUT1 (), .CLKOUT1B (), .CLKOUT2 (), .CLKOUT2B (), .CLKOUT3 (), .CLKOUT3B (),
	.CLKOUT4 (), .CLKOUT5 (), .CLKOUT6 (),
	.LOCKED   (locked_m),
	.PWRDWN   (1'b0),
	.RST      (~locked_v)
);
BUFG bfb (.I(clkfb), .O(clkfb_buf));
BUFG b0  (.I(c0), .O(clk_sys));

// ---- 720p: 74.25 MHz and five times it, in phase, from clk_pix
wire pfb, pfb_buf, p0, p1, p2, locked_p;
PLLE2_BASE #(
	.BANDWIDTH      ("OPTIMIZED"),
	.CLKIN1_PERIOD  (37.037),
	.DIVCLK_DIVIDE  (1),
	.CLKFBOUT_MULT  (55),        // VCO 1485 MHz
	.CLKOUT0_DIVIDE (20),        // 74.250 MHz
	.CLKOUT1_DIVIDE (4),         // 371.25 MHz
	.CLKOUT2_DIVIDE (18),        // 82.500 MHz: clk_fl
	.STARTUP_WAIT   ("FALSE")
) pll (
	.CLKIN1  (clk_pix),
	.CLKFBIN (pfb_buf),
	.CLKFBOUT(pfb),
	.CLKOUT0 (p0),
	.CLKOUT1 (p1),
	.CLKOUT2 (p2),
	.CLKOUT3 (), .CLKOUT4 (), .CLKOUT5 (),
	.LOCKED  (locked_p),
	.PWRDWN  (1'b0),
	.RST     (~locked_v)
);
BUFG bpfb (.I(pfb), .O(pfb_buf));
BUFG bfl  (.I(p2), .O(clk_fl));

// the output clocks: 480p or 720p
BUFGMUX_CTRL mvid  (.I0(v0), .I1(p0), .S(sel720), .O(clk_vid));
BUFGMUX_CTRL mvid5 (.I0(v1), .I1(p1), .S(sel720), .O(clk_vid5));

assign locked = locked_v & locked_m & locked_p;

endmodule
