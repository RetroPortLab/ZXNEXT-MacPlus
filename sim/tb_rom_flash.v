// NEXTMacPlus 0.7: test bench for the Mac's ROM read from the flash
// (next/rom_flash.v + next/flash_qread.v's play mode) against a model of the
// flash's continuous quad reads.  iverilog -g2012 -o t sim/tb_rom_flash.v
// next/rom_flash.v next/flash_qread.v && vvp t
`timescale 1ps/1ps
module tb;
reg clk_sys = 0, clk_fl = 0;
always #15956 clk_sys = ~clk_sys;     // 31.334 MHz
always #6061  clk_fl  = ~clk_fl;      // 82.5 MHz

// ---- the flash: continuous 4READ4B (address, A5 mode bits, 4 dummies, data)
reg [7:0] mem [0:32'h3FFFF];
localparam [31:0] BASE = 32'h01F40000;
integer i;
initial for (i = 0; i < 32'h40000; i = i + 1) mem[i] = (i * 37 + (i >> 8)) & 8'hFF;
wire       cs_n, sck;
wire [3:0] oe, dout;
reg  [3:0] fl_out = 4'hz;
wire [3:0] dq;
assign dq[0] = oe[0] ? dout[0] : fl_out[0];
assign dq[1] = oe[1] ? dout[1] : fl_out[1];
assign dq[2] = oe[2] ? dout[2] : fl_out[2];
assign dq[3] = oe[3] ? dout[3] : fl_out[3];
integer rise; reg [31:0] fa; integer nib;
always @(negedge cs_n) begin rise = 0; fa = 0; end
always @(posedge cs_n) fl_out = 4'hz;
always @(posedge sck) if (!cs_n) begin
	rise = rise + 1;
	if (rise <= 8) fa = {fa[27:0], dq};
end
always @(negedge sck) if (!cs_n && rise >= 14) begin
	nib = rise - 14;                   // the nibble that goes out now
	#7000 fl_out = nib[0] ? mem[(fa - BASE + nib / 2) & 32'h3FFFF][3:0] : mem[(fa - BASE + nib / 2) & 32'h3FFFF][7:4];
end

// ---- the firmware side: play mode, the address register = BASE
reg  [3:0] ak_cs = 0;
reg        ak_wr = 0;
reg [15:0] ak_din = 0;
wire       p_tog, p_done;
wire [17:0] p_a;
wire [15:0] p_q;
flash_qread fq (.clk_sys(clk_sys), .ak_cs(ak_cs), .ak_wr(ak_wr), .ak_rd(1'b0), .ak_din(ak_din), .ak_dout(), .ak_status(),
	.clk_fl(clk_fl), .q_mode(), .q_cs_n(cs_n), .q_sck(sck), .q_oe(oe), .q_do(dout), .q_di(dq),
	.p_tog(p_tog), .p_a(p_a), .p_q(p_q), .p_done(p_done));

// ---- the Mac side: the bus slots (8 clocks, CPU latch in two of them)
reg  [2:0] ph = 0;
always @(posedge clk_sys) ph <= ph + 1;
wire cpu_latch = (ph == 3) || (ph == 7);
reg        rom_rd = 0;
reg [17:1] addr = 0;
reg  [1:0] rsize = 2;
wire       rom_wait;
wire [15:0] rq;
reg        clear = 1;
rom_flash rf (.clk(clk_sys), .rom_rd(rom_rd), .configROMSize(rsize), .cpuAddr(addr), .cpu_latch(cpu_latch),
	.rom_wait(rom_wait), .clear(clear), .fl_q(p_q), .q(rq), .p_tog(p_tog), .p_a(p_a), .p_done(p_done));
reg [15:0] cpu_data;
always @(posedge clk_sys) if (cpu_latch && rom_rd) cpu_data <= rq;

integer errs = 0, n, waits, maxw = 0, t0, naborts = 0, nhits = 0;
// 0.7.5: addresses from a small pool (so the cache hits), some sharing a
// cache line with another tag
reg [17:1] pool [0:31];
integer pi;
initial for (pi = 0; pi < 32; pi = pi + 1) pool[pi] = pi < 16 ? $urandom : {6'($urandom % 64), pool[pi - 16][11:1]};
reg [17:0] off;
initial begin
	repeat (20) @(posedge clk_sys);
	ak_cs = 15;
	@(posedge clk_sys) begin ak_din = BASE[31:16]; ak_wr = 1; end
	@(posedge clk_sys) begin ak_din = BASE[15:0]; ak_wr = 1; end
	@(posedge clk_sys) ak_wr = 0;
	repeat (2100) @(posedge clk_sys);
	clear = 0;
	for (n = 0; n < 2000; n = n + 1) begin
		repeat (2 + ($urandom % 9)) @(posedge clk_sys);
		@(negedge clk_sys);                // (inputs change between the clock's edges)
		if (n == 1500 || n == 1750) begin clear = 1; repeat (2100) @(posedge clk_sys); clear = 0; end   // (the ROM size changes only with the Mac in reset)
		rsize = n < 1500 ? 2 : (n < 1750 ? 1 : 0);
		// 0.7.2: now and then a read cut short (the 68000 reset mid read)
		if ($urandom % 4 == 0) begin
			addr = $urandom; rom_rd = 1;
			repeat ($urandom % 14) @(posedge clk_sys);
			@(negedge clk_sys) rom_rd = 0;
			repeat (1 + $urandom % 3) @(posedge clk_sys);
			@(negedge clk_sys);
			naborts = naborts + 1;
		end
		addr = ($urandom % 3) ? pool[$urandom % 32] : $urandom;
		rom_rd = 1;
		waits = 0;
		@(posedge clk_sys);
		while (rom_wait) begin @(posedge clk_sys); waits = waits + 1; end
		repeat (2) @(posedge clk_sys);     // the 68000 takes the word a little after DTACK
		@(negedge clk_sys);
		off = {rsize == 2 ? addr[17] : 1'b0, rsize != 0 ? addr[16] : 1'b0, addr[15:1], 1'b0};
		if (cpu_data !== {mem[off], mem[off + 1]}) begin
			errs = errs + 1;
			if (errs < 10) $display("read %0d at %h: got %h, want %h", n, off, cpu_data, {mem[off], mem[off + 1]});
		end
		if (waits > maxw) maxw = waits;
		if (rf.hit) nhits = nhits + 1;
		rom_rd = 0;
	end
	$display("%0d cache hits", nhits);
	$display("%0d reads (and %0d cut short), %0d wrong, longest wait %0d clocks (%0d ns)", n, naborts, errs, maxw, maxw * 32);
	$finish;
end
endmodule
