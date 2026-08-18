//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : bias_mem.v
// Description : Bias ROM for all three layers.
//               Group g covers neurons g*COL .. g*COL+COL-1, so one read gives
//               the COL biases the systolic array columns need at that moment.
//               Combinational (0 cycle) read - the whole table is only a few
//               hundred bits, so it maps to LUTs rather than BRAM.
//
//               Parameters only - no `define.
//////////////////////////////////////////////////////////////////////////////////

module bias_mem #(
    parameter DATA_WIDTH = 8,
    parameter COL        = 5,
    parameter L1_NEURON  = 30,
    parameter L2_NEURON  = 20,
    parameter L3_NEURON  = 10,
    parameter CFG_PATH   = ""
)(
    input  [1:0]                                        i_layer_idx,    // 0 = L1, 1 = L2, 2 = L3
    input  [$clog2((L1_NEURON+COL-1)/COL)-1:0]          i_group_idx,    // neuron group
    output [COL*DATA_WIDTH-1:0]                         o_bias          // {neuron g*COL+COL-1, ..., g*COL}
);

    // 뉴런이 COL 로 나누어떨어지지 않으면 앞쪽 그룹이 하나씩 더 가져가므로 올림.
    localparam GRP_MAX = (L1_NEURON + COL - 1) / COL;
    localparam NEU_W   = $clog2(GRP_MAX * COL);

    reg [DATA_WIDTH-1:0] mem_l1_bias [0:L1_NEURON-1];
    reg [DATA_WIDTH-1:0] mem_l2_bias [0:L2_NEURON-1];
    reg [DATA_WIDTH-1:0] mem_l3_bias [0:L3_NEURON-1];

    initial begin
        $readmemb({CFG_PATH, "bias/bias_l1.mif"}, mem_l1_bias);
        $readmemb({CFG_PATH, "bias/bias_l2.mif"}, mem_l2_bias);
        $readmemb({CFG_PATH, "bias/bias_l3.mif"}, mem_l3_bias);
    end

    // 열 k는 뉴런 (group*COL + k) 의 bias를 받는다.
    // NEURON이 COL로 나누어떨어지지 않는 마지막 그룹에서는 존재하지 않는
    // 뉴런이 생기므로, 그 자리는 0으로 채운다.

    genvar k;
    generate
        for (k=0; k<COL; k=k+1) begin : BIAS_SEL
            reg  [DATA_WIDTH-1:0] r_bias;
            wire [NEU_W-1:0]      idx = i_group_idx * COL + k;   // 이 열이 담당하는 뉴런 번호

            always @ (*) begin
                case (i_layer_idx)
                    2'd0    : r_bias = (idx < L1_NEURON) ? mem_l1_bias[idx] : {DATA_WIDTH{1'b0}};
                    2'd1    : r_bias = (idx < L2_NEURON) ? mem_l2_bias[idx] : {DATA_WIDTH{1'b0}};
                    2'd2    : r_bias = (idx < L3_NEURON) ? mem_l3_bias[idx] : {DATA_WIDTH{1'b0}};
                    default : r_bias = {DATA_WIDTH{1'b0}};
                endcase
            end

            assign o_bias[(k+1)*DATA_WIDTH-1:k*DATA_WIDTH] = r_bias;
        end
    endgenerate

endmodule
