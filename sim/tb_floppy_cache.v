`timescale 1ns/1ps
// Test bench for rtl/floppy_cache.v: a model of the control CPU's block
// service (sd_rd -> sd_ack, 256 words, sd_ack low), with an image whose
// byte at offset a is (a ^ (a >> 9) ^ 8'h5A).
module tb;
reg clk = 0; always #16 clk = ~clk;      // ~31 MHz
reg reset = 1;
reg img_mounted = 0;
reg [63:0] img_size = 0;
wire [31:0] sd_lba; wire sd_rd;
reg sd_ack = 0; reg [7:0] sd_buff_addr = 0; reg [15:0] sd_buff_dout = 0; reg sd_buff_wr = 0;
reg [15:0] cyl = 0;
reg [21:0] rd_addr = 0;
reg rd_slot = 0;
wire rd_ok; wire [7:0] rd_data;
reg [21:0] wr_addr = 0; reg [15:0] wr_data = 0; reg wr_req = 0; wire wr_ack;
reg [21:0] fetch_addr = 0; reg fetch_req = 0; wire fetch_ack; wire [15:0] fetch_data;
reg wr_busy = 0;
wire done; wire [63:0] loaded_size; wire ro; wire media_ds; wire busy;

floppy_cache dut(
	.clk_sys(clk), .reset(reset), .img_mounted(img_mounted), .img_size(img_size), .img_readonly(1'b0), .eject(1'b0),
	.sd_lba(sd_lba), .sd_rd(sd_rd), .sd_ack(sd_ack), .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout), .sd_buff_wr(sd_buff_wr),
	.cyl(cyl), .rd_addr(rd_addr), .rd_slot(rd_slot), .rd_ok(rd_ok), .rd_data(rd_data),
	.wr_addr(wr_addr), .wr_data(wr_data), .wr_req(wr_req), .wr_ack(wr_ack),
	.fetch_addr(fetch_addr), .fetch_req(fetch_req), .fetch_ack(fetch_ack), .fetch_data(fetch_data), .wr_busy(wr_busy),
	.done(done), .loaded_size(loaded_size), .readonly_latched(ro), .media_ds(media_ds), .busy(busy));

function [7:0] img_byte(input [21:0] a); img_byte = a[7:0] ^ a[16:9] ^ 8'h5A; endfunction

// the block service: like disks.c, the first byte of each word in its low half
integer blocks_served = 0;
reg [31:0] lba;
integer w;
always begin
	@(posedge clk);
	if (sd_rd && !sd_ack) begin
		lba = sd_lba;
		repeat (20) @(posedge clk);
		sd_ack <= 1;
		@(posedge clk);
		for (w = 0; w < 256; w = w + 1) begin
			sd_buff_addr <= w;
			sd_buff_dout <= { img_byte({lba[12:0], w[7:0], 1'b1}), img_byte({lba[12:0], w[7:0], 1'b0}) };
			sd_buff_wr <= 1;
			@(posedge clk);
			sd_buff_wr <= 0;
			@(posedge clk);
		end
		sd_ack <= 0;
		blocks_served = blocks_served + 1;
		wait (!sd_rd);
	end
end

integer errors = 0;
task check(input cond, input [8*48-1:0] what);
	begin if (!cond) begin errors = errors + 1; $display("FAIL: %0s (t=%0t)", what, $time); end end
endtask

// a read slot: 4 clocks, the byte taken in the last one (as the drive does)
reg got_ok; reg [7:0] got;
task slot(input [21:0] a);
	begin
		rd_addr <= a; rd_slot <= 1;
		@(posedge clk); @(posedge clk); @(posedge clk);
		got_ok = rd_ok; got = rd_data;
		@(posedge clk); rd_slot <= 0;
		repeat (12) @(posedge clk);
	end
endtask

integer i, ok_seen;
initial begin
	$dumpfile("tb.vcd"); $dumpvars(0, tb);
	repeat (5) @(posedge clk); reset <= 0;
	// mount an 800K image
	img_size <= 64'd819200; img_mounted <= 1; @(posedge clk); img_mounted <= 0;
	wait (done); @(posedge clk);
	check(media_ds == 1, "no MDB: double-sided");
	check(loaded_size == 64'd819200, "size latched");
	check(blocks_served == 1, "only block 2 read at mount");

	// head on cylinder 1 (blocks 24..47): not held yet
	cyl <= {11'd24, 5'd24};
	slot(22'd24*512 + 5);
	check(!got_ok, "no ack before the fill");
	wait (!busy && dut.valid);
	check(blocks_served == 25, "24 blocks filled");
	for (i = 0; i < 40; i = i + 1) begin
		slot(22'd24*512 + i*301);
		check(got_ok, "ack in the cylinder");
		check(got == img_byte(22'd24*512 + i*301), "byte in the cylinder");
	end
	// the last byte of the cylinder
	slot(22'd48*512 - 1);
	check(got_ok && got == img_byte(22'd48*512 - 1), "last byte");

	// a write, then the writer's fetch of it
	@(posedge clk); wr_addr <= 22'd30*512 + 10; wr_data <= 16'hBEEF; wr_req <= 1;
	wait (wr_ack); @(posedge clk); wr_req <= 0;
	@(posedge clk); fetch_addr <= 22'd30*512 + 10; fetch_req <= 1;
	wait (fetch_ack); #1; check(fetch_data == 16'hBEEF, "fetch sees the write");
	@(posedge clk); fetch_req <= 0;
	slot(22'd30*512 + 10); check(got_ok && got == 8'hBE, "read sees the write (high byte)");
	slot(22'd30*512 + 11); check(got_ok && got == 8'hEF, "read sees the write (low byte)");

	// head moves to cylinder 0 with the writer busy: no fill until it's done
	wr_busy <= 1;
	cyl <= {11'd0, 5'd24};
	repeat (40000) @(posedge clk);
	check(!busy, "no fill while the writer is busy");
	slot(22'd100); check(!got_ok, "no ack for the old cylinder");
	wr_busy <= 0;
	wait (busy);
	// head moves on to cylinder 2 during the fill: it restarts there
	repeat (3000) @(posedge clk);
	cyl <= {11'd48, 5'd24};
	wait (!busy);
	check(!dut.valid, "fill dropped when the head moved");
	wait (dut.valid && dut.win == {11'd48, 5'd24});
	ok_seen = 0;
	for (i = 0; i < 24; i = i + 1) begin
		slot(22'd48*512 + i*512 + i);
		if (got_ok && got == img_byte(22'd48*512 + i*512 + i)) ok_seen = ok_seen + 1;
	end
	check(ok_seen == 24, "cylinder 2 read correctly");

	// a new disk: the cache is dropped
	img_size <= 64'd409600; img_mounted <= 1; @(posedge clk); img_mounted <= 0;
	wait (done);
	slot(22'd48*512); check(!got_ok, "nothing held after a new mount");

	$display("blocks served %0d, errors %0d", blocks_served, errors);
	$display(errors ? "TEST FAILED" : "TEST PASSED");
	$finish;
end
initial begin #400000000; $display("TIMEOUT"); $finish; end
endmodule
