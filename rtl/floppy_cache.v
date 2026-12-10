// NEXTMacPlus: a floppy's track cache, in place of floppy_loader.v.
//
// MiSTer's core copies the whole image into SDRAM at mount and serves the
// drive from there.  Here the image stays on the SD card and only the
// cylinder under the head (both sides: at most 24 blocks, 12 KB) is held, in
// block RAM, so the Next's 4 MB SRAM is left for the Mac's memory.
//
// - At a mount, block 2 (the Master Directory Block) is read for the
//   medium's sidedness, as floppy_loader.v does; `done` then says the disk
//   is in.
// - When the head settles on a cylinder that isn't held (dskCyl from the
//   track encoder, still for SETTLE clocks), the cylinder is read in, block
//   by block, over the slot's hps block protocol.  If the head moves on
//   during a fill, the fill starts again at the new cylinder after the block
//   in hand.
// - Until a fill is complete the drive's read slot isn't acknowledged: the
//   drive then gets no bytes (floppy.v only takes a non-zero byte), so the
//   Mac sees a spinning disk with nothing under the head yet, and its driver
//   retries, as it would on a real drive after a seek.
// - Writes from floppy_write_committer.v land in the cache (the head is on
//   the cylinder it writes), and floppy_sd_writer.v fetches the sector from
//   here to write it to the card.  A fill never starts while the writer has
//   sectors queued, so a written sector is always on the card before the
//   cache lets it go.
//
// Words are kept as the SDRAM had them: the image's first byte of each pair
// in bits 15:8.
//
// GPL-3.0
module floppy_cache
(
	input             clk_sys,
	input             reset,

	input             img_mounted,  // this slot's one-shot mount pulse
	input      [63:0] img_size,     // valid at img_mounted
	input             img_readonly, // valid at img_mounted
	input             eject,        // the Mac ejected the disk

	output reg [31:0] sd_lba,
	output reg        sd_rd,
	input             sd_ack,
	input       [7:0] sd_buff_addr,
	input      [15:0] sd_buff_dout,
	input             sd_buff_wr,

	// the drive
	input      [15:0] cyl,          // {first block, blocks} of the head's cylinder
	input      [21:0] rd_addr,      // image byte the drive wants
	input             rd_slot,      // the drive's read slot (addrController_top.v)
	output            rd_ok,        // ... acknowledged: rd_data is the byte
	output      [7:0] rd_data,

	// floppy_write_committer.v
	input      [21:0] wr_addr,      // image byte offset, word-aligned
	input      [15:0] wr_data,
	input             wr_req,
	output reg        wr_ack,

	// floppy_sd_writer.v
	input      [21:0] fetch_addr,
	input             fetch_req,
	output reg        fetch_ack,
	output     [15:0] fetch_data,
	input             wr_busy,      // the writer has sectors queued

	output reg        done,         // one pulse: the disk is in (sidedness known)
	output reg [63:0] loaded_size,
	output reg        readonly_latched,
	output reg        media_ds,
	output            busy          // reading the card
);

localparam SETTLE = 16'd32000;     // ~1 ms at clk_sys: the head has stopped stepping

// ---------------------------------------------------------------- the cache
reg [15:0] mem [0:6143];           // 24 blocks of 256 words
reg [12:0] ra;
reg [15:0] q;
always @(posedge clk_sys) q <= mem[ra];

reg        we;
reg [12:0] wa;
reg [15:0] wd;
always @(posedge clk_sys) if (we) mem[wa] <= wd;

// ---------------------------------------------------------------- state
reg        present = 0;            // a disk is in
reg [10:0] nblocks;                // the image's blocks
reg        valid = 0;              // the cache holds cylinder win
reg [15:0] win;                    // {first block, blocks} held
reg [15:0] fill_cyl;               // the cylinder being read in
reg  [4:0] fill_n;                 // its block in hand
reg [15:0] stable = 0;
reg [15:0] cyl_d;

localparam IDLE = 3'd0, MDB_REQ = 3'd1, MDB_ACK = 3'd2, MDB_DATA = 3'd3,
           F_REQ = 3'd4, F_ACK = 3'd5, F_DATA = 3'd6, DONE_P = 3'd7;
reg  [2:0] state = IDLE;
assign busy = state != IDLE;

// block of an image byte, and that block's place in the cache
wire [10:0] win_blk = win[15:5];
wire  [4:0] win_n   = win[4:0];
function [12:0] word_of(input [21:0] a);
	reg [10:0] b;
	begin
		b = a[19:9] - win_blk;
		word_of = { b[4:0], a[8:1] };
	end
endfunction
function in_win(input [21:0] a);
	reg [10:0] b;
	begin
		b = a[19:9] - win_blk;
		in_win = valid && (a[21:20] == 2'd0) && (a[19:9] >= win_blk) && (b < {6'd0, win_n});
	end
endfunction

// ---------------------------------------------------------------- reads
// The read port is the drive's, except for the writer's fetch, which takes
// it only outside the drive's slot (so the byte is steady through the slot).
reg  f_busy = 0;
wire f_go = fetch_req && !f_busy && !fetch_ack && !rd_slot;
always @(*) ra = f_go ? word_of(fetch_addr) : word_of(rd_addr);

reg rd_addr0;
always @(posedge clk_sys) rd_addr0 <= rd_addr[0];
assign rd_data    = rd_addr0 ? q[7:0] : q[15:8];
assign rd_ok      = rd_slot && present && valid && (cyl == win) && in_win(rd_addr);
reg [15:0] fetch_q;
assign fetch_data = fetch_q;   // (q has moved back to the drive's byte by the ack)

always @(posedge clk_sys) begin
	fetch_ack <= 1'b0;
	if (reset) f_busy <= 1'b0;
	else if (f_go) f_busy <= 1'b1;
	else if (f_busy) begin fetch_ack <= 1'b1; fetch_q <= q; f_busy <= 1'b0; end
end

// ---------------------------------------------------------------- MDB sniff (floppy_loader.v's)
localparam [15:0] MDB_SIG_MFS = 16'hD2D7;
localparam [15:0] MDB_SIG_HFS = 16'h4244;
localparam [23:0] SIDEDNESS_THRESHOLD = 24'd1200;

wire [15:0] mdb_word = {sd_buff_dout[7:0], sd_buff_dout[15:8]};
wire        mdb_wr   = (state == MDB_DATA) && sd_buff_wr && sd_ack;
reg [15:0] mdb_sig, mdb_nalbk, mdb_absz_h, mdb_absz_l;
reg        mdb_seen;
reg [23:0] vol_blocks, mul_cand;
reg  [6:0] mul_mult;
reg  [2:0] mul_step;
reg        mul_busy;
wire mdb_ok = mdb_seen &&
              ((mdb_sig == MDB_SIG_MFS) || (mdb_sig == MDB_SIG_HFS)) &&
              (mdb_absz_h == 16'd0) && (mdb_absz_l != 16'd0) &&
              (mdb_absz_l[8:0] == 9'd0) && (mdb_nalbk != 16'd0);

always @(posedge clk_sys) begin
	if (reset || img_mounted) begin
		mdb_seen <= 1'b0;
		mul_busy <= 1'b0;
		vol_blocks <= 24'd0;
	end
	else begin
		if (mdb_wr) case (sd_buff_addr)
			8'd0:  mdb_sig    <= mdb_word;
			8'd9:  mdb_nalbk  <= mdb_word;
			8'd10: mdb_absz_h <= mdb_word;
			8'd11: begin mdb_absz_l <= mdb_word; mdb_seen <= 1'b1; end
			default: ;
		endcase
		if (mdb_wr && sd_buff_addr == 8'd11) begin
			vol_blocks <= 24'd0;
			mul_cand   <= {8'd0, mdb_nalbk};
			mul_mult   <= mdb_word[15:9];
			mul_step   <= 3'd0;
			mul_busy   <= 1'b1;
		end
		else if (mul_busy) begin
			if (mul_mult[0]) vol_blocks <= vol_blocks + mul_cand;
			mul_cand <= {mul_cand[22:0], 1'b0};
			mul_mult <= {1'b0, mul_mult[6:1]};
			mul_step <= mul_step + 3'd1;
			if (mul_step == 3'd6) mul_busy <= 1'b0;
		end
	end
end

// ---------------------------------------------------------------- the card, and writes
reg mount_pending = 0;
wire want_fill = present && !(valid && win == cyl) && stable >= SETTLE &&
                 cyl[4:0] != 5'd0 && cyl[15:5] + {6'd0, cyl[4:0]} <= nblocks;
// a committer write outside the cache doesn't hold a fill back (it is waiting for one)
wire wr_hold = wr_req && in_win(wr_addr);

always @(posedge clk_sys) begin
	done   <= 1'b0;
	we     <= 1'b0;
	wr_ack <= 1'b0;

	cyl_d <= cyl;
	if (cyl != cyl_d) stable <= 16'd0;
	else if (stable != 16'hFFFF) stable <= stable + 16'd1;

	if (img_mounted && img_size != 0) mount_pending <= 1'b1;

	// the committer's words, into the cache (never during a fill: wr_hold)
	if (state == IDLE && wr_req && !wr_ack && in_win(wr_addr)) begin
		we <= 1'b1; wa <= word_of(wr_addr); wd <= wr_data;
		wr_ack <= 1'b1;
	end

	if (reset) begin
		state <= IDLE;
		sd_rd <= 1'b0;
		present <= 1'b0;
		valid <= 1'b0;
		mount_pending <= 1'b0;
		media_ds <= 1'b1;
	end
	else if (eject) begin
		present <= 1'b0;
		valid <= 1'b0;
	end
	else case (state)
	IDLE:
		if (mount_pending) begin
			mount_pending    <= 1'b0;
			present          <= 1'b0;
			valid            <= 1'b0;
			loaded_size      <= img_size;
			readonly_latched <= img_readonly;
			nblocks          <= img_size[19:9];
			state            <= MDB_REQ;
		end
		else if (want_fill && !wr_busy && !wr_hold) begin
			valid    <= 1'b0;
			fill_cyl <= cyl;
			fill_n   <= 5'd0;
			state    <= F_REQ;
		end

	// at a mount: block 2, for the sidedness
	MDB_REQ: begin
		sd_lba <= 32'd2;
		sd_rd  <= 1'b1;
		state  <= MDB_ACK;
	end
	MDB_ACK: if (sd_ack) state <= MDB_DATA;
	MDB_DATA: if (!sd_ack) begin
		sd_rd <= 1'b0;
		state <= DONE_P;
	end
	DONE_P: if (!mul_busy) begin
		media_ds <= !mdb_ok || (vol_blocks > SIDEDNESS_THRESHOLD);
		present  <= 1'b1;
		done     <= 1'b1;
		state    <= IDLE;
	end

	// a cylinder, block by block
	F_REQ: begin
		sd_lba <= {21'd0, fill_cyl[15:5] + {6'd0, fill_n}};
		sd_rd  <= 1'b1;
		state  <= F_ACK;
	end
	F_ACK: if (sd_ack) state <= F_DATA;
	F_DATA: begin
		if (sd_buff_wr && sd_ack) begin
			we <= 1'b1;
			wa <= {fill_n, sd_buff_addr};
			wd <= {sd_buff_dout[7:0], sd_buff_dout[15:8]};   // as floppy_loader.v stored it
		end
		if (!sd_ack) begin
			sd_rd <= 1'b0;
			if (mount_pending) state <= IDLE;               // a new disk: start again
			else if (cyl != fill_cyl) begin                  // the head moved on
				valid <= 1'b0;
				state <= IDLE;
			end
			else if (fill_n == fill_cyl[4:0] - 5'd1) begin
				win   <= fill_cyl;
				valid <= 1'b1;
				state <= IDLE;
			end
			else begin
				fill_n <= fill_n + 5'd1;
				state  <= F_REQ;
			end
		end
	end
	default: state <= IDLE;
	endcase
end

endmodule
