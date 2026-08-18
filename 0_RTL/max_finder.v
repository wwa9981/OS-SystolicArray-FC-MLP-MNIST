//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : max_finder.v
// Description : Streaming argmax over one image's L3 outputs.
//               Parameters only - no `define.
//////////////////////////////////////////////////////////////////////////////////

module max_finder #(
    parameter DATA_WIDTH = 8,
    parameter NUM_INPUT  = 10       // 스캔할 값의 개수 (= L3_NEURON)
)(
    input                                   clk,
    input                                   rstn,

    input                                   i_clr,
    input                                   i_valid,
    input   [DATA_WIDTH-1:0]                i_data,     // 점수 1개 (뉴런 1개분)

    output  [$clog2(NUM_INPUT)-1:0]         o_max_idx,
    output                                  o_done
);

    localparam OUT_WIDTH = $clog2(NUM_INPUT);

    reg [DATA_WIDTH-1:0]    r_max_val;  // 비교용 (실제 점수)
    reg [OUT_WIDTH-1:0]     r_max_idx;  // 출력용 (예측 숫자)
    reg [OUT_WIDTH-1:0]     r_cnt;      // 이번에 들어온 값이 몇 번째 뉴런인지
    reg                     r_done;

    always @ (posedge clk or negedge rstn) begin
        if (!rstn) begin
            r_max_val <= 'h0;
            r_max_idx <= 'h0;
            r_cnt     <= 'h0;
            r_done    <= 'h0;
        end else if (i_clr) begin
            r_max_val <= 'h0;
            r_max_idx <= 'h0;
            r_cnt     <= 'h0;
            r_done    <= 'h0;
        end else if (i_valid) begin
            if (i_data > r_max_val) begin
                r_max_val <= i_data;
                r_max_idx <= r_cnt;
            end

            if (r_cnt == NUM_INPUT-1) begin
                r_done <= 1'b1;
            end else begin
                r_cnt  <= r_cnt + 'h1;
            end
        end
    end

    assign o_max_idx = r_max_idx;
    assign o_done    = r_done;

endmodule
