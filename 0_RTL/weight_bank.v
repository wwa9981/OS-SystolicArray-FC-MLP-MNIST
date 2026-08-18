//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : weight_bank.v
// Description : COL weight_mem banks side by side. Bank b serves systolic-array
//               column b, so one read gives the COL weights of the current
//               neuron group at weight index k, all in the same cycle.
//               o_weight = {bank[COL-1], ..., bank[1], bank[0]}
//
//               Parameters only - no `define. Everything here is just passed
//               down to weight_mem; BANK is the only per-instance value.
//////////////////////////////////////////////////////////////////////////////////

module weight_bank #(
    parameter DATA_WIDTH = 8,
    parameter COL        = 5,
    parameter DATA_LENGTH = 784,
    parameter L1_NEURON  = 30,
    parameter L2_NEURON  = 20,
    parameter L3_NEURON  = 10,
    parameter CFG_PATH   = ""
)(
    input                                               clk,
    input                                               rstn,

    input                                               i_ren,          // read enable
    input       [1:0]                                   i_layer_idx,    // 0 = L1, 1 = L2, 2 = L3
    input       [$clog2((L1_NEURON+COL-1)/COL)-1:0]     i_group_idx,    // neuron group
    input       [$clog2(DATA_LENGTH)-1:0]               i_weight_idx,   // weight index (0 .. W-1)

    output      [COL*DATA_WIDTH-1:0]                    o_weight
);

    genvar b;
    generate
        for (b = 0; b < COL; b = b + 1) begin : BANK
            weight_mem #(
                .BANK           (b),
                .DATA_WIDTH     (DATA_WIDTH),
                .COL            (COL),
                .DATA_LENGTH    (DATA_LENGTH),
                .L1_NEURON      (L1_NEURON),
                .L2_NEURON      (L2_NEURON),
                .L3_NEURON      (L3_NEURON),
                .CFG_PATH       (CFG_PATH)
            ) u_weight_mem (
                .clk            (clk),
                .rstn           (rstn),
                .i_ren          (i_ren),
                .i_layer_idx    (i_layer_idx),
                .i_group_idx    (i_group_idx),
                .i_weight_idx   (i_weight_idx),
                .o_weight       (o_weight[(b+1)*DATA_WIDTH-1:b*DATA_WIDTH])
            );
        end
    endgenerate

endmodule
