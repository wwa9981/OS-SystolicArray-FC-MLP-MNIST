//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : activator.v
// Description : Bias add + sigmoid for ONE systolic-array column at a time.
//
//               i_col selects the column; row r then handles PE(r, i_col):
//                 (1) sum = psum + (bias << DATA_WIDTH)   with saturation
//                 (2) o_data[r] = sigmoid(sum)
//
//               o_data is already in npu_buffer word order
//               {img[ROW-1], ..., img[0]}, so the write-back needs no re-packing.
//               1 cycle latency (sigmoid LUT read is registered).
//
//               Parameters only - no `define.
//////////////////////////////////////////////////////////////////////////////////

module activator #(
    parameter DATA_WIDTH = 8,
    parameter ROW        = 5,
    parameter COL        = 5,
    parameter SIG_W      = 10,
    parameter CFG_PATH   = ""
)(
    input                                   clk,
    input                                   rstn,

    input  [2*DATA_WIDTH*ROW*COL-1:0]       i_data,     // 전체 psum (PE 하나당 2*DATA_WIDTH)
    input  [DATA_WIDTH*COL-1:0]             i_bias,     // 열(뉴런)별 bias, Q4.4
    input  [$clog2(COL)-1:0]                i_col,      // 이번 사이클에 처리할 열
    input                                   i_en,       // sigmoid LUT read enable

    output [DATA_WIDTH*ROW-1:0]             o_data      // 그 열의 ROW개 활성값 (Q1.7)
);

    localparam PSUM_WIDTH = 2 * DATA_WIDTH;

    // saturation
    localparam [PSUM_WIDTH-1:0] SAT_MAX = {1'b0, {(PSUM_WIDTH-1){1'b1}}};
    localparam [PSUM_WIDTH-1:0] SAT_MIN = {1'b1, {(PSUM_WIDTH-1){1'b0}}};

    // 이 열이 담당하는 뉴런의 bias (ROW개 행이 공유)
    wire [DATA_WIDTH-1:0]  w_bias       = i_bias[i_col*DATA_WIDTH +: DATA_WIDTH];
    wire [PSUM_WIDTH-1:0]  w_bias_align = {w_bias, {DATA_WIDTH{1'b0}}};

    genvar r;
    generate
        for (r = 0; r < ROW; r = r + 1) begin : ACT

            // PE(r, i_col) 의 psum -> 블록 인덱스 = r*COL + i_col
            wire [PSUM_WIDTH-1:0] w_psum = i_data[(r*COL + i_col)*PSUM_WIDTH +: PSUM_WIDTH];

            wire [PSUM_WIDTH-1:0] w_sum_raw = w_psum + w_bias_align;

            // 부호가 같은 두 수를 더했는데 부호가 뒤집히면 overflow/underflow
            wire w_of =  ~w_psum[PSUM_WIDTH-1] & ~w_bias_align[PSUM_WIDTH-1] &  w_sum_raw[PSUM_WIDTH-1];
            wire w_uf =   w_psum[PSUM_WIDTH-1] &  w_bias_align[PSUM_WIDTH-1] & ~w_sum_raw[PSUM_WIDTH-1];

            wire [PSUM_WIDTH-1:0] w_sum = (w_of) ? SAT_MAX :
                                          (w_uf) ? SAT_MIN : w_sum_raw;

            // w_sum : -N ~ N -> sigmoid x축 0 ~ (2^SIG_W - 1)
            // 하위 비트 truncate -> MSB 반전(offset binary)
            wire [SIG_W-1:0] w_addr = {~w_sum[PSUM_WIDTH-1], w_sum[PSUM_WIDTH-2 -: SIG_W-1]};

            sigmoid_mem #(
                .DATA_WIDTH (DATA_WIDTH),
                .SIG_W      (SIG_W),
                .CFG_PATH   (CFG_PATH)
            ) u_sigmoid_mem (
                .clk    (clk),
                .rstn   (rstn),
                .i_addr (w_addr),
                .i_ren  (i_en),
                .o_data (o_data[(r+1)*DATA_WIDTH-1 : r*DATA_WIDTH])
            );

        end
    endgenerate

endmodule
