// NEXTMacPlus core: MiSTer's MacPlus (Plus Too, by Steve Chamberlin; MiST
// port by Till Harbaum; MiSTer port by Sorgelig and others) with the Next's
// I/O.  MacPlus.sv's emu module, made over for the Next: the same Mac, wired
// the same way, with these differences:
//
//   - the 68000 only (fx68k); MiSTer's 68010/68020 choice (TG68K) is left
//     out for room
//   - up to 1 MB of RAM with the ROM in the SRAM, or 4 MB (Plus, SE,
//     512Ke) with the whole SRAM as RAM and the ROM read from the core's
//     slot in the Next's configuration flash (flash_qread.v; 0.7)
//   - two SCSI disks (IDs 6 and 5) and the HD20; no CD-ROM
//   - the SDRAM controller is replaced by the SRAM's (below), on the same
//     bus slots
//   - MiSTer's ARM side (hps_io: the OSD's settings, the ROM download, the
//     disk images' blocks, the keyboard and mouse) is the control CPU,
//     host_soc.v, and its firmware (fw/)
//
// Clock: clk_sys is MiSTer's 31.3344 MHz (clocks_mac.v), four times the
// Mac's 7.8336 MHz CPU clock.
//
// core_cfg (control CPU register 0x1C):
//   [0]    run (0 holds the Mac in reset)
//   [3:1]  model: 0 Plus, 1 SE, 2 512K, 3 128K, 4 512Ke (taken at reset)
//   [5]    16 MHz
//   [6]    floppy writes allowed
//   [10:7] mouse speed (MacPlus.sv's OSD index)
//   [12]   ROM download under way (the CPU reads FFFF meanwhile)
//   [13]   4 MB, the ROM from the flash (taken at reset; the firmware has
//          put the flash in its play mode first)
//
// core_status3 (register 0x28): [1:0] the floppies' motors, [3:2] their
// activity, [5:4] a disk in (int, ext), [7:6] an image being loaded,
// [9:8] being written back
//
// GPL-3.0 (MacPlus.sv: GPL-2.0 or later)

`include "sdram_map.vh"

module macnext_core
(
	input         clk_sys,       // 31.3344 MHz
	input         reset,

	// SRAM
	output reg [20:0] sram_a = 0,
	output reg [15:0] sram_dout = 0,
	output reg    sram_dout_en = 0,
	input  [15:0] sram_din,
	output        sram_ce_n,
	output reg    sram_oe_n = 1,
	output reg    sram_we_n = 1,
	output reg    sram_ub_n = 0,
	output reg    sram_lb_n = 0,

	// SD card
	output        sd_cs_n,
	output        sd_cs1_n,
	output        sd_sclk,
	output        sd_mosi,
	input         sd_miso,

	// PS/2
	input   [1:0] ps2_clk_in,
	input   [1:0] ps2_dat_in,
	output  [1:0] ps2_clk_low,
	output  [1:0] ps2_dat_low,

	// Next keyboard, joysticks, buttons
	output  [7:0] keyb_row_n,
	input   [6:0] keyb_col_n,
	input   [5:0] joy_pins,
	output        joy_sel,
	input   [2:0] buttons_n,
	output        uart_tx,
	input   [1:0] i2c_in,        // {SDA, SCL}: the Next's RTC (0.7.6)
	output  [1:0] i2c_low,       // pulls them low (open drain)

	// video (to video_mac, clk_sys)
	output        vid_pix_en,
	output        vid_pix,
	output        vid_de,
	output        vid_vs,
	output        io_osd,
	output        io_strobe,
	output [15:0] io_din,
	input   [8:0] vid_lines,

	// audio
	output        audio_l,
	output        audio_r,
	output [15:0] pcm_l,
	output [15:0] pcm_r,
	output        pcm_ce,

	output  [7:0] misc,
	output [15:0] video_cfg,

	// the configuration flash: plain SPI on the SD card's engine, or quad
	// reads (flash_qread.v)
	output        flash_cs_n,
	output        flash_sel,
	input         flash_miso,
	input         clk_fl,
	output        fq_mode,
	output        fq_cs_n,
	output        fq_sck,
	output  [3:0] fq_oe,
	output  [3:0] fq_do,
	input   [3:0] fq_di
);

assign sram_ce_n = 1'b0;

// ------------------------------------------------------------------ control CPU
wire [55:0] keyb_matrix;
wire  [5:0] joy_l, joy_r;
wire [31:0] core_cfg;
wire        soc_uart_tx;
wire  [7:0] post_code;
wire        dl_req_t;
reg         dl_ack_t = 0;
wire [20:0] dl_addr;
wire [15:0] dl_data;
wire [10:0] ps2_key;
wire [24:0] ps2_mouse;
wire [32:0] TIMESTAMP;

localparam VDNUM = 6;          // slots: 0/1 SCSI disks (IDs 6/5), 2/3 floppies, 4 (CD: none), 5 the HD20
wire [31:0] sd_lba[VDNUM];
wire  [VDNUM-1:0] sd_rd;
wire  [VDNUM-1:0] sd_wr;
wire  [VDNUM-1:0] sd_ack;
wire        [7:0] sd_buff_addr;
wire       [15:0] sd_buff_dout;
wire       [15:0] sd_buff_din[VDNUM];
wire              sd_buff_wr;
wire  [VDNUM-1:0] img_mounted;
wire       [31:0] img_size32;
wire       [63:0] img_size = {32'd0, img_size32};
wire              img_readonly;
wire       [31:0] core_status3;

reg [2:0] btn_s1 = 0, btn_s2 = 0;
always @(posedge clk_sys) begin btn_s1 <= ~buttons_n; btn_s2 <= btn_s1; end

wire soc_sd_cs_n, soc_sd_card, soc_flash;
assign sd_cs_n  = soc_sd_cs_n |  soc_sd_card | soc_flash;
assign sd_cs1_n = soc_sd_cs_n | ~soc_sd_card | soc_flash;
assign flash_cs_n = soc_sd_cs_n | ~soc_flash;
assign flash_sel  = soc_flash;

wire  [3:0] ak_cs;
wire        ak_wr, ak_rd;
wire [15:0] ak_din, ak_dout;
wire  [6:0] ak_status;

localparam FW_WORDS = 14336;    // 56 KB, 14 block RAMs (fw_a.hex ... fw_n.hex; 0.7.3: 52 KB in 0.7, 48 KB before)
host_soc #(
	.RAM_WORDS(FW_WORDS),
	.MS_DIV   (31333),          // 31.3344 MHz: 31334 clocks a ms
	.UART_DIV (271),            // 272 clocks a bit: 115200 baud
	.STACK    (FW_WORDS * 4)
) soc (
	.clk          (clk_sys),
	.reset        (reset),
	.io_osd       (io_osd),
	.io_strobe    (io_strobe),
	.io_din       (io_din),
	.sd_cs_n      (soc_sd_cs_n),
	.sd_card      (soc_sd_card),
	.sd_flash     (soc_flash),
	.sd_sclk      (sd_sclk),
	.sd_mosi      (sd_mosi),
	.sd_miso      (soc_flash ? flash_miso : sd_miso),
	.ps2_clk_in   (ps2_clk_in),
	.ps2_dat_in   (ps2_dat_in),
	.ps2_clk_low  (ps2_clk_low),
	.ps2_dat_low  (ps2_dat_low),
	.keyb_matrix  (keyb_matrix),
	.joy_l        (joy_l),
	.joy_r        (joy_r),
	.buttons      (btn_s2),
	.joy_raw      ({12'd0, joy_r, joy_l}),
	.uart_tx      (soc_uart_tx),
	.i2c_in       (i2c_in),
	.i2c_low      (i2c_low),
	.post_code    (post_code),
	.trap         (),
	.misc         (misc),
	.video_cfg    (video_cfg),
	.core_cfg     (core_cfg),
	.core_status  ({23'd0, vid_lines}),
	.core_status2 (32'd0),
	.core_status3 (core_status3),
	.dl_req_t     (dl_req_t),
	.dl_ack_t     (dl_ack_t),
	.dl_addr      (dl_addr),
	.dl_data      (dl_data),
	.mac_key      (ps2_key),
	.mac_mouse    (ps2_mouse),
	.timestamp    (TIMESTAMP),
	.blk_rd       (sd_rd),
	.blk_wr       (sd_wr),
	.blk_lba      ({sd_lba[5], sd_lba[4], sd_lba[3], sd_lba[2], sd_lba[1], sd_lba[0]}),
	.blk_ack      (sd_ack),
	.buff_addr    (sd_buff_addr),
	.buff_dout    (sd_buff_dout),
	.buff_wr      (sd_buff_wr),
	.buff_din     ({sd_buff_din[5], sd_buff_din[4], sd_buff_din[3], sd_buff_din[2], sd_buff_din[1], sd_buff_din[0]}),
	.img_mounted  (img_mounted),
	.img_size     (img_size32),
	.img_readonly (img_readonly),
	.ak_cs        (ak_cs),
	.ak_wr        (ak_wr),
	.ak_rd        (ak_rd),
	.ak_din       (ak_din),
	.ak_dout      (ak_dout),
	.ak_status    (ak_status)
);

next_keyb keyb (.clk(clk_sys), .row_n(keyb_row_n), .col_n(keyb_col_n), .matrix(keyb_matrix));

next_joystick #(.SLOT(62667), .STEP(375), .MID(332)) joy   // 2 ms, 12 us at 31.3344 MHz
(
	.clk  (clk_sys),
	.p1(joy_pins[0]), .p2(joy_pins[1]), .p3(joy_pins[2]), .p4(joy_pins[3]), .p6(joy_pins[4]), .p9(joy_pins[5]),
	.md_en(1'b0),
	.sel  (joy_sel),
	.p7   (),
	.joy_l(joy_l),
	.joy_r(joy_r),
	.ext_l(),
	.ext_r()
);
assign uart_tx = soc_uart_tx;

// ------------------------------------------------------------------ settings
reg [31:0] status = 0;
always @(posedge clk_sys) status <= core_cfg;
wire       run          = status[0];
// 16 MHz: switched only between bus cycles (AS high) and on a clk8 phi2
// (busPhase 1), so the 68000's phi1 and phi2 enables still alternate across
// the switch.  0.7 switched at any clock: two phi1s in a row could leave
// fx68k in a bad state (a crash on turning 16 MHz on while the Mac ran).
reg        status_turbo = 0;
always @(posedge clk_sys) if (clk8_en_n && _cpuAS) status_turbo <= status[5];
wire       dio_download = status[12];

// OSD Mouse Speed index -> host counts per Mac count (as MacPlus.sv)
reg [4:0] mouse_div;
always @(*) begin
	case (status[10:7])
		4'd0:  mouse_div = 5'd8;
		4'd8:  mouse_div = 5'd9;
		4'd9:  mouse_div = 5'd10;
		4'd10: mouse_div = 5'd11;
		4'd11: mouse_div = 5'd12;
		4'd12: mouse_div = 5'd13;
		4'd13: mouse_div = 5'd14;
		4'd14: mouse_div = 5'd15;
		4'd15: mouse_div = 5'd16;
		default: mouse_div = {1'b0, status[10:7]};
	endcase
end

reg       status_mem = 0;      // 4 MB, the ROM from the flash
reg [1:0] status_cpu = 0;      // the 68000
reg [2:0] status_model = 0;
reg       n_reset = 0;
always @(posedge clk_sys) begin
	reg [15:0] rst_cnt;

	if (clk8_en_p) begin
		if (reset || !run || ~_cpuReset_o) begin
			rst_cnt <= '1;
			n_reset <= 0;
		end
		else if (rst_cnt) begin
			rst_cnt      <= rst_cnt - 1'd1;
			status_model <= status[3:1];
			status_mem   <= status[13];
		end
		else begin
			n_reset <= 1;
		end
	end
end

// ------------------------------------------------------------------ the Mac (MacPlus.sv)
localparam SCSI_DEVS   = 2;
localparam SCSI_CD_DEV = SCSI_DEVS;   // none
wire cd_enable = 1'b0;

wire [31:0] scsi_sd_lba[SCSI_DEVS];
wire [15:0] scsi_sd_buff_din[SCSI_DEVS];
wire [SCSI_DEVS-1:0] scsi_sd_rd, scsi_sd_wr;
assign sd_lba[0] = scsi_sd_lba[0];
assign sd_lba[1] = scsi_sd_lba[1];
assign sd_lba[4] = 32'd0;
assign sd_buff_din[0] = scsi_sd_buff_din[0];
assign sd_buff_din[1] = scsi_sd_buff_din[1];
assign sd_buff_din[4] = 16'd0;

wire [31:0] dcd_sd_lba;
wire        dcd_sd_rd, dcd_sd_wr;
wire [15:0] dcd_sd_buff_din;
assign sd_lba[5]      = dcd_sd_lba;
assign sd_buff_din[5] = dcd_sd_buff_din;

wire [10:0] audio;
reg  [9:0] snd_ce_div = 0;
reg        snd_ce = 0;
always @(posedge clk_sys) begin
	if (snd_ce_div == 10'd652) begin snd_ce_div <= 0; snd_ce <= 1'b1; end
	else                       begin snd_ce_div <= snd_ce_div + 1'd1; snd_ce <= 1'b0; end
end
assign pcm_ce = snd_ce;

wire signed [15:0] mix_l, mix_r;
cd_mix cd_mix_inst (
	.clk        ( clk_sys              ),
	.ce         ( snd_ce               ),
	.cd_mounted ( 1'b0                 ),
	.mac_in     ( {audio[10:0], 5'b00000} ),
	.cd_l_in    ( 16'sd0               ),
	.cd_r_in    ( 16'sd0               ),
	.cd_vol     ( 2'd0                 ),
	.out_l      ( mix_l                ),
	.out_r      ( mix_r                )
);
assign pcm_l = mix_l;
assign pcm_r = mix_r;
sigma_delta dac_l (.clk(clk_sys), .din(pcm_l), .dout(audio_l));
sigma_delta dac_r (.clk(clk_sys), .din(pcm_r), .dout(audio_r));

// the model's hardware straps
wire [1:0] configROMSize;
wire       scsiPresent;
wire [1:0] configRAMSize;
wire       machineType;
wire [1:0] romSlot;
wire       drive800k;

mac_model mac_model
(
	.model         ( status_model  ),
	.mem_big       ( status_mem    ),
	.configROMSize ( configROMSize ),
	.scsiPresent   ( scsiPresent   ),
	.configRAMSize ( configRAMSize ),
	.machineType   ( machineType   ),
	.romSlot       ( romSlot       ),
	.drive800k     ( drive800k     ),
	.ramSoldered   (               )
);

// serial ports: not connected
wire serialOut, serialRTS;

// interconnects
wire clk8, _cpuReset, _cpuReset_o, _cpuUDS, _cpuLDS, _cpuRW, _cpuAS;
wire clk8_en_p, clk8_en_n;
wire clk16_en_p, clk16_en_n;
wire _cpuVMA, _cpuVPA, _cpuDTACK;
wire E_rising, E_falling;
wire [2:0] _cpuIPL;
wire [2:0] cpuFC;
wire [23:0] cpuAddr;
wire [15:0] cpuDataOut;

wire _romOE;
wire _ramOE, _ramWE;
wire _memoryUDS, _memoryLDS;
wire videoBusControl;
wire dioBusControl;
wire cpuBusControl;
wire [21:0] memoryAddr;
wire [15:0] memoryDataOut;
wire memoryLatch;

wire vid_alt, loadPixels, pixelOut, _hblank, _vblank, de, hsync, vsync;
wire memoryOverlayOn, selectSCSI, selectSCC, selectIWM, selectVIA, selectRAM, selectROM, selectSEOverlay;
wire        scsi_bus_hold;
wire [15:0] dataControllerDataOut;

wire snd_alt;
wire loadSound;
wire snd_advance;

wire dskReadAckInt;               // (the caches' acknowledges, to the drives)
wire [21:0] dskReadAddrInt;
wire dskReadAckExt;
wire [21:0] dskReadAddrExt;
wire dskSlotInt, dskSlotExt;      // each drive's read slot, from the address controller
wire [15:0] dskCylInt, dskCylExt; // each head's cylinder

wire        dskLoadWrEn;
wire        dskLoadSelExt;

wire [21:0] wc_int_wr_addr, wc_ext_wr_addr;
wire        wc_int_wr_req,  wc_ext_wr_req;
wire        wc_int_wr_ack,  wc_ext_wr_ack;
wire [15:0] wc_int_wr_data, wc_ext_wr_data;

wire        wc_int_commit_done,   wc_ext_commit_done;
wire [21:0] wc_int_commit_addr,   wc_ext_commit_addr;
wire [21:0] wr_int_fetch_addr, wr_ext_fetch_addr;
wire        wr_int_fetch_req,  wr_ext_fetch_req;
wire        wr_int_fetch_ack,  wr_ext_fetch_ack;
wire        dskLoadRdEn;

// (the SRAM's disk slot is no longer used: the floppies live on the card and
// in their track caches, floppy_cache.v)
wire        slot3_int_ack, slot3_ext_ack;
wire        ac_fetch_ack_int, ac_fetch_ack_ext;

wire ldr_int_readonly, ldr_ext_readonly;
wire wp_int = ~status[6] | ldr_int_readonly;
wire wp_ext = ~status[6] | ldr_ext_readonly;

wire cpu_wait_hold;
wire rom_wait;                    // a ROM read from the flash is not done yet (below)

// dtack generation in turbo mode
reg  turbo_dtack_en, cpuBusControl_d;
always @(posedge clk_sys) begin
	if (!_cpuReset) begin
		turbo_dtack_en <= 0;
	end
	else begin
		cpuBusControl_d <= cpuBusControl;
		if (_cpuAS) turbo_dtack_en <= 0;
		if (!_cpuAS & ((!cpuBusControl_d & cpuBusControl) | (!selectROM & !selectRAM))) turbo_dtack_en <= 1;
	end
end

assign      _cpuVPA = (cpuFC == 3'b111) ? 1'b0 : ~(!_cpuAS && cpuAddr[23:21] == 3'b111);
assign      _cpuDTACK = ~(!_cpuAS && cpuAddr[23:21] != 3'b111) | (status_turbo & !turbo_dtack_en) | scsi_bus_hold | cpu_wait_hold | rom_wait;

wire        cpu_en_p      = status_turbo ? clk16_en_p : clk8_en_p;
wire        cpu_en_n      = status_turbo ? clk16_en_n : clk8_en_n;

cpu_wait cpu_wait
(
	.clk         ( clk_sys                  ),
	.clk8_en_p   ( clk8_en_p                ),
	.authentic   ( !status_turbo            ),
	.machineType ( machineType              ),
	._vblank     ( _vblank                  ),
	.snd_advance ( snd_advance              ),
	._cpuAS      ( _cpuAS                   ),
	.selectRAM   ( selectRAM                ),
	.selectROM   ( selectROM                ),
	.selectSCSI  ( selectSCSI               ),
	.selectIWM   ( selectIWM                ),
	.selectSCC   ( selectSCC                ),
	.phase       (                          ),
	.display     (                          ),
	.hold        ( cpu_wait_hold            )
);

wire        fx68_rw, fx68_as_n, fx68_uds_n, fx68_lds_n, fx68_E_falling, fx68_E_rising, fx68_vma_n;
wire        fx68_fc0, fx68_fc1, fx68_fc2;
wire [15:0] fx68_dout;
wire [23:1] fx68_a;
wire        fx68_reset_n;

assign _cpuReset_o   = fx68_reset_n;
assign _cpuRW        = fx68_rw;
assign _cpuAS        = fx68_as_n;
assign _cpuUDS       = fx68_uds_n;
assign _cpuLDS       = fx68_lds_n;
assign E_falling     = fx68_E_falling;
assign E_rising      = fx68_E_rising;
assign _cpuVMA       = fx68_vma_n;
assign cpuFC         = {fx68_fc2, fx68_fc1, fx68_fc0};
assign cpuAddr[23:1] = fx68_a;
assign cpuAddr[0]    = 1'b0;
assign cpuDataOut    = fx68_dout;

fx68k fx68k (
	.clk        ( clk_sys ),
	.extReset   ( !_cpuReset ),
	.pwrUp      ( !_cpuReset ),
	.enPhi1     ( cpu_en_p   ),
	.enPhi2     ( cpu_en_n   ),

	.eRWn       ( fx68_rw ),
	.ASn        ( fx68_as_n ),
	.LDSn       ( fx68_lds_n ),
	.UDSn       ( fx68_uds_n ),
	.E          ( ),
	.E_div      ( status_turbo ),
	.E_PosClkEn ( fx68_E_falling ),
	.E_NegClkEn ( fx68_E_rising ),
	.VMAn       ( fx68_vma_n ),
	.FC0        ( fx68_fc0 ),
	.FC1        ( fx68_fc1 ),
	.FC2        ( fx68_fc2 ),
	.BGn        ( ),
	.oRESETn    ( fx68_reset_n ),
	.oHALTEDn   ( ),
	.DTACKn     ( _cpuDTACK ),
	.VPAn       ( _cpuVPA ),
	.HALTn      ( 1'b1 ),
	.BERRn      ( 1'b1 ),
	.BRn        ( 1'b1 ),
	.BGACKn     ( 1'b1 ),
	.IPL0n      ( _cpuIPL[0] ),
	.IPL1n      ( _cpuIPL[1] ),
	.IPL2n      ( _cpuIPL[2] ),
	.iEdb       ( dataControllerDataOut ),
	.oEdb       ( fx68_dout ),
	.eab        ( fx68_a )
);

addrController_top ac0
(
	.clk(clk_sys),
	.clk8(clk8),
	.clk8_en_p(clk8_en_p),
	.clk8_en_n(clk8_en_n),
	.clk16_en_p(clk16_en_p),
	.clk16_en_n(clk16_en_n),
	.cpuAddr(cpuAddr),
	._cpuUDS(_cpuUDS),
	._cpuLDS(_cpuLDS),
	._cpuRW(_cpuRW),
	._cpuAS(_cpuAS),
	.turbo(status_turbo),
	.configROMSize(configROMSize),
	.scsiPresent(scsiPresent),
	.configRAMSize(configRAMSize),
	.memoryAddr(memoryAddr),
	.memoryLatch(memoryLatch),
	._memoryUDS(_memoryUDS),
	._memoryLDS(_memoryLDS),
	._romOE(_romOE),
	._ramOE(_ramOE),
	._ramWE(_ramWE),
	.videoBusControl(videoBusControl),
	.dioBusControl(dioBusControl),
	.cpuBusControl(cpuBusControl),
	.selectSCSI(selectSCSI),
	.selectSCC(selectSCC),
	.selectIWM(selectIWM),
	.selectVIA(selectVIA),
	.selectRAM(selectRAM),
	.selectROM(selectROM),
	.selectSEOverlay(selectSEOverlay),
	.hsync(hsync),
	.vsync(vsync),
	._hblank(_hblank),
	._vblank(_vblank),
	.de(de),
	.loadPixels(loadPixels),
	.vid_alt(vid_alt),
	.memoryOverlayOn(memoryOverlayOn),

	.snd_alt(snd_alt),
	.loadSound(loadSound),
	.snd_advance(snd_advance),

	.dskReadAddrInt(dskReadAddrInt),
	.dskReadAckInt(dskSlotInt),
	.dskReadAddrExt(dskReadAddrExt),
	.dskReadAckExt(dskSlotExt),

	.dskLoadAddrInt(22'd0),
	.dskLoadReqInt(1'b0),
	.dskLoadAckInt(slot3_int_ack),
	.dskLoadAddrExt(22'd0),
	.dskLoadReqExt(1'b0),
	.dskLoadAckExt(slot3_ext_ack),
	.dskLoadWrEn(dskLoadWrEn),
	.dskLoadSelExt(dskLoadSelExt),

	.dskFetchAddrInt(22'd0),
	.dskFetchReqInt(1'b0),
	.dskFetchAckInt(ac_fetch_ack_int),
	.dskFetchAddrExt(22'd0),
	.dskFetchReqExt(1'b0),
	.dskFetchAckExt(ac_fetch_ack_ext),
	.dskLoadRdEn(dskLoadRdEn)
);

wire [1:0] diskEject;
wire [1:0] diskMotor, diskAct;
wire       ldr_int_media_ds, ldr_ext_media_ds;
reg        dsk_int_ds, dsk_ext_ds, dsk_int_ss, dsk_ext_ss;
wire       dsk_int_ins = dsk_int_ds || dsk_int_ss;
wire       dsk_ext_ins = dsk_ext_ds || dsk_ext_ss;

dataController_top #(.SCSI_DEVS(SCSI_DEVS), .SCSI_CD_DEV(SCSI_CD_DEV)) dc0
(
	.clk32(clk_sys),
	.clk8_en_p(clk8_en_p),
	.clk8_en_n(clk8_en_n),
	.clk16_en_p(clk16_en_p),
	.clk16_en_n(clk16_en_n),
	.E_rising(E_rising),
	.E_falling(E_falling),
	.machineType(machineType),
	.turbo(status_turbo),
	._systemReset(n_reset),
	._cpuReset(_cpuReset),
	._cpuIPL(_cpuIPL),
	._cpuUDS(_cpuUDS),
	._cpuLDS(_cpuLDS),
	._cpuRW(_cpuRW),
	._cpuVMA(_cpuVMA),
	.cpuDataIn(cpuDataOut),
	.cpuDataOut(dataControllerDataOut),
	.scsi_bus_hold(scsi_bus_hold),
	.cpuAddrRegHi(cpuAddr[12:9]),
	.cpuAddrRegMid(cpuAddr[6:4]),
	.cpuAddrRegLo(cpuAddr[2:1]),
	.selectSCSI(selectSCSI),
	.selectSCC(selectSCC),
	.selectIWM(selectIWM),
	.selectVIA(selectVIA),
	.selectSEOverlay(selectSEOverlay),
	.cpuBusControl(cpuBusControl),
	.videoBusControl(videoBusControl),
	.memoryDataOut(memoryDataOut),
	.memoryDataIn(sdram_do),
	.memoryLatch(memoryLatch),

	.ps2_key(ps2_key),
	.capslock(),
	.ps2_mouse(ps2_mouse),
	.mouseDiv(mouse_div),
	.serialIn(1'b1),
	.serialOut(serialOut),
	.serialCTS(1'b0),
	.serialRTS(serialRTS),

	.timestamp(TIMESTAMP),

	._hblank(_hblank),
	._vblank(_vblank),
	.pixelOut(pixelOut),
	.loadPixels(loadPixels),
	.vid_alt(vid_alt),

	.memoryOverlayOn(memoryOverlayOn),

	.audioOut(audio),
	.snd_alt(snd_alt),
	.loadSound(loadSound),
	.snd_advance(snd_advance),

	.insertDisk({dsk_ext_ins, dsk_int_ins}),
	.img800k({dsk_ext_ds, dsk_int_ds}),
	.drive800k(drive800k),
	.mediaSides({ldr_ext_media_ds, ldr_int_media_ds}),
	.diskEject(diskEject),
	.dskReadAddrInt(dskReadAddrInt),
	.dskReadAckInt(dskReadAckInt),
	.dskReadAddrExt(dskReadAddrExt),
	.dskReadAckExt(dskReadAckExt),
	.dskCylInt(dskCylInt),
	.dskCylExt(dskCylExt),
	.diskMotor(diskMotor),
	.diskAct(diskAct),

	.writeProtect({wp_ext, wp_int}),
	.dskWriteAddrInt(wc_int_wr_addr),
	.dskWriteDataInt(wc_int_wr_data),
	.dskWriteReqInt(wc_int_wr_req),
	.dskWriteAckInt(wc_int_wr_ack),
	.dskWriteAddrExt(wc_ext_wr_addr),
	.dskWriteDataExt(wc_ext_wr_data),
	.dskWriteReqExt(wc_ext_wr_req),
	.dskWriteAckExt(wc_ext_wr_ack),

	.dskCommitDoneInt(wc_int_commit_done),
	.dskCommitAddrInt(wc_int_commit_addr),
	.dskCommitDoneExt(wc_ext_commit_done),
	.dskCommitAddrExt(wc_ext_commit_addr),

	.img_mounted(img_mounted[1:0]),
	.img_size(img_size[40:9]),
	.cd_enable(cd_enable),
	.io_lba(scsi_sd_lba),
	.io_rd(scsi_sd_rd),
	.io_wr(scsi_sd_wr),
	.io_ack(sd_ack[1:0]),

	.sd_buff_addr(sd_buff_addr),
	.sd_buff_addr_hi(5'd0),
	.sd_buff_dout(sd_buff_dout),
	.sd_buff_din(scsi_sd_buff_din),
	.sd_buff_wr(sd_buff_wr),

	.cd_snd_l(),
	.cd_snd_r(),

	.dcd_sd_lba(dcd_sd_lba),
	.dcd_sd_rd(dcd_sd_rd),
	.dcd_sd_wr(dcd_sd_wr),
	.dcd_sd_ack(sd_ack[5]),
	.dcd_sd_buff_addr(sd_buff_addr),
	.dcd_sd_buff_dout(sd_buff_dout),
	.dcd_sd_buff_din(dcd_sd_buff_din),
	.dcd_sd_buff_wr(sd_buff_wr),
	.dcd_img_mounted(img_mounted[5]),
	.dcd_img_size(img_size),
	.dcd_img_readonly(img_readonly)
);

wire ldr_int_sd_rd, ldr_ext_sd_rd;
wire wr_int_sd_wr,  wr_ext_sd_wr;
assign sd_rd = {dcd_sd_rd, 1'b0, ldr_ext_sd_rd, ldr_int_sd_rd, scsi_sd_rd[1:0]};
assign sd_wr = {dcd_sd_wr, 1'b0, wr_ext_sd_wr, wr_int_sd_wr, scsi_sd_wr[1:0]};

wire [31:0] ldr_int_sd_lba, ldr_ext_sd_lba;
wire [31:0] wr_int_sd_lba, wr_ext_sd_lba;
wire        ldr_int_busy, ldr_ext_busy;
assign sd_lba[2] = ldr_int_busy ? ldr_int_sd_lba : wr_int_sd_lba;
assign sd_lba[3] = ldr_ext_busy ? ldr_ext_sd_lba : wr_ext_sd_lba;

wire [15:0] wr_int_sd_buff_din, wr_ext_sd_buff_din;
assign sd_buff_din[2] = wr_int_sd_buff_din;
assign sd_buff_din[3] = wr_ext_sd_buff_din;

wire wr_int_busy, wr_ext_busy;
wire        ldr_int_done, ldr_ext_done;
wire [63:0] ldr_int_size, ldr_ext_size;
wire [15:0] sdram_out;

wire [7:0]  cache_int_q;
wire [15:0] cache_int_fetch_q;
floppy_cache ldr_int
(
	.clk_sys(clk_sys),
	.reset(reset),
	.img_mounted(img_mounted[2]),
	.img_size(img_size),
	.img_readonly(img_readonly),
	.eject(diskEject[0]),
	.sd_lba(ldr_int_sd_lba),
	.sd_rd(ldr_int_sd_rd),
	.sd_ack(sd_ack[2]),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_dout(sd_buff_dout),
	.sd_buff_wr(sd_buff_wr),
	.cyl(dskCylInt),
	.rd_addr(dskReadAddrInt),
	.rd_slot(dskSlotInt),
	.rd_ok(dskReadAckInt),
	.rd_data(cache_int_q),
	.wr_addr(wc_int_wr_addr),
	.wr_data(wc_int_wr_data),
	.wr_req(wc_int_wr_req),
	.wr_ack(wc_int_wr_ack),
	.fetch_addr(wr_int_fetch_addr),
	.fetch_req(wr_int_fetch_req),
	.fetch_ack(wr_int_fetch_ack),
	.fetch_data(cache_int_fetch_q),
	.wr_busy(wr_int_busy),
	.done(ldr_int_done),
	.loaded_size(ldr_int_size),
	.readonly_latched(ldr_int_readonly),
	.media_ds(ldr_int_media_ds),
	.busy(ldr_int_busy)
);

wire [7:0]  cache_ext_q;
wire [15:0] cache_ext_fetch_q;
floppy_cache ldr_ext
(
	.clk_sys(clk_sys),
	.reset(reset),
	.img_mounted(img_mounted[3]),
	.img_size(img_size),
	.img_readonly(img_readonly),
	.eject(diskEject[1]),
	.sd_lba(ldr_ext_sd_lba),
	.sd_rd(ldr_ext_sd_rd),
	.sd_ack(sd_ack[3]),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_dout(sd_buff_dout),
	.sd_buff_wr(sd_buff_wr),
	.cyl(dskCylExt),
	.rd_addr(dskReadAddrExt),
	.rd_slot(dskSlotExt),
	.rd_ok(dskReadAckExt),
	.rd_data(cache_ext_q),
	.wr_addr(wc_ext_wr_addr),
	.wr_data(wc_ext_wr_data),
	.wr_req(wc_ext_wr_req),
	.wr_ack(wc_ext_wr_ack),
	.fetch_addr(wr_ext_fetch_addr),
	.fetch_req(wr_ext_fetch_req),
	.fetch_ack(wr_ext_fetch_ack),
	.fetch_data(cache_ext_fetch_q),
	.wr_busy(wr_ext_busy),
	.done(ldr_ext_done),
	.loaded_size(ldr_ext_size),
	.readonly_latched(ldr_ext_readonly),
	.media_ds(ldr_ext_media_ds),
	.busy(ldr_ext_busy)
);

floppy_sd_writer wr_int
(
	.clk(clk_sys),
	.reset(reset),
	.img_mounted(img_mounted[2]),
	.commit_done(wc_int_commit_done),
	.commit_addr(wc_int_commit_addr),
	.readonly(ldr_int_readonly),
	.loader_busy(ldr_int_busy),
	.size_blocks(ldr_int_size[21:9]),
	.fetch_addr(wr_int_fetch_addr),
	.fetch_req(wr_int_fetch_req),
	.fetch_ack(wr_int_fetch_ack),
	.fetch_data(cache_int_fetch_q),
	.sd_lba(wr_int_sd_lba),
	.sd_wr(wr_int_sd_wr),
	.sd_ack(sd_ack[2]),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_din(wr_int_sd_buff_din),
	.busy(wr_int_busy)
);

floppy_sd_writer wr_ext
(
	.clk(clk_sys),
	.reset(reset),
	.img_mounted(img_mounted[3]),
	.commit_done(wc_ext_commit_done),
	.commit_addr(wc_ext_commit_addr),
	.readonly(ldr_ext_readonly),
	.loader_busy(ldr_ext_busy),
	.size_blocks(ldr_ext_size[21:9]),
	.fetch_addr(wr_ext_fetch_addr),
	.fetch_req(wr_ext_fetch_req),
	.fetch_ack(wr_ext_fetch_ack),
	.fetch_data(cache_ext_fetch_q),
	.sd_lba(wr_ext_sd_lba),
	.sd_wr(wr_ext_sd_wr),
	.sd_ack(sd_ack[3]),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_din(wr_ext_sd_buff_din),
	.busy(wr_ext_busy)
);


// a floppy image is "in" once its cache has read the disk's sidedness
always @(posedge clk_sys) begin
	if (img_mounted[2] && img_size != 0) begin dsk_int_ds <= 1'b0; dsk_int_ss <= 1'b0; end
	else if (ldr_int_done) begin
		dsk_int_ds <= (ldr_int_size == 64'd819200);
		dsk_int_ss <= (ldr_int_size == 64'd409600);
	end
	if (diskEject[0]) begin dsk_int_ds <= 0; dsk_int_ss <= 0; end
	if (reset) begin dsk_int_ds <= 0; dsk_int_ss <= 0; end
end
always @(posedge clk_sys) begin
	if (img_mounted[3] && img_size != 0) begin dsk_ext_ds <= 1'b0; dsk_ext_ss <= 1'b0; end
	else if (ldr_ext_done) begin
		dsk_ext_ds <= (ldr_ext_size == 64'd819200);
		dsk_ext_ss <= (ldr_ext_size == 64'd409600);
	end
	if (diskEject[1]) begin dsk_ext_ds <= 0; dsk_ext_ss <= 0; end
	if (reset) begin dsk_ext_ds <= 0; dsk_ext_ss <= 0; end
end

assign core_status3 = {22'd0, wr_ext_busy, wr_int_busy, ldr_ext_busy, ldr_int_busy, dsk_ext_ins, dsk_int_ins, diskAct, diskMotor};

// ------------------------------------------------------------------ ROM download (MacPlus.sv's ioctl)
// a word from the control CPU, written in the next download bus slot
reg [20:0] dio_a = 0;
reg [15:0] dio_data = 0;
reg        dio_write = 0;
reg        ioctl_wait = 0;
reg        dl_seen = 0;
reg        old_cyc = 0;
always @(posedge clk_sys) begin
	dl_seen <= dl_req_t;
	if (dl_seen != dl_req_t) begin
		dio_data <= dl_data;
		dio_a <= dl_addr;
		ioctl_wait <= 1;
	end
	old_cyc <= dioBusControl;
	if (~dioBusControl) dio_write <= ioctl_wait;
	if (old_cyc & ~dioBusControl & dio_write) begin ioctl_wait <= 0; dio_write <= 0; dl_ack_t <= dl_req_t; end
end
wire download_cycle = dio_download && dioBusControl;

// ------------------------------------------------------------------ the ROM from the flash (4 MB)
// With 4 MB the SRAM is all RAM and the ROM is read from the flash: each
// ROM read of the 68000 starts a 16-bit read (flash_qread.v) as it begins,
// and its DTACK is held until the word is there and the data controller has
// latched it in one of the CPU's bus slots.  That costs a ROM read about
// 15 clk_sys clocks (three 16 MHz bus cycles); 0.7.5 keeps the last 2K ROM
// words read in a cache (rom_flash.v), which costs nothing on a hit.  RAM
// and I/O are as before.
wire        rom_rd = status_mem && !_cpuAS && selectROM && _cpuRW;
wire        fl_tog, fl_done;
wire [17:0] fl_a;
wire [15:0] fl_q, rom_q;
rom_flash rf
(
	.clk          (clk_sys),
	.rom_rd       (rom_rd),
	.configROMSize(configROMSize),
	.cpuAddr      (cpuAddr[17:1]),
	.cpu_latch    (cpuBusControl && memoryLatch),
	.rom_wait     (rom_wait),
	.clear        (!n_reset),
	.fl_q         (fl_q),
	.q            (rom_q),
	.p_tog        (fl_tog),
	.p_a          (fl_a),
	.p_done       (fl_done)
);

flash_qread fq
(
	.clk_sys  (clk_sys),
	.ak_cs    (ak_cs),
	.ak_wr    (ak_wr),
	.ak_rd    (ak_rd),
	.ak_din   (ak_din),
	.ak_dout  (ak_dout),
	.ak_status(ak_status),
	.clk_fl   (clk_fl),
	.q_mode   (fq_mode),
	.q_cs_n   (fq_cs_n),
	.q_sck    (fq_sck),
	.q_oe     (fq_oe),
	.q_do     (fq_do),
	.q_di     (fq_di),
	.p_tog    (fl_tog),
	.p_a      (fl_a),
	.p_q      (fl_q),
	.p_done   (fl_done)
);

// ------------------------------------------------------------------ the memory bus (MacPlus.sv's SDRAM wiring)
wire [20:0] rom_read_addr = {1'b0, romSlot, memoryAddr[18:1]};

wire [24:0] mem_addr = download_cycle ? {4'd0, dio_a}                           :
                       ~_romOE        ? (`SDRAM_ROM_BASE  + rom_read_addr)     :
                                        (`SDRAM_RAM_BASE  + memoryAddr[21:1]);
wire [15:0] mem_din  = download_cycle ? dio_data  : memoryDataOut;
wire  [1:0] mem_ds   = download_cycle ? 2'b11     : { !_memoryUDS, !_memoryLDS };
wire        mem_we   = download_cycle ? dio_write : !_ramWE;
wire        mem_oe   = download_cycle ? 1'b0      : (!_ramOE || !_romOE);
// a drive's read slot: the byte from its track cache, both halves (the drive
// takes the low one; MiSTer's byte demux from the SDRAM did the same)
wire [15:0] sdram_do = download_cycle ? 16'hffff :
                       (rom_rd && cpuBusControl) ? rom_q :
                       dskSlotInt ? {cache_int_q, cache_int_q} :
                       dskSlotExt ? {cache_ext_q, cache_ext_q} : sdram_out;

// ------------------------------------------------------------------ SRAM
// One access per 8 MHz bus cycle (4 clk_sys), in step with the Mac's bus
// phases as MiSTer's sdram.v is: the request is taken a clock into the cycle
// (all of it holds for the whole cycle), a read's data is there for the
// cycle's last quarter, when memoryLatch takes it.
//   phase 0  (bus signals settle)       -> address; OE (read) or data driven
//   phase 1                              -> a write's byte selects and data
//                                           taken, WE low
//   phase 2                              -> WE high; read data taken (64 ns)
//   phase 3  memoryLatch                 -> bus let go
// 0.7.2: a write's byte selects (UDS/LDS) are taken at phase 1, not 0.  At
// 16 MHz the 68000 can start a write half a clock before a CPU slot, with
// AS and R/W low but its data strobes not yet: taken at phase 0 the write
// was done with no bytes selected, and lost (1 MB or 4 MB alike: the Sad
// Mac 0000000E/0000FFFF, the memory test failing every bit).  At 8 MHz the
// strobes are always there by phase 0.
reg  [1:0] ph = 0;
reg        acc_we = 0;
reg [15:0] sram_q = 0;
assign sdram_out = sram_q;
always @(posedge clk_sys) begin
	ph <= clk8_en_p ? 2'd0 : ph + 2'd1;
	case (ph)
		2'd0: begin
			sram_a <= mem_addr[20:0];
			acc_we <= mem_we;
			if (mem_we) begin
				sram_dout <= mem_din; sram_dout_en <= 1;
				sram_ub_n <= 1; sram_lb_n <= 1;
			end
			else begin
				sram_ub_n <= 0; sram_lb_n <= 0;
				sram_oe_n <= ~mem_oe;
			end
		end
		2'd1: if (acc_we) begin
			sram_dout <= mem_din;
			sram_ub_n <= ~mem_ds[1]; sram_lb_n <= ~mem_ds[0];
			sram_we_n <= 0;
		end
		2'd2: begin
			sram_we_n <= 1;
			if (!acc_we && !sram_oe_n) sram_q <= sram_din;
		end
		default: begin
			sram_oe_n <= 1;
			sram_dout_en <= 0;
			acc_we <= 0;
		end
	endcase
end

// ------------------------------------------------------------------ video out
assign vid_pix_en = clk16_en_p;
assign vid_pix    = pixelOut;
assign vid_de     = de;
assign vid_vs     = vsync;

endmodule
