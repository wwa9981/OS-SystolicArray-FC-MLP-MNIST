//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : tb_define.sv
// Description : define macro for testbench.
//////////////////////////////////////////////////////////////////////////////////

`ifndef TB_DEFINE_SV
`define TB_DEFINE_SV

// parameter for DUT(npu_top.sv)
`define CFG_PATH    "../0_RTL/"

`define DATA_WIDTH  8
`define ROW         5
`define COL         5

`define DATA_LENGTH 784
`define L1_NEURON   30
`define L2_NEURON   20
`define L3_NEURON   10 

`define SIG_W       10  // x-axis size of sigmoid LUT

// parameter for TB : data slicing
`define PSUM_WIDTH  (2 * `DATA_WIDTH)
`define L1_WEIGHT   `DATA_LENGTH

`define GRP_MAX ((`L1_NEURON + `COL - 1) / `COL)
`define GRP_W   ($clog2(`GRP_MAX))
`define COL_W   ($clog2(`COL))          // bitwidth for column index
`define MAX_W   ($clog2(`L3_NEURON))    // bitwidth for inference value (0~9)

`endif
