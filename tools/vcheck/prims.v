`timescale 1ns/1ps
/* verilator lint_off DECLFILENAME */
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off UNUSEDPARAM */
/* verilator lint_off UNDRIVEN */
(* blackbox *) module BUFG(input I, output O); endmodule
(* blackbox *) module BUFGMUX_CTRL(input I0, input I1, input S, output O); endmodule
(* blackbox *) module OBUFDS #(parameter IOSTANDARD="DEFAULT")(input I, output O, output OB); endmodule
(* blackbox *) module ODDR #(parameter DDR_CLK_EDGE="OPPOSITE_EDGE", parameter [0:0] INIT=0, parameter SRTYPE="SYNC")
  (output Q, input C, input CE, input D1, input D2, input R, input S); endmodule
(* blackbox *) module ICAPE2 #(parameter ICAP_WIDTH="X32", parameter DEVICE_ID=0, parameter SIM_CFG_FILE_NAME="NONE")
  (input CLK, input CSIB, input RDWRB, input [31:0] I, output [31:0] O); endmodule
(* blackbox *) module STARTUPE2 #(parameter PROG_USR="FALSE", parameter real SIM_CCLK_FREQ=0.0)
  (output CFGCLK, output CFGMCLK, output EOS, output PREQ, input CLK, input GSR, input GTS, input KEYCLEARB, input PACK,
   input USRCCLKO, input USRCCLKTS, input USRDONEO, input USRDONETS); endmodule
(* blackbox *) module PLLE2_BASE #(parameter BANDWIDTH="OPTIMIZED", parameter real CLKIN1_PERIOD=0.0, parameter DIVCLK_DIVIDE=1,
  parameter CLKFBOUT_MULT=5, parameter real CLKFBOUT_PHASE=0.0,
  parameter CLKOUT0_DIVIDE=1, parameter CLKOUT1_DIVIDE=1, parameter CLKOUT2_DIVIDE=1, parameter CLKOUT3_DIVIDE=1, parameter CLKOUT4_DIVIDE=1, parameter CLKOUT5_DIVIDE=1,
  parameter real CLKOUT0_PHASE=0.0, parameter real CLKOUT1_PHASE=0.0, parameter real CLKOUT2_PHASE=0.0, parameter real CLKOUT3_PHASE=0.0,
  parameter real CLKOUT0_DUTY_CYCLE=0.5, parameter real CLKOUT1_DUTY_CYCLE=0.5, parameter real CLKOUT2_DUTY_CYCLE=0.5,
  parameter real REF_JITTER1=0.0, parameter STARTUP_WAIT="FALSE")
  (input CLKIN1, input CLKFBIN, output CLKFBOUT, output CLKOUT0, output CLKOUT1, output CLKOUT2, output CLKOUT3, output CLKOUT4, output CLKOUT5,
   output LOCKED, input PWRDWN, input RST); endmodule
(* blackbox *) module MMCME2_BASE #(parameter BANDWIDTH="OPTIMIZED", parameter real CLKIN1_PERIOD=0.0, parameter DIVCLK_DIVIDE=1,
  parameter real CLKFBOUT_MULT_F=5.0, parameter real CLKFBOUT_PHASE=0.0, parameter real CLKOUT0_DIVIDE_F=1.0,
  parameter CLKOUT1_DIVIDE=1, parameter CLKOUT2_DIVIDE=1, parameter CLKOUT3_DIVIDE=1, parameter CLKOUT4_DIVIDE=1, parameter CLKOUT5_DIVIDE=1, parameter CLKOUT6_DIVIDE=1,
  parameter real CLKOUT0_PHASE=0.0, parameter real CLKOUT1_PHASE=0.0, parameter real CLKOUT2_PHASE=0.0,
  parameter real CLKOUT0_DUTY_CYCLE=0.5, parameter real REF_JITTER1=0.0, parameter CLKOUT4_CASCADE="FALSE", parameter STARTUP_WAIT="FALSE")
  (input CLKIN1, input CLKFBIN, output CLKFBOUT, output CLKFBOUTB, output CLKOUT0, output CLKOUT0B, output CLKOUT1, output CLKOUT1B, output CLKOUT2, output CLKOUT2B,
   output CLKOUT3, output CLKOUT3B, output CLKOUT4, output CLKOUT5, output CLKOUT6, output LOCKED, input PWRDWN, input RST); endmodule
(* blackbox *) module via6522(input clock, input rising, input falling, input reset, input [3:0] addr, input wen, input ren,
  input [7:0] data_in, output [7:0] data_out, output phi2_ref, output [7:0] port_a_o, output [7:0] port_a_t, input [7:0] port_a_i,
  output [7:0] port_b_o, output [7:0] port_b_t, input [7:0] port_b_i, input ca1_i, output ca2_o, input ca2_i, output ca2_t,
  output cb1_o, input cb1_i, output cb1_t, output cb2_o, input cb2_i, output cb2_t, output irq); endmodule
