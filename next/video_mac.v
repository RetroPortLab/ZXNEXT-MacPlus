// NEXTMacPlus video: the Mac's 512 x 342 picture to 1280x720p or 720x480p
// 60 Hz for HDMI and VGA, or 15 kHz RGB (480i) for VGA, with the OSD.
//
// The Mac's raster (22.25 kHz, 60.15 Hz) has nothing in common with a TV
// mode, so its picture goes into a frame buffer: 512 x 342 one-bit pixels in
// block RAM (8 tiles, 256K x 1), written as the Mac draws it and read by the
// output.  The two frame rates differ by 0.25 %: the output overtakes the
// Mac about once every 7 seconds, and a picture that changes just then is
// torn for one frame.
//
// 720p: each Mac pixel 2 x 2, 1024 x 684 in the middle of 1280 x 720.
// 480p: 1 x 1, 512 x 342 in the middle of 720 x 480 (VGA works in this mode).
// 15 kHz RGB (0.7.9, as NEXTMegaCD's: HDMI then 480p without the menu, the
// menu on the VGA connector): 720 x 480i, the 480p picture as two fields of
// 240 lines at 13.5 MHz pixels, composite sync on HSYNC (VSYNC high).  The
// frame buffer's second port (the Mac's writing side) reads, between the
// Mac's writes, the two Mac lines each 15 kHz line needs into a line
// buffer, one line ahead.  Deflicker shows each frame line as the mean of
// its Mac line and the one below, so a one-pixel line is in both fields
// and doesn't flicker at 30 Hz.
//
// The (otherwise black and white) picture can be tinted: white, amber or
// green phosphor, or a warm "paper" white.
//
// video_cfg (control CPU register 0x1B): [1:0] scanlines on the second line
// of each pair (720p), [3:2] tint, [4] deflicker (15 kHz), [14] 720p
//
// GPL-3.0

module video_mac
(
	// Mac side (clk_sys)
	input         clk_sys,
	input         pix_en,       // clk16_en_p: one Mac pixel
	input         pix,          // 1 = white
	input         de_in,        // in the 512 x 342 picture
	input         vs_in,        // the Mac's VSYNC* (low for the first 4 lines)
	input  [15:0] pcm_l,
	input  [15:0] pcm_r,
	input         pcm_ce,

	// options (any clock, quasi-static)
	input   [1:0] scanlines,    // 0 off, 1 25 %, 2 50 %, 3 75 %
	input   [1:0] tint,         // 0 white, 1 amber, 2 green, 3 paper
	input         dvi_mode,
	input         mode720,      // HDMI as 1280x720p (clk_vid then 74.25 MHz) instead of 720x480p
	input         rgb15k,       // VGA as 15 kHz RGB (not with mode720: clk_vid is 27 MHz)
	input         deflicker,    // 15 kHz: each line the mean of two Mac lines

	// OSD (clk_sys port, from the control CPU)
	input         io_osd,
	input         io_strobe,
	input  [15:0] io_din,

	// clk_vid: the output pixel clock, 27 MHz or 74.25 MHz (720p); clk_x5
	// five times it
	input         clk_vid,
	input         clk_x5,
	input         rst,

	output reg [7:0] vga_r, vga_g, vga_b,
	output reg    vga_hs, vga_vs,

	output  [3:0] tmds_p,
	output  [3:0] tmds_n,

	output reg [8:0] dbg_lines = 0    // Mac picture lines per frame (342), for the menu
);

// ------------------------------------------------------------------ frame buffer
(* ram_style = "block", no_rw_check *) reg fb [0:262143];   // (no_rw_check: for yosys, port A's read in a write cycle isn't used)

// writing (clk_sys): each line's pixels at {row, x}; a row is a line of the
// picture, counted from VSYNC*'s fall
reg  [8:0] wx = 0, wy = 0, rows = 0;
reg        de_d = 0, vs_d = 1;
always @(posedge clk_sys) if (pix_en) begin
	de_d <= de_in;
	vs_d <= vs_in;
	wx   <= de_in ? wx + 1'd1 : 9'd0;
	if (de_d && !de_in) begin wy <= wy + 1'd1; rows <= rows + 1'd1; end
	if (vs_d && !vs_in) begin wy <= 0; dbg_lines <= rows; rows <= 0; end
end

// the 15 kHz line buffer's filling (below) reads on this port when the Mac
// isn't writing
wire        fb_we = pix_en && de_in;
wire [17:0] fb_ra;
wire [17:0] fb_aa = fb_we ? {wy, wx} : fb_ra;
reg         fb_qa = 0;
// (0.7.10: a read only when not writing: the block RAMs' NO_CHANGE mode.
// 0.7.9 read in every clock, READ_FIRST, and a READ_FIRST write can be lost
// when the other port, on another clock, reads near the same place: the
// HDMI output reads all the time, so the picture was scrambled.)
always @(posedge clk_sys) begin
	if (fb_we) fb[fb_aa] <= pix;
	else fb_qa <= fb[fb_aa];
end

// ------------------------------------------------------------------ output timing (clk_vid)
reg        m720 = 0;
reg  [1:0] m720_s = 0;
wire [10:0] H_ACT = m720 ? 11'd1280 : 11'd720;
wire [10:0] H_SS  = m720 ? 11'd1390 : 11'd736;
wire [10:0] H_SE  = m720 ? 11'd1430 : 11'd798;
wire [10:0] H_TOT = m720 ? 11'd1650 : 11'd858;
wire  [9:0] V_ACT = m720 ? 10'd720  : 10'd480;
wire  [9:0] V_SS  = m720 ? 10'd725  : 10'd489;
wire  [9:0] V_SE  = m720 ? 10'd730  : 10'd495;
wire  [9:0] V_TOT = m720 ? 10'd750  : 10'd525;
// the picture: 720p 1024 x 684 from (128, 18), 480p 512 x 342 from (104, 69)
wire [10:0] X0 = m720 ? 11'd128 : 11'd104;
wire [10:0] XW = m720 ? 11'd1024 : 11'd512;
wire  [9:0] Y0 = m720 ? 10'd18 : 10'd69;
wire  [9:0] YH = m720 ? 10'd684 : 10'd342;

reg [10:0] h = 0;
reg  [9:0] v = 0;
always @(posedge clk_vid) begin
	m720_s <= {m720_s[0], mode720};
	m720   <= m720_s[1];
	if (h == H_TOT - 1'd1) begin
		h <= 0;
		v <= (v == V_TOT - 1'd1) ? 10'd0 : v + 1'd1;
	end
	else h <= h + 1'd1;
end

// stage 0: the source pixel's address; stage 1: the frame buffer's bit
wire [10:0] dx = h - X0;
wire  [9:0] dy = v - Y0;
wire        in_pic = (h >= X0) && (h < X0 + XW) && (v >= Y0) && (v < Y0 + YH);
wire  [8:0] sx = m720 ? dx[9:1] : dx[8:0];
wire  [8:0] sy = m720 ? dy[9:1] : dy[8:0];
reg         q = 0;
reg         pic0 = 0, pic1 = 0, de0 = 0, de1 = 0, hs0 = 0, hs1 = 0, vs0 = 0, vs1 = 0, odd0 = 0, odd1 = 0;
always @(posedge clk_vid) begin
	q    <= fb[{sy, sx}];
	pic0 <= in_pic;
	de0  <= (h < H_ACT) && (v < V_ACT);
	hs0  <= (h >= H_SS) && (h < H_SE);
	// (CEA-861: the vsync edges coincide with an hsync's leading edge)
	if (h == H_SS) vs0 <= (v >= V_SS) && (v < V_SE);
	odd0 <= m720 & dy[0];
	pic1 <= pic0; de1 <= de0; hs1 <= hs0; vs1 <= vs0; odd1 <= odd0;
end

// the colours of white and black
reg [1:0] tint_s = 0, sl_s = 0;
always @(posedge clk_vid) begin tint_s <= tint; sl_s <= scanlines; end
reg [23:0] c_on, c_off;
always @* begin
	case (tint_s)
		2'd1:    begin c_on = 24'hFFB000; c_off = 24'h140A00; end   // amber
		2'd2:    begin c_on = 24'h33FF66; c_off = 24'h001405; end   // green
		2'd3:    begin c_on = 24'hF2EAD8; c_off = 24'h201C18; end   // paper
		default: begin c_on = 24'hFFFFFF; c_off = 24'h000000; end
	endcase
end
function [7:0] mean(input [7:0] a, input [7:0] b);
	mean = ({1'b0, a} + {1'b0, b}) >> 1;
endfunction
function [7:0] dim(input [7:0] c, input [1:0] s);
	case (s)
		2'd1: dim = c - {2'b00, c[7:2]};
		2'd2: dim = {1'b0, c[7:1]};
		2'd3: dim = {2'b00, c[7:2]};
		default: dim = c;
	endcase
endfunction
wire [23:0] c = q ? c_on : c_off;
wire [23:0] c_mid = {mean(c_on[23:16], c_off[23:16]), mean(c_on[15:8], c_off[15:8]), mean(c_on[7:0], c_off[7:0])};
reg  [23:0] rgb1 = 0;
reg         de2_ = 0, hs2_ = 0, vs2_ = 0;
always @(posedge clk_vid) begin
	rgb1 <= !(de1 && pic1) ? 24'd0 : odd1 ? {dim(c[23:16], sl_s), dim(c[15:8], sl_s), dim(c[7:0], sl_s)} : c;
	de2_ <= de1; hs2_ <= hs1; vs2_ <= vs1;
end

// ------------------------------------------------------------------ 15 kHz RGB
// timing (clk_vid, 27 MHz in this mode): 1716 clocks a line, fields of 263
// lines (the top one, even frame lines, its vsync half a line late) and 262
reg        sel15 = 0, dfl15 = 0, fld = 0, lcb = 0;
reg  [1:0] sel15_s = 0, dfl15_s = 0;
reg [10:0] h15 = 0;
reg  [8:0] v15 = 0;
wire [8:0] VT15 = fld ? 9'd262 : 9'd263;
// the line buffer request for the next line: its Mac line (frame line - 69)
wire       last15 = v15 >= VT15 - 1'd1;
wire [9:0] nfl = last15 ? {9'd0, ~fld} : {v15 + 1'd1, fld};
reg        rq_t = 0, rq_buf = 0;
reg  [9:0] rq_row = 0;
always @(posedge clk_vid) begin
	sel15_s <= {sel15_s[0], rgb15k & ~mode720}; sel15 <= sel15_s[1];
	dfl15_s <= {dfl15_s[0], deflicker};          dfl15 <= dfl15_s[1];
	if (h15 >= 11'd1715) begin
		h15 <= 0;
		if (last15) begin v15 <= 0; fld <= ~fld; end
		else v15 <= v15 + 1'd1;
	end
	else h15 <= h15 + 1'd1;
	// at a line's start: show the buffer just filled, fill the other with
	// the next line's two Mac lines
	if (h15 == 0) begin
		lcb    <= ~lcb;
		rq_buf <= lcb;
		rq_row <= nfl - 10'd69;
		rq_t   <= ~rq_t;
	end
end

// filling (clk_sys): the request's two Mac lines, pixel by pixel, top line
// then the one below; 1024 reads in a line (63.6 us) from the at least 896
// of every 1408 clocks the Mac leaves free (20 a us)
reg  [2:0] rq_s = 0;
reg        f_busy = 0, f_buf = 0, f_ph = 0, f_top = 0;
reg  [8:0] f_row = 0, f_x = 0;
reg        rd_v = 0, rd_ph = 0;
reg  [8:0] rd_x = 0;
(* ram_style = "block" *) reg [1:0] lb [0:1023];          // {top, below} for each pixel, two lines
assign fb_ra = {f_row + {8'd0, f_ph}, f_x};
always @(posedge clk_sys) begin
	rq_s <= {rq_s[1:0], rq_t};
	rd_v <= 0;
	if (rq_s[2] != rq_s[1]) begin
		f_busy <= 1; f_buf <= rq_buf; f_row <= rq_row[8:0]; f_x <= 0; f_ph <= 0;
	end
	else if (f_busy && !fb_we) begin
		// a read now: fb_qa has it next clock
		rd_v <= 1; rd_ph <= f_ph; rd_x <= f_x;
		f_ph <= ~f_ph;
		if (f_ph) begin
			f_x <= f_x + 1'd1;
			if (f_x == 9'd511) f_busy <= 0;
		end
	end
	if (rd_v) begin
		if (!rd_ph) f_top <= fb_qa;
		else lb[{f_buf, rd_x}] <= {f_top, fb_qa};
	end
end

// showing: the picture at frame lines 69..410, clocks 208..1231 (two a pixel)
wire [10:0] dx15 = h15 - 11'd208;
wire  [9:0] fl15 = {v15, fld};
wire  [9:0] row15 = fl15 - 10'd69;
reg   [1:0] lq = 0;
reg   [1:0] lvl15 = 0;
reg         p15_0 = 0, p15_1 = 0, bok0 = 0, bok1 = 0, de15_0 = 0, de15_1 = 0, hs15_0 = 0, hs15_1 = 0, vs15_0 = 0, vs15_1 = 0;
reg  [23:0] rgb15 = 0;
reg         de15 = 0, hs15 = 0, vs15 = 0;
always @(posedge clk_vid) begin
	lq     <= lb[{lcb, dx15[9:1]}];
	p15_0  <= (h15 >= 11'd208) && (h15 < 11'd1232) && (fl15 >= 10'd69) && (fl15 < 10'd411);
	bok0   <= row15 != 10'd341;
	de15_0 <= (h15 < 11'd1440) && (v15 < 9'd240);
	hs15_0 <= (h15 >= 11'd1478) && (h15 < 11'd1602);
	if (fld) begin
		if (h15 == 11'd1478) vs15_0 <= (v15 >= 9'd244) && (v15 < 9'd247);
	end
	else if (h15 == 11'd620) vs15_0 <= (v15 >= 9'd245) && (v15 < 9'd248);
	// stage 1: the level (0 off, 1 half, 2/3 on)
	lvl15 <= !p15_0 ? 2'd0 : dfl15 ? {1'b0, lq[1]} + {1'b0, lq[0] & bok0} : {lq[1], lq[1]};
	p15_1 <= p15_0; de15_1 <= de15_0; hs15_1 <= hs15_0; vs15_1 <= vs15_0;
	// stage 2: the colour (black outside the picture: a TV takes its black
	// level from the back porch)
	rgb15 <= !(de15_1 && p15_1) ? 24'd0 : lvl15[1] ? c_on : lvl15[0] ? c_mid : c_off;
	de15 <= de15_1; hs15 <= hs15_1; vs15 <= vs15_1;
end

// the menu's input: the HDMI/VGA picture, or the 15 kHz one
reg  [23:0] rgb_o = 0;
reg         de_o = 0, hs_o = 0, vs_o = 0;
always @(posedge clk_vid) begin
	rgb_o <= sel15 ? rgb15 : rgb1;
	de_o  <= sel15 ? de15  : de2_;
	hs_o  <= sel15 ? hs15  : hs2_;
	vs_o  <= sel15 ? vs15  : vs2_;
end

// ------------------------------------------------------------------ OSD
wire [23:0] rgb2;
wire        de2, hs2, vs2;
osd osd
(
	.clk_sys   (clk_sys),
	.io_osd    (io_osd),
	.io_strobe (io_strobe),
	.io_din    (io_din),
	.clk_video (clk_vid),
	.din       (rgb_o),
	.de_in     (de_o),
	.vs_in     (vs_o),
	.hs_in     (hs_o),
	.dout      (rgb2),
	.de_out    (de2),
	.vs_out    (vs2),
	.hs_out    (hs2),
	.osd_status()
);

// VGA: the 480p signal, syncs negative; or 15 kHz RGB with composite sync
// on HSYNC (inverted in the vsync, so its serrations keep the line timing)
// and VSYNC high, as the Next does in RGB mode.  In 720p mode the VGA
// connector is off (the Next's VGA DAC path is made for clocks around 27 MHz).
always @(posedge clk_vid) begin
	{vga_r, vga_g, vga_b} <= (de2 && !m720) ? rgb2 : 24'd0;
	vga_hs <= m720 ? 1'b1 : sel15 ? ~(hs2 ^ vs2) : ~hs2;
	vga_vs <= (m720 | sel15) ? 1'b1 : ~vs2;
end

// ------------------------------------------------------------------ audio into clk_vid
reg        smp_t = 0;
reg [31:0] smp = 0;
always @(posedge clk_sys) if (pcm_ce) begin smp <= {pcm_l, pcm_r}; smp_t <= ~smp_t; end

reg  [2:0] smp_s = 0;
reg [31:0] smp_pix = 0;
always @(posedge clk_vid) begin
	smp_s <= {smp_s[1:0], smp_t};
	if (smp_s[2] ^ smp_s[1]) smp_pix <= smp;
end

// 48 kHz from 27.000 MHz: add 16, wrap at 9000; from 74.250 MHz (720p):
// wrap at 24750 (both exactly 48000 Hz)
reg [14:0] acc = 0;
reg        audio_ce = 0;
wire [14:0] acc_wrap = m720 ? 15'd24750 : 15'd9000;
always @(posedge clk_vid) begin
	audio_ce <= 0;
	if (acc >= acc_wrap - 15'd16) begin acc <= acc + 15'd16 - acc_wrap; audio_ce <= 1; end
	else acc <= acc + 15'd16;
end

// ------------------------------------------------------------------ TMDS
reg [3:0] rst_pix = 4'hF;
reg       m720_q = 0;
always @(posedge clk_vid or posedge rst)
	if (rst) begin rst_pix <= 4'hF; m720_q <= 0; end
	else begin
		m720_q <= m720;
		// a change of mode resets the transmitter and the serialisers too
		rst_pix <= (m720_q != m720) ? 4'hF : {rst_pix[2:0], 1'b0};
	end

reg [23:0] h_rgb = 0;
reg        h_de = 0, h_hs = 0, h_vs = 0;
always @(posedge clk_vid) begin
	// (15 kHz mode: HDMI keeps the 480p picture, without the menu)
	h_rgb <= sel15 ? (de2_ ? rgb1 : 24'd0) : de2 ? rgb2 : 24'd0;
	h_de  <= sel15 ? de2_ : de2;
	// (wire level: 480p syncs negative, 720p positive)
	h_hs  <= m720 ? hs2 : sel15 ? ~hs2_ : ~hs2;
	h_vs  <= m720 ? vs2 : sel15 ? ~vs2_ : ~vs2;
end

wire [9:0] tmds0, tmds1, tmds2;
// (VIDEO_RATE sizes the audio clock counter: the faster of the two)
hdmi_tx #(.VIDEO_RATE(74.25E6), .VIDEO_RATE_HZ(74250000), .AUDIO_RATE(48000), .VIC(2)) tx
(
	.clk     (clk_vid),
	.vic     (m720 ? 7'd4 : 7'd2),
	.reset   (rst_pix[3]),
	.rgb_in  (h_rgb),
	.de_in   (h_de),
	.hs_in   (h_hs),
	.vs_in   (h_vs),
	.audio_ce(audio_ce),
	.audio_l (smp_pix[31:16]),
	.audio_r (smp_pix[15:0]),
	.dvi_mode(dvi_mode),
	.tmds0   (tmds0),
	.tmds1   (tmds1),
	.tmds2   (tmds2)
);

// serialiser: NEXTMegaCD's (SNESNext 0.29's), the Next core's own scheme:
// the 5x clock shifts two bits a clock into ODDRs.  A change between 480p
// and 720p takes the signal away for 2.3 s, so a monitor settled on one mode
// looks again (a KOORUI otherwise stays black); the word is taken into the
// shift register at a fixed place, three fast clocks after the pixel
// clock's edge.
reg  [1:0] mq_s = 0;
reg        mq_q = 0, mute = 0;
reg [26:0] mute_c = 0;
always @(posedge clk_sys) begin
	mq_s <= {mq_s[0], mode720};
	mq_q <= mq_s[1];
	if (mq_q != mq_s[1]) begin mute <= 1; mute_c <= 0; end
	else if (mute) begin mute_c <= mute_c + 1'd1; if (mute_c == 27'd72000000) mute <= 0; end   // 2.3 s at 31.3 MHz
end
reg ph_t = 0;
always @(posedge clk_vid) ph_t <= ~ph_t;
`ifndef SIM
(* ASYNC_REG = "TRUE" *) reg [1:0] mute_x = 0;
always @(posedge clk_x5) mute_x <= {mute_x[0], mute};
reg       ph_a = 0, ph_b = 0;
reg [2:0] mod5 = 0;
reg [9:0] sh_r = 0, sh_g = 0, sh_b = 0, sh_c = 0;
always @(posedge clk_x5) begin
	ph_a <= ph_t;
	ph_b <= ph_a;
	if (mod5[2]) begin
		mod5 <= 0;
		sh_r <= mute_x[1] ? 10'd0 : tmds2;
		sh_g <= mute_x[1] ? 10'd0 : tmds1;
		sh_b <= mute_x[1] ? 10'd0 : tmds0;
		sh_c <= mute_x[1] ? 10'd0 : 10'b0000011111;
	end
	else begin
		mod5 <= mod5 + 1'd1;
		sh_r <= {2'b00, sh_r[9:2]};
		sh_g <= {2'b00, sh_g[9:2]};
		sh_b <= {2'b00, sh_b[9:2]};
		sh_c <= {2'b00, sh_c[9:2]};
	end
	if (ph_a != ph_b) mod5 <= 3'd4;      // two clocks after the pixel clock's edge: the word is taken on the next
end

wire [1:0] bits [0:3];
assign bits[0] = sh_b[1:0];
assign bits[1] = sh_g[1:0];
assign bits[2] = sh_r[1:0];
assign bits[3] = sh_c[1:0];

genvar i;
generate for (i = 0; i < 4; i = i + 1) begin : ser
	wire qq;
	ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b0), .SRTYPE("ASYNC")) oddr
		(.Q(qq), .C(clk_x5), .CE(1'b1), .D1(bits[i][0]), .D2(bits[i][1]), .R(1'b0), .S(1'b0));
	OBUFDS #(.IOSTANDARD("TMDS_33")) obuf (.I(qq), .O(tmds_p[i]), .OB(tmds_n[i]));
end endgenerate
`else
assign tmds_p = 4'd0;
assign tmds_n = 4'hF;
`endif

endmodule
