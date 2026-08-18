//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : sigmoid_mem.v
// Description : Sigmoid lookup table, (1<<SIG_W) x DATA_WIDTH.
//               Parameters only - no `define, so the RTL stays independent of
//               npu_define.v (which is kept for the testbench).
//////////////////////////////////////////////////////////////////////////////////

module sigmoid_mem #(
    parameter DATA_WIDTH = 8,
    parameter SIG_W      = 10,              // LUT 주소 폭 (해상도, 설계 선택값)
    parameter CFG_PATH   = ""               // .mif 파일이 있는 경로
)(
    input                           clk,
    input                           rstn,

    input       [SIG_W-1:0]         i_addr,
    input                           i_ren,
    output reg  [DATA_WIDTH-1:0]    o_data
);

    localparam SIG_DEPTH = (1 << SIG_W);

    reg [DATA_WIDTH-1:0] mem [0:SIG_DEPTH-1];

    integer i;
    initial begin
        for (i = 0; i < SIG_DEPTH; i = i + 1) begin
            mem[i] = {DATA_WIDTH{1'b0}};
        end
        $readmemb({CFG_PATH, "sigmoid.mif"}, mem);
    end

    always @ (posedge clk) begin
        if (!rstn) begin
            o_data <= {DATA_WIDTH{1'b0}};
        end else begin
            if (i_ren) begin
                o_data <= mem[i_addr];
            end
        end
    end

endmodule
