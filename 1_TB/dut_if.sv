//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : dut_if.sv
// Description : npu_top DUT interface (AXI4-Stream slave + result/irq/warn).
//                clocking block 은 driver/monitor 전용(tb_if), DUT 는 modport
//                dut_if 로 개별 신호를 직접 연결한다 (mission_5/apb_interface.sv
//                패턴을 그대로 따름).
//////////////////////////////////////////////////////////////////////////////////

interface dut_if (input logic clk, rstn);

    // ---- control
    logic                           i_start;

    // ---- input stream (AXI4-Stream slave)
    logic                           i_tvalid;
    logic                           i_tlast;
    logic [`DATA_WIDTH*`ROW-1:0]    i_tdata;
    logic                           o_tready;

    // ---- result
    logic [`ROW*`MAX_W-1:0]         o_result;
    logic                           o_irq;
    logic                           o_warn;

    clocking cb @(posedge clk);
        default input #1step output #1ns;
        output i_start;
        output i_tvalid;
        output i_tlast;
        output i_tdata;
        input  o_tready;
        input  o_result;
        input  o_irq;
        input  o_warn;
    endclocking

    modport mp_dut_if (
        input  clk, rstn, i_start, i_tvalid, i_tlast, i_tdata,
        output o_tready, o_result, o_irq, o_warn
    );

    modport mp_tb_if (
        input  clk, rstn,
        clocking cb
    );

endinterface
