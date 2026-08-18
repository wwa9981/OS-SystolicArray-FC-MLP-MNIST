//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : sa_os.v
// Description : Systolic Array (Output-Stationary)
//////////////////////////////////////////////////////////////////////////////////

module sa_os #(
    parameter DATA_WIDTH = 8,
    parameter ROW        = 5,
    parameter COL        = 5
) (
    input                                   clk,
    input                                   rstn,

    input                                   i_clr,
    input                                   i_en,

    input         [DATA_WIDTH*ROW-1:0]      i_data,     // w_data[12],w_data[8],w_data[4],w_data[0]
    input         [DATA_WIDTH*COL-1:0]      i_weight,   // w_weight[3],w_weight[2],w_weight[1],w_weight[0]

    output [2*DATA_WIDTH*ROW*COL-1:0]       o_mul,  // for debug
    output [2*DATA_WIDTH*ROW*COL-1:0]       o_sum,

    output                                  o_done  // pulses 1 cycle once every PE has finished draining
);

    localparam PROD_WIDTH = 2 * DATA_WIDTH;

    wire [DATA_WIDTH-1:0] w_data   [0:ROW*(COL+1)-1]; // w0 PE0 w1 PE1 w2 PE2 w3 PE3 w4
    wire [DATA_WIDTH-1:0] w_weight [0:(ROW+1)*COL-1]; // [w0 w1 w2 w3] [w4 w5 w6 w7] ... []

    //        07:00  15:08  23:16  31:24
    // 07:00  PE0    PE1    PE2    PE3
    // 15:08  PE4    PE5    PE6    PE7
    // 23:16  PE8    PE9    PE10   PE11
    // 31:24  PE12   PE13   PE14   PE15

    ///////////////////////////// edit in here ////////////////////////////////

    // input skew buffers: row r's data and column c's weight are delayed by
    // r / c cycles respectively before entering the array, so operands that
    // must meet at the same PE at the same time are staggered by 1 cycle
    // per line.
    wire [DATA_WIDTH-1:0] w_data_skew   [0:ROW-1];
    wire [DATA_WIDTH-1:0] w_weight_skew [0:COL-1];

    // flattened 1-D skew buffers, triangular layout: row/col r occupies
    // (r+1) consecutive slots starting at BASE=r*(r+1)/2, each slot a
    // 1-cycle delay register - slot 0 registers the external input, slots
    // 1..r each register the previous slot. e.g. for ROW=4: row0->[0],
    // row1->[1,2], row2->[3,4,5], row3->[6,7,8,9] (10 = 1+2+3+4 entries).
    localparam DATA_SKEW_SIZE   = ROW*(ROW+1)/2;
    localparam WEIGHT_SKEW_SIZE = COL*(COL+1)/2;

    reg  [DATA_WIDTH-1:0] r_data_skew   [0:DATA_SKEW_SIZE-1];
    reg  [DATA_WIDTH-1:0] r_weight_skew [0:WEIGHT_SKEW_SIZE-1];

    genvar sr, sc, sk;
    generate
        for (sr = 0; sr < ROW; sr = sr + 1) begin : DATA_SKEW_ROW
            localparam integer BASE = sr*(sr+1)/2;

            // slot 0: registers the external input
            always @(posedge clk or negedge rstn) begin
                if (!rstn)
                    r_data_skew[BASE] <= 'h0;
                else if (i_clr)
                    r_data_skew[BASE] <= 'h0;
                else
                    r_data_skew[BASE] <= i_data[(sr+1)*DATA_WIDTH-1 : sr*DATA_WIDTH];
            end

            for (sk = 1; sk <= sr; sk = sk + 1) begin : DATA_SKEW_STAGE
                always @(posedge clk or negedge rstn) begin
                    if (!rstn)
                        r_data_skew[BASE+sk] <= 'h0;
                    else if (i_clr)
                        r_data_skew[BASE+sk] <= 'h0;
                    else
                        r_data_skew[BASE+sk] <= r_data_skew[BASE+sk-1];
                end
            end

            assign w_data_skew[sr] = r_data_skew[BASE+sr];
        end

        for (sc = 0; sc < COL; sc = sc + 1) begin : WEIGHT_SKEW_COL
            localparam integer BASE = sc*(sc+1)/2;

            // slot 0: registers the external input
            always @(posedge clk or negedge rstn) begin
                if (!rstn)
                    r_weight_skew[BASE] <= 'h0;
                else if (i_clr)
                    r_weight_skew[BASE] <= 'h0;
                else
                    r_weight_skew[BASE] <= i_weight[(sc+1)*DATA_WIDTH-1 : sc*DATA_WIDTH];
            end

            for (sk = 1; sk <= sc; sk = sk + 1) begin : WEIGHT_SKEW_STAGE
                always @(posedge clk or negedge rstn) begin
                    if (!rstn)
                        r_weight_skew[BASE+sk] <= 'h0;
                    else if (i_clr)
                        r_weight_skew[BASE+sk] <= 'h0;
                    else
                        r_weight_skew[BASE+sk] <= r_weight_skew[BASE+sk-1];
                end
            end

            assign w_weight_skew[sc] = r_weight_skew[BASE+sc];
        end
    endgenerate

    // i_en pipeline: PE(r,c) needs i_en delayed by exactly (r+c+1) cycles so
    // it lines up with the operand pair that the data/weight skew delivers
    // to that PE - otherwise the last few streamed inputs arrive at deeper
    // PEs after i_en has already gone low at the boundary, and those MACs
    // get silently dropped. Since i_en isn't itself split per row/col like
    // data/weight are, each row gets ONE combined skew+hop chain of length
    // (r+COL) registers - tap index (r+c) gives delay (r+c+1), matching the
    // data/weight arrival time exactly - structurally a 1-bit version of
    // the data path (skew stage + per-column hop, unified into one chain).
    localparam EN_PIPE_SIZE = ROW*COL + ROW*(ROW-1)/2;

    reg r_en_pipe [0:EN_PIPE_SIZE-1];

    genvar er, ek;
    generate
        for (er = 0; er < ROW; er = er + 1) begin : EN_PIPE_ROW
            localparam integer EN_BASE = er*COL + er*(er-1)/2;
            localparam integer EN_LEN  = er + COL;

            // stage 0: registers the top-level i_en
            always @(posedge clk or negedge rstn) begin
                if (!rstn)
                    r_en_pipe[EN_BASE] <= 1'b0;
                else if (i_clr)
                    r_en_pipe[EN_BASE] <= 1'b0;
                else
                    r_en_pipe[EN_BASE] <= i_en;
            end

            for (ek = 1; ek < EN_LEN; ek = ek + 1) begin : EN_PIPE_STAGE
                always @(posedge clk or negedge rstn) begin
                    if (!rstn)
                        r_en_pipe[EN_BASE+ek] <= 1'b0;
                    else if (i_clr)
                        r_en_pipe[EN_BASE+ek] <= 1'b0;
                    else
                        r_en_pipe[EN_BASE+ek] <= r_en_pipe[EN_BASE+ek-1];
                end
            end
        end
    endgenerate

    ///////////////////////////// edit in here ////////////////////////////////

    genvar r, c;
    generate
        // w_data[0], w_data[4], w_data[8], w_data[12] = i_data 
        for (r = 0; r < ROW; r = r + 1) begin : DATA_IN
            //assign w_data[r*(COL+1)] = i_data[(r+1)*DATA_WIDTH-1 : r*DATA_WIDTH];
            assign w_data[r*(COL+1)] = w_data_skew[r];
        end
        // w_weight[0], w_weight[1], w_weight[2], w_weight[3] = i_weight
        for (c = 0; c < COL; c = c + 1) begin : WEIGHT_IN
            //assign w_weight[c] = i_weight[(c+1)*DATA_WIDTH-1 : c*DATA_WIDTH];
            assign w_weight[c] = w_weight_skew[c];
        end

        for (r = 0; r < ROW; r = r + 1) begin : PE_ROW
            for (c = 0; c < COL; c = c + 1) begin : PE_COL
                pe_os #(
                    .DATA_WIDTH (DATA_WIDTH)
                ) u_pe (
                    .clk      (clk),
                    .rstn     (rstn),
                    .i_clr    (i_clr),
                    .i_en     (r_en_pipe[r*COL + r*(r-1)/2 + r + c]),
                    .i_data   (w_data[r*(COL+1)+c]),
                    .i_weight (w_weight[r*COL+c]),
                    .o_data   (w_data[r*(COL+1)+(c+1)]),
                    .o_weight (w_weight[(r+1)*COL+c]),
                    .o_mul    (o_mul[(r*COL+c+1)*PROD_WIDTH-1:(r*COL+c)*PROD_WIDTH]),
                    .o_sum    (o_sum[(r*COL+c+1)*PROD_WIDTH-1:(r*COL+c)*PROD_WIDTH])
                );
            end
        end
    endgenerate

    ///////////////////////////// end flag logic ////////////////////////////////

    // i_en is broadcast to every PE unchanged (not skewed), so a stream of
    // i_en pulses takes LATENCY = ROW+COL-1 cycles to reach and be consumed
    // by the last PE(ROW-1,COL-1). "busy" is a sliding OR-window of the last
    // LATENCY+1 samples of i_en: it stays 1 from the cycle i_en is asserted
    // until the cycle the deepest PE has consumed it. "done" pulses for one
    // cycle exactly when busy falls back to 0, i.e. once every PE has fully
    // drained whatever was last enabled.
    localparam LATENCY = ROW + COL - 1;

    localparam IDLE = 0;
    localparam RUN  = 1;
    localparam DONE = 2;

    reg [LATENCY:0] r_en_hist;
    reg             r_busy_d;

    always @(posedge clk or negedge rstn) begin
        if (!rstn)
            r_en_hist <= 'h0;
        else if (i_clr)
            r_en_hist <= 'h0;
        else
            r_en_hist <= {r_en_hist[LATENCY-1:0], i_en};
    end

    wire w_busy = |r_en_hist;

    always @(posedge clk or negedge rstn) begin
        if (!rstn)
            r_busy_d <= 1'b0;
        else if (i_clr)
            r_busy_d <= 1'b0;
        else
            r_busy_d <= w_busy;
    end

    assign o_done = r_busy_d & ~w_busy;

    ///////////////////////////// end flag logic ////////////////////////////////

endmodule
