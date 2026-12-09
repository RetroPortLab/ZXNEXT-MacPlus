// NEXTMacPlus 0.7: a ROM read of the 68000 from the configuration flash
// (with 4 MB of RAM; see macnext_core.v).  A read starts a 16-bit flash read
// (flash_qread.v's play mode) as it begins; rom_wait holds the 68000's
// DTACK until the word is there (p_done, through a synchroniser) and the
// data controller has taken it in one of the CPU's bus slots (cpu_latch).
// The word itself (flash_qread.v's p_q) goes to the data controller in the
// CPU's slots for as long as the read lasts.
//
// GPL-3.0

module rom_flash
(
	input         clk,            // clk_sys
	input         rom_rd,         // a 68000 read of the ROM, from the flash
	input   [1:0] configROMSize,  // 0 64K, 1 128K, 2 256K
	input  [17:1] cpuAddr,
	input         cpu_latch,      // the data controller takes the bus's word now
	output        rom_wait,
	input         clear,          // 0.7.5: the Mac held in reset: empty the cache (its ROM may change)
	input  [15:0] fl_q,           // flash_qread.v's word
	output [15:0] q,              // the word for the data controller
	output reg    p_tog = 0,      // to flash_qread.v
	output reg [17:0] p_a = 0,
	input         p_done
);

reg       rd_d = 0;
reg [2:0] done_s = 0;
reg       need = 0, mine = 0, ok = 0, lat = 0, chk = 0, hit = 0;

// 0.7.5: a 4 KB cache of ROM words (2K words, direct mapped, a tag each),
// one and a half block RAMs.  A flash read is about 15 clk_sys clocks
// (three times a 16 MHz bus cycle); the ROM's own loops (the SCSI
// Manager's byte loop, QuickDraw, the File Manager) then ran at a third of
// their speed with 4 MB: a 512-byte disk block took 9 ms at 16 MHz.  A
// hit costs nothing: the word is there in the same cycle as from the SRAM.
reg [15:0] cdat [0:2047];
reg  [7:0] ctag [0:2047];
reg [15:0] cq = 0;
reg  [7:0] tq = 0;
reg [10:0] clr = 0;
// a flash read is still under way (p_done not yet back in step with p_tog)
wire      busy = p_tog ^ done_s[2];
// the ROM's byte offset: the address bits the ROM's size covers
wire [17:0] off = {configROMSize == 2'b10 ? cpuAddr[17] : 1'b0,
                   configROMSize != 2'b00 ? cpuAddr[16] : 1'b0,
                   cpuAddr[15:1], 1'b0};
// 0.7.2: a read cut short (the 68000 reset with a ROM read under way, as
// on a restart) leaves its flash read running; the next read now waits for
// it to finish and then starts its own, where 0.7.1 could take the old
// read's word (and its new request was lost, the flash being busy)
wire [10:0] ci = off[11:1];
wire  [7:0] tg = {1'b1, 1'b0, off[17:12]};
reg         c_we = 0;
reg  [10:0] c_wa = 0;
reg  [15:0] c_wd = 0;
reg   [7:0] c_wt = 0;
always @(posedge clk) begin
	cq <= cdat[ci];
	tq <= ctag[ci];
	if (c_we) begin cdat[c_wa] <= c_wd; ctag[c_wa] <= c_wt; end
end
assign q = hit ? cq : fl_q;

always @(posedge clk) begin
	c_we <= 0;
	if (clear) begin
		clr  <= clr + 1'd1;
		c_we <= 1; c_wa <= clr; c_wt <= 8'h00; c_wd <= 16'h0000;
	end
	rd_d   <= rom_rd;
	done_s <= {done_s[1:0], p_done};
	if (!rom_rd) begin
		need <= 0; mine <= 0; ok <= 0; lat <= 0; chk <= 0; hit <= 0;
	end
	else begin
		// first clock: the cache is read at the address; the second: a hit,
		// or a read from the flash (whose word then goes in the cache)
		if (!rd_d) begin chk <= 1; need <= 0; mine <= 0; ok <= 0; lat <= 0; hit <= 0; end
		else if (chk) begin
			chk <= 0;
			if (tq == tg) begin hit <= 1; ok <= 1; end
			else need <= 1;
		end
		else if (need && !busy) begin
			p_a   <= off;
			p_tog <= ~p_tog;
			need  <= 0;
			mine  <= 1;
		end
		else if (mine && !busy) begin
			ok <= 1; mine <= 0;
			if (!clear) begin c_we <= 1; c_wa <= ci; c_wd <= fl_q; c_wt <= tg; end
		end
		if (ok && cpu_latch) lat <= 1;
	end
end
assign rom_wait = rom_rd & ~lat;

endmodule
