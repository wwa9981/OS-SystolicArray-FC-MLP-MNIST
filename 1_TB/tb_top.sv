//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : tb_top.sv
// Description : Class-based testbench top.
//               1. clk, rstn
//               2. DUT instantiation
//               3. interface : npu_if, probe_if
//               4. TB instantiation
//////////////////////////////////////////////////////////////////////////////////

module tb_top;
    localparam CLK_PERIOD = 10;

    // clk, reset
    logic clk;
    logic rstn;

    initial clk = 1'b0;
    always #(CLK_PERIOD/2) clk = ~clk;

    initial begin
        rstn = 1'b1;
        repeat (10) @(posedge clk);
        rstn = 1'b0;
        repeat (2) @(posedge clk);
        rstn = 1'b1;
        repeat (2) @(posedge clk);
    end

    // interface : TB <-> DUT
    dut_if u_dut_if (.clk(clk), .rstn(rstn));
    
    initial begin   // prevent X-prop before reset
        u_dut_if.i_start  = 1'b0;
        u_dut_if.i_tvalid = 1'b0;
        u_dut_if.i_tlast  = 1'b0;
        u_dut_if.i_tdata  = '0;
    end

    // DUT instance
    //  if CFG_PATH is wrong, $readmemb read all '0'.
    //  so, DUT will generate wrong inference without any warning.
    npu_top #(
        .DATA_WIDTH     (`DATA_WIDTH),
        .ROW            (`ROW),
        .COL            (`COL),
        .DATA_LENGTH    (`DATA_LENGTH),
        .L1_NEURON      (`L1_NEURON),
        .L2_NEURON      (`L2_NEURON),
        .L3_NEURON      (`L3_NEURON),
        .SIG_W          (`SIG_W),
        .CFG_PATH       (`CFG_PATH)
    ) dut (
        .clk        (clk),
        .rstn       (rstn),
        .i_start    (u_dut_if.i_start),
        .i_tvalid   (u_dut_if.i_tvalid),
        .o_tready   (u_dut_if.o_tready),
        .i_tlast    (u_dut_if.i_tlast),
        .i_tdata    (u_dut_if.i_tdata),
        .o_result   (u_dut_if.o_result),
        .o_irq      (u_dut_if.o_irq),
        .o_warn     (u_dut_if.o_warn)
    );

    // ---- DPI-C golden model whitebox probe (probe_if.sv) ----
    // probe internal reg/wire of DUT for verify calculated Layer value
    // generate flag internal reg/wire of DUT for latching internal data
    probe_if u_probe_if (.clk(clk));
    assign u_probe_if.layer     = dut.r_layer_cnt;  // 0 | 1 | 2
    assign u_probe_if.group     = dut.r_group_cnt;  // 0~5 | 0~3 | 0~1
    assign u_probe_if.mm_done   = dut.u0_systolic_array.o_done;
    assign u_probe_if.mm_out    = dut.u0_systolic_array.o_sum;
    assign u_probe_if.act_valid = (dut.c_state == dut.S_WB) && (dut.r_wb_cnt != 'h0);
    assign u_probe_if.act_col   = dut.r_wb_cnt[`COL_W-1:0] - 1'b1;
    assign u_probe_if.act_data  = dut.w_act_data;

    // program
    test_prog u_test_prog (
        .clk    (clk),
        .rstn   (rstn),
        .dif    (u_dut_if),
        .pif    (u_probe_if)
    );

endmodule
