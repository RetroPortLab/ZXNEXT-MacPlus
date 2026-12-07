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
	output reg    p_tog = 0,      // to flash_qread.v
	output reg [17:0] p_a = 0,
	input         p_done
);

reg       rd_d = 0;
reg [2:0] done_s = 0;
reg       ok = 0, lat = 0;
// the ROM's byte offset: the address bits the ROM's size covers
wire [17:0] off = {configROMSize == 2'b10 ? cpuAddr[17] : 1'b0,
                   configROMSize != 2'b00 ? cpuAddr[16] : 1'b0,
                   cpuAddr[15:1], 1'b0};
always @(posedge clk) begin
	rd_d   <= rom_rd;
	done_s <= {done_s[1:0], p_done};
	if (rom_rd && !rd_d) begin
		p_a   <= off;
		p_tog <= ~p_tog;
		ok    <= 0;
		lat   <= 0;
	end
	else if (!rom_rd) begin
		ok  <= 0;
		lat <= 0;
	end
	else begin
		if (done_s[2] ^ done_s[1]) ok <= 1;
		if (ok && cpu_latch) lat <= 1;
	end
end
assign rom_wait = rom_rd & ~lat;

endmodule
