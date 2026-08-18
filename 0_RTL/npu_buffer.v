//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : npu_buffer.v
// Description : Shared buffer holding every layer's input and output.
//
//               One word packs the same index of all ROW images, so a read
//               feeds sa_os.i_data directly.
//               Address map is decided by npu_top (base per layer); this module
//               only needs the total DEPTH.
//
//               Reads (CALC) and writes (LOAD / WB) never overlap in time,
//               so one single-port memory is enough.
//               Synchronous read -> 1 cycle latency, matching weight_bank.
//
//               Parameters only - no `define.
//////////////////////////////////////////////////////////////////////////////////

module npu_buffer #(
    parameter DATA_WIDTH = 8,
    parameter ROW        = 5,
    parameter DEPTH      = 844      // 입력 + 각 레이어 출력의 합
)(
    input                               clk,
    input                               rstn,

    // write : LOAD 구간(입력 픽셀) / WB 구간(활성값)
    input                               i_wen,
    input   [$clog2(DEPTH)-1:0]         i_waddr,
    input   [ROW*DATA_WIDTH-1:0]        i_wdata,

    // read : CALC 구간 -> sa_os.i_data / SCAN 구간 -> max_finder
    input                               i_ren,
    input   [$clog2(DEPTH)-1:0]         i_raddr,
    output reg [ROW*DATA_WIDTH-1:0]     o_rdata
);

    localparam WORD_W = ROW * DATA_WIDTH;

    reg [WORD_W-1:0] mem [0:DEPTH-1];

    // ---------------------------------------------------------------- write
    always @ (posedge clk) begin
        if (i_wen) begin
            mem[i_waddr] <= i_wdata;
        end
    end

    // ---------------------------------------------------------------- read
    // 출력 레지스터는 동기 리셋 (비동기로 걸면 BRAM 패킹이 나빠짐)
    always @ (posedge clk) begin
        if (!rstn) begin
            o_rdata <= {WORD_W{1'b0}};
        end else if (i_ren) begin
            o_rdata <= mem[i_raddr];
        end
    end

endmodule
