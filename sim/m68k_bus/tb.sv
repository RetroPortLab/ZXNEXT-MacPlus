// NEXTMacPlus 0.7.2: fx68k + the address controller + the SRAM controller (a copy of
// macnext_core.v's) + the flash ROM reader, running prog.s (RAM write/read
// tests) at 8 or 16 MHz, 1 or 4 MB.  Verilator 5 (build.sh TURBO MEM4 SE);
// m68k-linux-gnu-as makes rom.hex from prog.s (see build.sh's notes).
`timescale 1ps/1ps
module tb;
parameter TURBO = 1, MEM4 = 1, SE = 0;
reg clk_sys = 0, clk_fl = 0;
always #15956 clk_sys = ~clk_sys;
always #6061  clk_fl  = ~clk_fl;

reg reset_n = 0;
initial begin #2000000 reset_n = 1; end

// ---------------- flash model (as sim/tb_rom_flash.v)
reg [7:0] rom [0:32'h1FFFF];
initial $readmemh("rom.hex", rom);
localparam [31:0] BASE = 32'h01F40000;
wire       q_cs_n, q_sck; wire [3:0] q_oe, q_do;
reg  [3:0] fl_out = 4'hz;
wire [3:0] dq;
assign dq[0] = q_oe[0] ? q_do[0] : fl_out[0];
assign dq[1] = q_oe[1] ? q_do[1] : fl_out[1];
assign dq[2] = q_oe[2] ? q_do[2] : fl_out[2];
assign dq[3] = q_oe[3] ? q_do[3] : fl_out[3];
integer rise; reg [31:0] fa; integer nib;
always @(negedge q_cs_n) begin rise = 0; fa = 0; end
always @(posedge q_cs_n) fl_out = 4'hz;
always @(posedge q_sck) if (!q_cs_n) begin rise = rise + 1; if (rise <= 8) fa = {fa[27:0], dq}; end
always @(negedge q_sck) if (!q_cs_n && rise >= 14) begin
	nib = rise - 14;
	#7000 fl_out = nib[0] ? rom[(fa - BASE + nib / 2) & 32'h1FFFF][3:0] : rom[(fa - BASE + nib / 2) & 32'h1FFFF][7:4];
end
reg [3:0] ak_cs = 0; reg ak_wr = 0; reg [15:0] ak_din = 0;
initial begin
	#1000000;
	@(posedge clk_sys) begin ak_cs = 15; ak_din = BASE[31:16]; ak_wr = 1; end
	@(posedge clk_sys) begin ak_din = BASE[15:0]; end
	@(posedge clk_sys) ak_wr = 0;
end

// ---------------- SRAM model 2M x 16, 10 ns
reg [15:0] sram [0:21'h1FFFFF];
wire [20:0] sram_a; wire [15:0] sram_dout; wire sram_dout_en, sram_oe_n, sram_we_n, sram_ub_n, sram_lb_n;
wire [15:0] sram_din = (!sram_oe_n && sram_we_n) ? sram[sram_a] : 16'hxxxx;
always @(posedge sram_we_n) begin
	if (!sram_ub_n) sram[sram_a][15:8] <= sram_dout[15:8];
	if (!sram_lb_n) sram[sram_a][7:0]  <= sram_dout[7:0];
end
integer k;
initial begin
	for (k = 0; k < 32'h200000; k = k + 1) sram[k] = 16'h0000;
	for (k = 0; k < 32'h10000; k = k + 1) sram[21'h150000 + k] = {rom[2*k], rom[2*k+1]};   // ROM slot 0 (1 MB mode)
end

// ---------------- the Mac's bus (from macnext_core.v)
wire clk8, clk8_en_p, clk8_en_n, clk16_en_p, clk16_en_n;
wire _cpuReset = reset_n;
wire _cpuUDS, _cpuLDS, _cpuRW, _cpuAS, _cpuVMA, _cpuVPA, _cpuDTACK;
wire [2:0] cpuFC; wire [23:0] cpuAddr; wire [15:0] cpuDataOut;
wire _romOE, _ramOE, _ramWE, _memoryUDS, _memoryLDS, videoBusControl, dioBusControl, cpuBusControl, memoryLatch;
wire [21:0] memoryAddr; wire [15:0] memoryDataOut;
wire selectSCSI, selectSCC, selectIWM, selectVIA, selectRAM, selectROM, selectSEOverlay;
wire _hblank, _vblank, loadPixels, snd_advance, de, hsync, vsync, loadSound;
wire status_turbo = TURBO;
wire status_mem = MEM4;
wire [1:0] configROMSize = SE ? 2'b10 : 2'b01;
wire [1:0] configRAMSize = MEM4 ? 2'b11 : 2'b10;
wire memoryOverlayOn = 1'b1;

reg  turbo_dtack_en, cpuBusControl_d;
always @(posedge clk_sys) begin
	if (!_cpuReset) turbo_dtack_en <= 0;
	else begin
		cpuBusControl_d <= cpuBusControl;
		if (_cpuAS) turbo_dtack_en <= 0;
		if (!_cpuAS & ((!cpuBusControl_d & cpuBusControl) | (!selectROM & !selectRAM))) turbo_dtack_en <= 1;
	end
end
wire cpu_wait_hold, rom_wait;
assign _cpuVPA = (cpuFC == 3'b111) ? 1'b0 : ~(!_cpuAS && cpuAddr[23:21] == 3'b111);
assign _cpuDTACK = ~(!_cpuAS && cpuAddr[23:21] != 3'b111) | (status_turbo & !turbo_dtack_en) | cpu_wait_hold | rom_wait;
wire cpu_en_p = status_turbo ? clk16_en_p : clk8_en_p;
wire cpu_en_n = status_turbo ? clk16_en_n : clk8_en_n;

cpu_wait cpu_wait(.clk(clk_sys), .clk8_en_p(clk8_en_p), .authentic(!status_turbo), .machineType(1'b0), ._vblank(_vblank),
	.snd_advance(snd_advance), ._cpuAS(_cpuAS), .selectRAM(selectRAM), .selectROM(selectROM), .selectSCSI(selectSCSI),
	.selectIWM(selectIWM), .selectSCC(selectSCC), .phase(), .display(), .hold(cpu_wait_hold));

wire [15:0] iEdb;
wire [23:1] fx68_a; wire fc0, fc1, fc2;
fx68k fx68k(.clk(clk_sys), .extReset(!_cpuReset), .pwrUp(!_cpuReset), .enPhi1(cpu_en_p), .enPhi2(cpu_en_n),
	.eRWn(_cpuRW), .ASn(_cpuAS), .LDSn(_cpuLDS), .UDSn(_cpuUDS), .E(), .E_div(status_turbo), .E_PosClkEn(), .E_NegClkEn(),
	.VMAn(_cpuVMA), .FC0(fc0), .FC1(fc1), .FC2(fc2), .BGn(), .oRESETn(), .oHALTEDn(), .DTACKn(_cpuDTACK), .VPAn(_cpuVPA),
	.HALTn(1'b1), .BERRn(1'b1), .BRn(1'b1), .BGACKn(1'b1), .IPL0n(1'b1), .IPL1n(1'b1), .IPL2n(1'b1),
	.iEdb(iEdb), .oEdb(cpuDataOut), .eab(fx68_a));
assign cpuFC = {fc2, fc1, fc0};
assign cpuAddr = {fx68_a, 1'b0};

addrController_top ac0(.clk(clk_sys), .clk8(clk8), .clk8_en_p(clk8_en_p), .clk8_en_n(clk8_en_n), .clk16_en_p(clk16_en_p), .clk16_en_n(clk16_en_n),
	.cpuAddr(cpuAddr), ._cpuUDS(_cpuUDS), ._cpuLDS(_cpuLDS), ._cpuRW(_cpuRW), ._cpuAS(_cpuAS), .turbo(status_turbo),
	.configROMSize(configROMSize), .scsiPresent(1'b1), .configRAMSize(configRAMSize), .memoryAddr(memoryAddr), .memoryLatch(memoryLatch),
	._memoryUDS(_memoryUDS), ._memoryLDS(_memoryLDS), ._romOE(_romOE), ._ramOE(_ramOE), ._ramWE(_ramWE),
	.videoBusControl(videoBusControl), .dioBusControl(dioBusControl), .cpuBusControl(cpuBusControl),
	.selectSCSI(selectSCSI), .selectSCC(selectSCC), .selectIWM(selectIWM), .selectVIA(selectVIA), .selectRAM(selectRAM), .selectROM(selectROM),
	.selectSEOverlay(selectSEOverlay), .hsync(hsync), .vsync(vsync), ._hblank(_hblank), ._vblank(_vblank), .de(de), .loadPixels(loadPixels),
	.vid_alt(1'b0), .memoryOverlayOn(memoryOverlayOn), .snd_alt(1'b0), .loadSound(loadSound), .snd_advance(snd_advance),
	.dskReadAddrInt(), .dskReadAckInt(), .dskReadAddrExt(), .dskReadAckExt(),
	.dskLoadAddrInt(22'd0), .dskLoadReqInt(1'b0), .dskLoadAckInt(), .dskLoadAddrExt(22'd0), .dskLoadReqExt(1'b0), .dskLoadAckExt(),
	.dskLoadWrEn(), .dskLoadSelExt(),
	.dskFetchAddrInt(22'd0), .dskFetchReqInt(1'b0), .dskFetchAckInt(), .dskFetchAddrExt(22'd0), .dskFetchReqExt(1'b0), .dskFetchAckExt(), .dskLoadRdEn());

// the data controller's CPU side
wire [15:0] sdram_do;
assign memoryDataOut = cpuDataOut;
reg [15:0] cpu_data;
always @(posedge clk_sys) if (cpuBusControl && memoryLatch) cpu_data <= sdram_do;
assign iEdb = (selectIWM | selectVIA | selectSCC | selectSCSI) ? 16'hFFFF : (cpuBusControl && memoryLatch) ? sdram_do : cpu_data;

// ROM from the flash
wire rom_rd = status_mem && !_cpuAS && selectROM && _cpuRW;
wire fl_tog, fl_done; wire [17:0] fl_a; wire [15:0] fl_q;
rom_flash rf(.clk(clk_sys), .rom_rd(rom_rd), .configROMSize(configROMSize), .cpuAddr(cpuAddr[17:1]), .cpu_latch(cpuBusControl && memoryLatch),
	.rom_wait(rom_wait), .p_tog(fl_tog), .p_a(fl_a), .p_done(fl_done));
flash_qread fq(.clk_sys(clk_sys), .ak_cs(ak_cs), .ak_wr(ak_wr), .ak_rd(1'b0), .ak_din(ak_din), .ak_dout(), .ak_status(),
	.clk_fl(clk_fl), .q_mode(), .q_cs_n(q_cs_n), .q_sck(q_sck), .q_oe(q_oe), .q_do(q_do), .q_di(dq),
	.p_tog(fl_tog), .p_a(fl_a), .p_q(fl_q), .p_done(fl_done));

// memory bus + SRAM controller (as macnext_core.v)
wire [20:0] rom_read_addr = {1'b0, 2'd0, memoryAddr[18:1]};
wire [24:0] mem_addr = ~_romOE ? (25'h0150000 + rom_read_addr) : (25'h0 + memoryAddr[21:1]);
wire [15:0] mem_din = memoryDataOut;
wire  [1:0] mem_ds = { !_memoryUDS, !_memoryLDS };
wire        mem_we = !_ramWE;
wire        mem_oe = (!_ramOE || !_romOE);
wire [15:0] sram_out;
assign sdram_do = (rom_rd && cpuBusControl) ? fl_q : sram_out;

reg [1:0] ph = 0; reg acc_we = 0; reg [15:0] sram_q = 0;
reg [20:0] sa = 0; reg [15:0] sd = 0; reg sde = 0, soe = 1, swe = 1, sub = 0, slb = 0;
assign sram_a = sa; assign sram_dout = sd; assign sram_dout_en = sde; assign sram_oe_n = soe; assign sram_we_n = swe; assign sram_ub_n = sub; assign sram_lb_n = slb;
assign sram_out = sram_q;
always @(posedge clk_sys) begin
	ph <= clk8_en_p ? 2'd0 : ph + 2'd1;
	case (ph)
		2'd0: begin
			sa <= mem_addr[20:0]; acc_we <= mem_we;
			if (mem_we) begin sd <= mem_din; sde <= 1; sub <= 1; slb <= 1; end
			else begin sub <= 0; slb <= 0; soe <= ~mem_oe; end
		end
		2'd1: if (acc_we) begin sd <= mem_din; sub <= ~mem_ds[1]; slb <= ~mem_ds[0]; swe <= 0; end
		2'd2: begin swe <= 1; if (!acc_we && !soe) sram_q <= sram_din; end
		default: begin soe <= 1; sde <= 0; acc_we <= 0; end
	endcase
end

// report
integer tr = 0;
integer ncyc = 0, nwr = 0, nbad = 0, nrb = 0;
reg [15:0] la_r = 0;
always @(posedge clk_sys) if (cpu_en_n && !_cpuAS && _cpuRW) la_r <= iEdb;
reg [23:0] la = 0; reg [15:0] ld = 0; reg lu = 1, ll = 1, lw = 0;
wire [20:0] wa = MEM4 ? {1'b0, la[21:1]} : {3'b000, la[19:1]};
reg asd = 1;
always @(posedge clk_sys) begin
	asd <= _cpuAS;
	if (lw) begin
		lw = 0; nwr = nwr + 1;
		if ((!lu && sram[wa][15:8] !== ld[15:8]) || (!ll && sram[wa][7:0] !== ld[7:0])) begin
			nbad = nbad + 1;
			if (nbad < 8) $display("%0t write lost: %h <- %h (u%b l%b), sram has %h", $time, la, ld, lu, ll, sram[wa]);
		end
	end
	if (!_cpuAS && !_cpuRW && selectRAM) begin la = cpuAddr; ld = cpuDataOut; lu = _cpuUDS & lu; ll = _cpuLDS & ll; end
	else if (_cpuAS) begin lu = 1; ll = 1; end
	if (!asd && _cpuAS && !_cpuRW && la[23:20] == 4'h6) begin lw = 1; if (la[23:8] == 16'h6000) $display("%0t report write %h <- %h u%b l%b wa %h", $time, la, ld, lu, ll, wa); end
	if (!asd && _cpuAS) begin
		ncyc = ncyc + 1;
		if (_cpuRW && cpuAddr < 24'h400000 && la_r != {rom[cpuAddr[16:0]], rom[cpuAddr[16:0]+1]} && nrb < 10) begin nrb = nrb + 1; $display("%0t cyc %0d ROM read %h: got %h want %h", $time, ncyc, cpuAddr, la_r, {rom[cpuAddr[16:0]], rom[cpuAddr[16:0]+1]}); end
	end
end
integer passes = 0;
always @(posedge clk_sys) if (!_cpuAS && !_cpuRW && !_cpuUDS && cpuAddr == 24'h600010 && _cpuDTACK == 0 && turbo_dtack_en) ;
reg as_d = 1;
reg [31:0] errs_hi;
always @(posedge clk_sys) begin
	as_d <= _cpuAS;
	if (_cpuAS && !as_d) ;
end
initial begin
	#3000000000;
	for (k = 0; k < 12; k = k + 1) $write("%h ", sram[k]); $display(""); for (k = 0; k < 12; k = k + 1) $write("%h ", sram[21'h100000 + k]); $display(""); $display("cycles %0d, RAM writes %0d, lost %0d", ncyc, nwr, nbad); $display("TURBO=%0d MEM4=%0d: SRAM errors word %h%h passes %h / 1MB: %h%h passes %h", TURBO, MEM4, sram[21'h100000], sram[21'h100001], sram[21'h100008], sram[0], sram[1], sram[8]);
	$finish;
end
endmodule
