// NEXTMacPlus 0.7.8: video_mac in 480i: line length, field lengths, picture
// position and deflicker.  verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style
// -Wno-BLKANDNBLK -DSIM --top-module tb sim/tb_video_480i.sv next/video_mac.v next/osd.v next/hdmi/*.sv
`timescale 1ns/1ps
module tb;
reg clk = 0; always #18.5 clk = ~clk;
reg clks = 0; always #16 clks = ~clks;
reg dfl = 1;
wire [7:0] r,g,b; wire hs, vs; wire [3:0] tp, tn;
video_mac video(.clk_sys(clks), .pix_en(1'b0), .pix(1'b0), .de_in(1'b0), .vs_in(1'b1),
  .pcm_l(16'd0), .pcm_r(16'd0), .pcm_ce(1'b0), .scanlines(2'd0), .tint(2'd0), .dvi_mode(1'b0),
  .mode720(1'b0), .mode480i(1'b1), .deflicker(dfl), .io_osd(1'b0), .io_strobe(1'b0), .io_din(16'd0),
  .clk_vid(clk), .clk_x5(1'b0), .rst(1'b0), .vga_r(r), .vga_g(g), .vga_b(b), .vga_hs(hs), .vga_vs(vs),
  .tmds_p(tp), .tmds_n(tn), .dbg_lines());
integer i, x, y;
initial begin
  for (y = 0; y < 512; y++) for (x = 0; x < 512; x++)
    video.fb[{y[8:0], x[8:0]}] = (y < 342) && (y == 100 || x == 0 || x == 511);
end
// watch the HDMI-side signals
integer clkn = 0, dex = 0, nline = 0, fields = 0, lines_in_field = 0, hs_last = 0;
integer first_w, last_w, nlvl_mid, nlvl_on;
reg de_q = 0, hs_q = 0, vs_q = 0;
integer fld_at;
always @(posedge clk) begin
  clkn++;
  hs_q <= video.h_hs; vs_q <= video.h_vs; de_q <= video.h_de;
  if (!video.h_hs && hs_q) begin
    if (hs_last && clkn - hs_last != 1716) $display("BAD line len %0d", clkn - hs_last);
    hs_last = clkn; lines_in_field++;
  end
  if (!video.h_vs && vs_q) begin
    $display("vsync fall: fld=%0d v=%0d h=%0d, lines since last %0d, DE lines %0d", video.fld, video.v, video.h, lines_in_field, nline);
    lines_in_field = 0; nline = 0; fields++;
    if (fields == 6) dfl = 0;
    if (fields == 10) $finish;
  end
  if (video.h_de && !de_q) begin dex = 0; first_w = -1; last_w = -1; nlvl_mid = 0; nlvl_on = 0; fld_at = video.fld; end
  if (video.h_de) begin
    if (video.h_rgb[23:16] != 0) begin if (first_w < 0) first_w = dex; last_w = dex; end
    if (video.h_rgb[23:16] == 8'h7F) nlvl_mid++;
    if (video.h_rgb[23:16] == 8'hFF) nlvl_on++;
    dex++;
  end
  if (!video.h_de && de_q) begin
    if (fields >= 2 && (nline < 3 || (nline >= 32 && nline <= 36) || (nline >= 82 && nline <= 86) || (nline >= 203 && nline <= 207) || nline > 237))
      $display("f%0d fld%0d DE line %0d (frame %0d) w=%0d first=%0d last=%0d on=%0d mid=%0d", fields, fld_at, nline, 2*nline+fld_at, dex, first_w, last_w, nlvl_on, nlvl_mid);
    nline++;
  end
end
endmodule
