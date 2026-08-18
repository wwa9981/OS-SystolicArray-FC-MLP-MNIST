//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : pe_os.v
// Description : Output stationary PE (Processing module) 
//////////////////////////////////////////////////////////////////////////////////

module pe_os #(
    parameter DATA_WIDTH = 8
) (
    input                       clk,
    input                       rstn,

    input                       i_clr,
    input                       i_en,

    input signed [DATA_WIDTH-1:0] i_data,
    input signed [DATA_WIDTH-1:0] i_weight,

    output  [DATA_WIDTH-1:0]    o_data,
    output  [DATA_WIDTH-1:0]    o_weight,
    output  [2*DATA_WIDTH-1:0]  o_mul,
    output  [2*DATA_WIDTH-1:0]  o_sum
);

    localparam PROD_WIDTH = 2 * DATA_WIDTH;

    reg  [DATA_WIDTH-1:0] r_data;
    reg  [DATA_WIDTH-1:0] r_weight;
    reg  signed [PROD_WIDTH-1:0] r_sum;

    wire signed [PROD_WIDTH-1:0] w_mul = i_data * i_weight;
    wire signed [PROD_WIDTH-1:0] w_sum = r_sum + w_mul;
    wire of = w_sum[PROD_WIDTH-1] && !r_sum[PROD_WIDTH-1] && !w_mul[PROD_WIDTH-1];
    wire uf = !w_sum[PROD_WIDTH-1] && r_sum[PROD_WIDTH-1] && w_mul[PROD_WIDTH-1];

    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            r_sum       <= 'h0;
            r_data      <= 'h0;
            r_weight    <= 'h0;
        end else if (i_clr) begin
            r_sum       <= 'h0;
            r_data      <= 'h0;
            r_weight    <= 'h0;
        end else begin
            if (i_en) begin
                if (of) begin
                    r_sum       <= {1'b0, {(PROD_WIDTH-1){1'b1}}};  // saturate
                end else if (uf) begin
                    r_sum       <= {1'b1, {(PROD_WIDTH-1){1'b0}}};  // saturate
                end else begin
                    r_sum       <= r_sum + w_mul;
                end
            end else begin
                r_sum       <= r_sum;
            end
            r_data      <= i_data;
            r_weight    <= i_weight;
        end
    end

    assign o_mul    = w_mul;
    assign o_data   = r_data;
    assign o_weight = r_weight;
    assign o_sum    = r_sum;

endmodule