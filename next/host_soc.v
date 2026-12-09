// NEXTMacPlus control processor: NEXTMegaCD's (SNESNext's, PCENext's,
// AmigaNext's), with the parts the Mac does not use taken out (the Minimig
// host port, CD32, MSU-1, the Mega CD's drive) and in their place what
// MiSTer's ARM side does for the MacPlus core: the keyboard and mouse
// words, the boot ROM download, and the disk images' blocks (hps_io's
// sd_lba / sd_rd / sd_wr / sd_ack / sd_buff_* and img_mounted / img_size).
//
// Memory map
//   0x0000_0000  block RAM (code, data, stack), loaded from fw_?.hex
//   0x1000_0000  peripherals (32-bit registers, see below)
//
// Registers (word index; the firmware's fw/hw.h):
//   0x00 W  [2] OSD select                 0x01 W  an OSD byte/word (osd.v)
//   0x02    SPI data                       0x03 W  SPI control
//   0x04 R  PS/2 channel 0 byte (pops)     0x05 R  PS/2 channel 1 byte
//   0x06 R  Next keyboard bits 31:0        0x07 R  bits 55:32
//   0x0A    PS/2 lines (open drain)        0x0B    UART
//   0x0C W  misc                           0x0D R  joysticks, buttons
//   0x0E R  milliseconds                   0x12 W  status code
//   0x18    SPI burst                      0x1A R  joystick raw
//   0x1B W  video_cfg                      0x1C    core_cfg
//   0x1D R  core_status                    0x1E R  core_status2
//   0x1F R  [0] the last SPI burst failed its CRC
// The Mac:
//   0x0F W  ROM download: word address in the SRAM [20:0]
//   0x10 W  ROM download: a word there (then the address steps)
//   0x11 R  [0] a download word is still on its way
//   0x20 W  a key: [9] pressed, [8] extended (E0), [7:0] PS/2 set 2 code
//   0x21 W  the mouse: [23:16] Y, [15:8] X, [7:0] PS/2 packet byte 0
//   0x22 R  disk requests: [15:8] write, [7:0] read, a bit per slot
//   0x23 W  [2:0] slot, [8] ack (the transfer's start, with the buffer's
//           address 0; 0 ends it)
//   0x24 R  the slot's block number (lba)
//   0x25 W  a word into the slot's buffer;  R  a word out of it (both step
//           the buffer's address)
//   0x26 W  [2:0] slot, [8] read only: the image (size: 0x27) is mounted
//   0x27 W  the image's size in bytes (0 = none)
//   0x28 R  the drives' state (core_status3)
//   0x29 W  the Mac's clock: Unix seconds
//   0x2A W  [1:0] pull {SDA, SCL} low;  R  [1:0] {SDA, SCL}: the Next's RTC (I2C)
// The configuration flash's quad reads (0.7, flash_qread.v; NEXTSNES's
// "Akiko" registers):
//   0x13 W  AK_CS    0x14 W/R  AK_DATA (a read steps on)    0x15 R  AK_STATUS
//
// GPL-3.0

module host_soc #(
	parameter RAM_WORDS = 12288,      // 48 KB
	parameter MS_DIV    = 31333,      // clk / 1 kHz - 1
	parameter UART_DIV  = 271,        // clk / 115200 - 1
	parameter STACK     = 32'h0000_C000
)(
	input             clk,
	input             reset,

	// OSD
	output reg        io_osd = 0,
	output reg        io_strobe = 0,
	output reg [15:0] io_din = 0,

	// SD card (SPI)
	output reg        sd_cs_n = 1,
	output reg        sd_card = 0,       // which SD card sd_cs_n selects: 0 = SD0, 1 = SD1
	output reg        sd_flash = 0,      // 1: sd_cs_n selects the configuration flash instead
	output reg        sd_sclk = 0,
	output reg        sd_mosi = 1,
	input             sd_miso,

	// PS/2 (two channels), open drain
	input       [1:0] i2c_in,       // 0.7.6: {SDA, SCL} of the Next's RTC (I2C, bit-banged)
	output reg  [1:0] i2c_low = 0,  // 0x2A W: 1 pulls the line low
	input       [1:0] ps2_clk_in,
	input       [1:0] ps2_dat_in,
	output reg  [1:0] ps2_clk_low = 0,
	output reg  [1:0] ps2_dat_low = 0,

	// Next membrane keyboard, joysticks, buttons
	input      [55:0] keyb_matrix,
	input       [5:0] joy_l,
	input       [5:0] joy_r,
	input       [2:0] buttons,      // {reset, multiface, divmmc}, 1 = pressed
	input      [23:0] joy_raw,

	output reg        uart_tx = 1,
	output reg  [7:0] post_code = 0,
	output            trap,
	output reg  [7:0] misc = 0,
	output reg [15:0] video_cfg = 16'h4000,
	output reg [31:0] core_cfg = 0,
	input      [31:0] core_status,
	input      [31:0] core_status2,
	input      [31:0] core_status3,

	// ROM download (MiSTer's ioctl): a word to an SRAM word address
	output reg        dl_req_t = 0,
	input             dl_ack_t,
	output reg [20:0] dl_addr = 0,
	output reg [15:0] dl_data = 0,

	// keyboard and mouse (hps_io's ps2_key, ps2_mouse)
	output reg [10:0] mac_key = 0,
	output reg [24:0] mac_mouse = 0,
	output reg [32:0] timestamp = 0,

	// disk images (hps_io's block interface; 6 slots)
	input       [5:0] blk_rd,
	input       [5:0] blk_wr,
	input     [191:0] blk_lba,       // 32 bits a slot
	output      [5:0] blk_ack,
	output reg  [7:0] buff_addr = 0,
	output reg [15:0] buff_dout = 0,
	output reg        buff_wr = 0,
	input      [95:0] buff_din,      // 16 bits a slot
	output reg  [5:0] img_mounted = 0,
	output reg [31:0] img_size = 0,
	output reg        img_readonly = 0,

	// the flash's quad reads (flash_qread.v)
	output reg  [3:0] ak_cs = 0,
	output reg        ak_wr = 0,
	output reg        ak_rd = 0,
	output reg [15:0] ak_din = 0,
	input      [15:0] ak_dout,
	input       [6:0] ak_status
);

// ---------------------------------------------------------------- CPU
wire        mem_valid, mem_instr;
reg         mem_ready;
wire [31:0] mem_addr, mem_wdata;
wire  [3:0] mem_wstrb;
reg  [31:0] mem_rdata;

picorv32 #(
	.COMPRESSED_ISA    (1),
	.ENABLE_COUNTERS   (1),
	.ENABLE_COUNTERS64 (0),
	.ENABLE_REGS_16_31 (1),
	.ENABLE_REGS_DUALPORT(1),
	.BARREL_SHIFTER    (0),
	.ENABLE_MUL        (0),
	.ENABLE_FAST_MUL   (1),          // in DSP blocks
	.ENABLE_DIV        (0),          // divisions in software (fw/lib.c)
	.CATCH_MISALIGN    (0),
	.CATCH_ILLINSN     (0),
	.PROGADDR_RESET    (32'h0000_0000),
	.STACKADDR         (STACK)
) cpu (
	.clk       (clk),
	.resetn    (~reset),
	.trap      (trap),
	.mem_valid (mem_valid),
	.mem_instr (mem_instr),
	.mem_ready (mem_ready),
	.mem_addr  (mem_addr),
	.mem_wdata (mem_wdata),
	.mem_wstrb (mem_wstrb),
	.mem_rdata (mem_rdata),
	.mem_la_read(), .mem_la_write(), .mem_la_addr(), .mem_la_wdata(), .mem_la_wstrb(),
	.pcpi_valid(), .pcpi_insn(), .pcpi_rs1(), .pcpi_rs2(),
	.pcpi_wr(1'b0), .pcpi_rd(32'd0), .pcpi_wait(1'b0), .pcpi_ready(1'b0),
	.irq(32'd0), .eoi(),
	.trace_valid(), .trace_data()
);

// ---------------------------------------------------------------- RAM
// banks of 1K x 32, one block RAM each, loaded from fw_a.hex, fw_b.hex, ...
wire        sel_ram = (mem_addr[31:28] == 4'h0);
wire        sel_io  = (mem_addr[31:28] == 4'h1);
reg  [31:0] ram_q;
reg         ram_ack = 0;
wire        ram_wr  = mem_valid & sel_ram & ~ram_ack & ~mem_ready;

always @(posedge clk) begin
	ram_ack <= 0;
	if (ram_wr) ram_ack <= 1;
end

localparam BANKS = RAM_WORDS / 1024;
wire [31:0] bank_q [0:BANKS-1];
reg   [4:0] bank_sel = 0;
genvar bi;
generate for (bi = 0; bi < BANKS; bi = bi + 1) begin : fwram
	(* ram_style = "block" *) reg [31:0] bram [0:1023];
	reg [31:0] q;
	localparam [7:0] LETTER = 8'd97 + bi;
	initial $readmemh({"fw_", LETTER, ".hex"}, bram);
	wire we = ram_wr && mem_addr[16:12] == bi;
	always @(posedge clk) begin
		if (we & mem_wstrb[0]) bram[mem_addr[11:2]][ 7: 0] <= mem_wdata[ 7: 0];
		if (we & mem_wstrb[1]) bram[mem_addr[11:2]][15: 8] <= mem_wdata[15: 8];
		if (we & mem_wstrb[2]) bram[mem_addr[11:2]][23:16] <= mem_wdata[23:16];
		if (we & mem_wstrb[3]) bram[mem_addr[11:2]][31:24] <= mem_wdata[31:24];
		q <= bram[mem_addr[11:2]];
	end
	assign bank_q[bi] = q;
end endgenerate
always @(posedge clk) bank_sel <= mem_addr[16:12];
always @(*) ram_q = (bank_sel < BANKS) ? bank_q[bank_sel] : 32'd0;

// ---------------------------------------------------------------- PS/2
wire [7:0] ps2_byte [0:1];
wire [1:0] ps2_stb;

// the I2C lines, through a synchroniser
reg [1:0] i2c_s0 = 2'b11, i2c_s = 2'b11;
always @(posedge clk) begin i2c_s0 <= i2c_in; i2c_s <= i2c_s0; end

ps2_rx ps2k (.clk(clk), .ps2_clk(ps2_clk_in[0]), .ps2_dat(ps2_dat_in[0]), .data(ps2_byte[0]), .strobe(ps2_stb[0]));
ps2_rx ps2m (.clk(clk), .ps2_clk(ps2_clk_in[1]), .ps2_dat(ps2_dat_in[1]), .data(ps2_byte[1]), .strobe(ps2_stb[1]));

reg [7:0] fifo [0:1][0:15];
reg [3:0] fifo_wp [0:1];
reg [3:0] fifo_rp [0:1];
initial begin fifo_wp[0] = 0; fifo_wp[1] = 0; fifo_rp[0] = 0; fifo_rp[1] = 0; end

// ---------------------------------------------------------------- timers
reg [31:0] ms = 0;
reg [16:0] ms_div = 0;
always @(posedge clk) begin
	if (ms_div == MS_DIV) begin ms_div <= 0; ms <= ms + 1'd1; end
	else ms_div <= ms_div + 1'd1;
end

// ---------------------------------------------------------------- SPI
// The flash guard (as NEXTMegaCD's): a program or erase of the configuration
// flash below 0x01100000 (the Next's own firmware and cores) is refused.
reg  [1:0] fl_n = 0;
reg        fl_wr = 0;
wire [7:0] fl_b = mem_wdata[7:0];
wire       fl_cmd_wr = (fl_b == 8'h12) | (fl_b == 8'h21) | (fl_b == 8'hDC);
wire       fl_cmd_ok = fl_cmd_wr | (fl_b == 8'h9F) | (fl_b == 8'h05) | (fl_b == 8'h15) | (fl_b == 8'h13) | (fl_b == 8'hFF) |
                       (fl_b == 8'h06) | (fl_b == 8'h04);
wire       fl_bad = (fl_n == 2'd0 && !fl_cmd_ok) | (fl_wr && fl_n == 2'd1 && fl_b != 8'h01) | (fl_wr && fl_n == 2'd2 && fl_b < 8'h10);

reg  [7:0] spi_div = 8'd39;        // 31.3 / (2*(39+1)) ~ 392 kHz
reg  [7:0] spi_cnt = 0;
reg  [7:0] spi_sr = 0;
reg  [3:0] spi_bits = 0;
reg        spi_busy = 0;

// SPI burst receive (SD data blocks): 0xFF bytes clocked out back to back,
// packed into 32-bit words (first byte in bits 7:0) read from register 0x18
reg  [9:0] burst_n = 0;
reg  [1:0] bidx = 0;
reg [31:0] bacc = 0, bout = 0;
reg        bout_v = 0, bpend = 0;
reg [15:0] bcrc = 0;

// ---------------------------------------------------------------- UART (115200 8N1)
reg  [9:0] uart_sr = 10'h3FF;
reg  [3:0] uart_n = 0;
reg  [9:0] uart_div = 0;
wire       uart_busy = (uart_n != 0);

// ---------------------------------------------------------------- disks
reg  [2:0] blk_slot = 0;
reg        blk_on = 0;
reg        buff_step = 0;
assign blk_ack = blk_on ? (6'd1 << blk_slot) : 6'd0;
wire [31:0] lba_sel  = blk_lba[blk_slot * 32 +: 32];
wire [15:0] din_sel  = buff_din[blk_slot * 16 +: 16];

// ---------------------------------------------------------------- bus
wire [5:0] reg_a = mem_addr[7:2];
reg        io_ack = 0;
reg [31:0] mem_rdata_io = 0;

integer ch;

reg dl_ack_d = 0;
always @(posedge clk) begin
	io_ack    <= 0;
	// a download word taken: the address steps on
	dl_ack_d <= dl_ack_t;
	if (dl_ack_t != dl_ack_d) dl_addr <= dl_addr + 21'd1;
	io_strobe <= 0;
	buff_wr   <= 0;
	ak_wr     <= 0;
	ak_rd     <= 0;
	img_mounted <= 0;
	if (buff_step) begin buff_addr <= buff_addr + 8'd1; buff_step <= 0; end

	// PS/2 receive into FIFOs
	for (ch = 0; ch < 2; ch = ch + 1)
		if (ps2_stb[ch] && (fifo_wp[ch] + 4'd1) != fifo_rp[ch]) begin
			fifo[ch][fifo_wp[ch]] <= ps2_byte[ch];
			fifo_wp[ch] <= fifo_wp[ch] + 4'd1;
		end

	// SPI engine (mode 0); the card's bit is taken as the clock falls again
	if (spi_busy) begin
		if (spi_cnt == spi_div) begin
			spi_cnt <= 0;
			if (!sd_sclk) sd_sclk <= 1;
			else begin
				sd_sclk <= 0;
				spi_sr  <= {spi_sr[6:0], sd_miso};
				if (bpend) bcrc <= {bcrc[14:0], 1'b0} ^ ((bcrc[15] ^ sd_miso) ? 16'h1021 : 16'h0000);
				if (spi_bits == 4'd7) spi_busy <= 0;
				else begin
					spi_bits <= spi_bits + 4'd1;
					sd_mosi  <= spi_sr[6];
				end
			end
		end
		else spi_cnt <= spi_cnt + 8'd1;
	end

	// burst: capture the finished byte, start the next one
	if (bpend && !spi_busy) begin
		bpend <= 0;
		if (bidx == 2'd3 || burst_n == 0) begin
			bout   <= (bidx == 2'd0) ? {24'd0, spi_sr} :
			          (bidx == 2'd1) ? {16'd0, spi_sr, bacc[7:0]} :
			          (bidx == 2'd2) ? {8'd0, spi_sr, bacc[15:0]} : {spi_sr, bacc[23:0]};
			bout_v <= 1;
			bidx   <= 0;
		end
		else begin
			bacc[bidx*8 +: 8] <= spi_sr;
			bidx <= bidx + 2'd1;
		end
	end
	else if (!bpend && !spi_busy && burst_n != 0 && (!bout_v || (bidx != 2'd3 && burst_n != 10'd1))) begin
		spi_sr <= 8'hFF; sd_mosi <= 1'b1;
		spi_bits <= 0; spi_cnt <= 0; spi_busy <= 1;
		bpend <= 1;
		burst_n <= burst_n - 10'd1;
	end

	// UART
	if (uart_busy) begin
		if (uart_div == UART_DIV) begin
			uart_div <= 0;
			uart_tx  <= uart_sr[0];
			uart_sr  <= {1'b1, uart_sr[9:1]};
			uart_n   <= uart_n - 4'd1;
		end
		else uart_div <= uart_div + 1'd1;
	end

	// a register access (a read of 0x18 waits for a burst word, a download
	// word for the last one to be taken)
	if (mem_valid & sel_io & ~io_ack & ~mem_ready & ~(~|mem_wstrb & (reg_a == 6'h18) & ~bout_v) &
	    ~(|mem_wstrb & (reg_a == 6'h10) & (dl_req_t != dl_ack_t))) begin
		if (|mem_wstrb) begin
			case (reg_a)
				6'h00: io_osd <= mem_wdata[2];
				6'h01: begin io_din <= mem_wdata[15:0]; io_strobe <= 1; end
				6'h02: if (!spi_busy) begin
				           if (sd_flash && !sd_cs_n && fl_bad) sd_cs_n <= 1;
				           else begin
				               spi_sr <= mem_wdata[7:0]; sd_mosi <= mem_wdata[7];
				               spi_bits <= 0; spi_cnt <= 0; spi_busy <= 1;
				               if (fl_n != 2'd3) fl_n <= fl_n + 2'd1;
				               if (fl_n == 2'd0) fl_wr <= fl_cmd_wr;
				           end
				       end
				6'h03: begin sd_cs_n <= mem_wdata[0]; sd_card <= mem_wdata[1]; sd_flash <= mem_wdata[2]; spi_div <= mem_wdata[15:8]; fl_n <= 0; fl_wr <= 0; end
				6'h0A: {ps2_dat_low, ps2_clk_low} <= mem_wdata[3:0];
				6'h0B: if (!uart_busy) begin uart_sr <= {1'b1, mem_wdata[7:0], 1'b0}; uart_n <= 4'd10; uart_div <= 0; end
				6'h0C: misc <= mem_wdata[7:0];
				6'h0F: dl_addr <= mem_wdata[20:0];
				6'h10: begin dl_data <= mem_wdata[15:0]; dl_req_t <= ~dl_req_t; end
				6'h12: post_code <= mem_wdata[7:0];
				6'h18: begin burst_n <= mem_wdata[9:0]; bidx <= 0; bout_v <= 0; bcrc <= 0; end
				6'h1B: video_cfg <= mem_wdata[15:0];
				6'h1C: core_cfg <= mem_wdata;
				6'h20: mac_key <= {~mac_key[10], mem_wdata[9:0]};
				6'h21: mac_mouse <= {~mac_mouse[24], mem_wdata[23:0]};
				6'h23: begin blk_slot <= mem_wdata[2:0]; blk_on <= mem_wdata[8]; buff_addr <= 0; end
				6'h25: begin buff_dout <= mem_wdata[15:0]; buff_wr <= 1; buff_step <= 1; end
				6'h26: begin img_readonly <= mem_wdata[8]; img_mounted <= 6'd1 << mem_wdata[2:0]; end
				6'h27: img_size <= mem_wdata;
				6'h29: timestamp <= {~timestamp[32], mem_wdata};
				6'h2A: i2c_low <= mem_wdata[1:0];
				6'h13: ak_cs <= mem_wdata[3:0];
				6'h14: begin ak_din <= mem_wdata[15:0]; ak_wr <= 1; end
				default: ;
			endcase
			io_ack <= 1;
		end
		else begin
			case (reg_a)
				6'h02: mem_rdata_io <= {23'd0, spi_busy, spi_sr};
				6'h04: begin
				           mem_rdata_io <= (fifo_rp[0] != fifo_wp[0]) ? {23'd0, 1'b1, fifo[0][fifo_rp[0]]} : 32'd0;
				           if (fifo_rp[0] != fifo_wp[0]) fifo_rp[0] <= fifo_rp[0] + 4'd1;
				       end
				6'h05: begin
				           mem_rdata_io <= (fifo_rp[1] != fifo_wp[1]) ? {23'd0, 1'b1, fifo[1][fifo_rp[1]]} : 32'd0;
				           if (fifo_rp[1] != fifo_wp[1]) fifo_rp[1] <= fifo_rp[1] + 4'd1;
				       end
				6'h06: mem_rdata_io <= keyb_matrix[31:0];
				6'h07: mem_rdata_io <= {8'd0, keyb_matrix[55:32]};
				6'h0A: mem_rdata_io <= {28'd0, ps2_dat_in, ps2_clk_in};
				6'h0B: mem_rdata_io <= {31'd0, uart_busy};
				6'h0D: mem_rdata_io <= {13'd0, buttons, 2'd0, joy_r, 2'd0, joy_l};
				6'h0E: mem_rdata_io <= ms;
				6'h11: mem_rdata_io <= {31'd0, dl_req_t ^ dl_ack_t};
				6'h18: begin mem_rdata_io <= bout; bout_v <= 0; end
				6'h1A: mem_rdata_io <= {8'd0, joy_raw};
				6'h1C: mem_rdata_io <= core_cfg;
				6'h1D: mem_rdata_io <= core_status;
				6'h1E: mem_rdata_io <= core_status2;
				6'h1F: mem_rdata_io <= {31'd0, |bcrc};
				6'h22: mem_rdata_io <= {16'd0, 2'd0, blk_wr, 2'd0, blk_rd};
				6'h24: mem_rdata_io <= lba_sel;
				6'h25: begin mem_rdata_io <= {16'd0, din_sel}; buff_step <= 1; end
				6'h28: mem_rdata_io <= core_status3;
				6'h2A: mem_rdata_io <= {30'd0, i2c_s};
				6'h14: begin mem_rdata_io <= {16'd0, ak_dout}; ak_rd <= 1; end
				6'h15: mem_rdata_io <= {25'd0, ak_status};
				default: mem_rdata_io <= 32'd0;
			endcase
			io_ack <= 1;
		end
	end
end

always @(*) begin
	mem_ready = ram_ack | io_ack;
	mem_rdata = sel_ram ? ram_q : mem_rdata_io;
end

endmodule
