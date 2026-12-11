// NEXTMacPlus 0.7.10: video_mac's 15 kHz RGB path with a Mac raster writing the
// frame buffer: field lengths, picture position, deflicker, every pixel checked, no line buffer overrun,
// HDMI 480p alongside.  verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style
// -Wno-BLKANDNBLK -DSIM --top-module tb sim/tb_video_15k.sv next/video_mac.v next/osd.v next/hdmi/*.sv
`timescale 1ns/1ps
module tb;
reg clk = 0; always #18.518 clk = ~clk;      // 27 MHz
reg clks = 0; always #15.957 clks = ~clks;   // 31.33 MHz
reg dfl = 1;
reg pix_en = 0; reg [9:0] mx = 0; reg [8:0] my = 0;
wire de_in = mx < 512 && my < 342;
wire vs_in = !(my >= 350 && my < 354);
function automatic bit pat(input [9:0] x, input [8:0] y); reg [31:0] t; t = x * 32'd2654435761 ^ y * 32'd40503 ^ (x >> 3) * 32'd97 ^ y*y; return t[13] ^ t[7]; endfunction
wire pix = pat(mx, my);
always @(posedge clks) begin
  pix_en <= ~pix_en;
  if (pix_en) begin if (mx == 703) begin mx <= 0; my <= (my == 369) ? 0 : my + 1; end else mx <= mx + 1; end
end
wire [7:0] r,g,b; wire hs, vs; wire [3:0] tp, tn;
video_mac video(.clk_sys(clks), .pix_en(pix_en), .pix(pix), .de_in(de_in), .vs_in(vs_in),
  .pcm_l(16'd0), .pcm_r(16'd0), .pcm_ce(1'b0), .scanlines(2'd0), .tint(2'd0), .dvi_mode(1'b0),
  .mode720(1'b0), .rgb15k(1'b1), .deflicker(dfl), .io_osd(1'b0), .io_strobe(1'b0), .io_din(16'd0),
  .clk_vid(clk), .clk_x5(1'b0), .rst(1'b0), .vga_r(r), .vga_g(g), .vga_b(b), .vga_hs(hs), .vga_vs(vs),
  .tmds_p(tp), .tmds_n(tn), .dbg_lines());
integer hl=0, hc=0, hdl=0; reg hdq=0, hvq=0;
always @(posedge clk) begin hdq<=video.h_de; hvq<=video.h_vs; if(video.h_de&&!hdq) hdl++; if(video.h_de) hc++; if(!video.h_vs && hvq) begin $display("HDMI frame: %0d DE lines, %0d DE clocks", hdl, hc); hdl=0; hc=0; end end
always @(posedge clks) if (video.rq_s[2] != video.rq_s[1] && video.f_busy) $display("OVERRUN at %t", $time);
integer clkn = 0, dex = 0, nline = 0, fields = 0, lif = 0, hs_last = 0;
integer first_w, last_w, nmid, non; integer errs = 0;
reg de_q = 0, hs_q = 0, vs_q = 0; integer fld_at;
always @(posedge clk) begin
  clkn++;
  hs_q <= video.hs_o; vs_q <= video.vs_o; de_q <= video.de_o;
  if (video.hs_o && !hs_q) begin
    if (hs_last && clkn - hs_last != 1716) $display("BAD line len %0d", clkn - hs_last);
    hs_last = clkn; lif++;
  end
  if (video.vs_o && !vs_q) begin
    $display("vsync: fld=%0d v=%0d h=%0d, lines %0d, DE lines %0d", video.fld, video.v15, video.h15, lif, nline);
    lif = 0; nline = 0; fields++;
    if (fields == 7) dfl = 0;
    if (fields == 11) begin $display("errors %0d", errs); $finish; end
  end
  if (video.de_o && !de_q) begin dex = 0; first_w = -1; last_w = -1; nmid = 0; non = 0; fld_at = video.fld; end
  if (video.de_o) begin
    if (video.rgb_o[23:16] != 0) begin if (first_w < 0) first_w = dex; last_w = dex; end
    if (video.rgb_o[23:16] == 8'h7F) nmid++;
    if (video.rgb_o[23:16] == 8'hFF) non++;
    dex++;
  end
  if (video.de_o && fields >= 3) begin : chk
    integer L, r, x, e; reg [7:0] got;
    L = 2*nline + fld_at; r = L - 69; x = dex - 1; got = video.rgb_o[23:16];
    if (r >= 0 && r < 342 && x >= 208 && x < 1232) begin
      e = dfl ? (pat((x-208)/2, r) + ((r < 341) ? pat((x-208)/2, r+1) : 0)) * 2 : pat((x-208)/2, r) * 4;
      if ((e == 0 && got != 0) || (e == 2 && got != 8'h7F) || (e == 4 && got != 8'hFF)) begin errs++; if (errs < 10) $display("MISMATCH f%0d L=%0d x=%0d got %h exp %0d", fields, L, x, got, e); end
    end
  end
  if (!video.de_o && de_q) begin
    if (fields >= 3 && (nline == 34 || nline == 35 || nline == 84 || nline == 85 || nline == 120 || nline == 204 || nline == 205))
      $display("f%0d fld%0d line %0d (frame %0d) w=%0d first=%0d last=%0d on=%0d mid=%0d", fields, fld_at, nline, 2*nline+fld_at, dex, first_w, last_w, non, nmid);
    nline++;
  end
end
endmodule
