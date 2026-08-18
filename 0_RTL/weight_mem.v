//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : weight_mem.v
// Description : Weight ROM for one systolic-array column (bank).
//               Bank b holds neurons b, b+COL, b+2*COL, ... so that the COL
//               neurons of one group live in COL different banks and can all be
//               read in the same cycle. Each neuron's w_<layer>_<n>.mif is
//               loaded into its own sub-range of the bank array, so the source
//               files stay split per neuron - no on-disk merging needed.
//
//               bank address = group * WEIGHT_PER_NEURON + k
//               synchronous (registered) read -> 1 cycle latency, BRAM friendly
//
//               Parameters only - no `define. Layer input counts are derived:
//                   L2_WEIGHT = L1_NEURON,  L3_WEIGHT = L2_NEURON
//               (레이어 N 의 입력 개수 = 레이어 N-1 의 뉴런 개수)
//////////////////////////////////////////////////////////////////////////////////

module weight_mem #(
    parameter BANK       = 0,
    parameter DATA_WIDTH = 8,
    parameter COL        = 5,
    parameter DATA_LENGTH = 784,    // 입력 벡터 길이 (= 이미지 1장의 픽셀 수)
    parameter L1_NEURON  = 30,
    parameter L2_NEURON  = 20,
    parameter L3_NEURON  = 10,
    parameter CFG_PATH   = ""
) (
    input                                               clk,
    input                                               rstn,

    input                                               i_ren,          // read enable
    input       [1:0]                                   i_layer_idx,    // 0 = L1, 1 = L2, 2 = L3
    input       [$clog2((L1_NEURON+COL-1)/COL)-1:0]     i_group_idx,    // neuron group
    input       [$clog2(DATA_LENGTH)-1:0]               i_weight_idx,   // weight index (0 .. W-1)

    output      [DATA_WIDTH-1:0]                        o_weight
);

    // 레이어 N 의 입력 개수 = 레이어 N-1 의 뉴런 개수.
    // 레이어 1 의 입력은 이미지 그 자체이므로 DATA_LENGTH 가 곧 L1_WEIGHT.
    localparam L1_WEIGHT = DATA_LENGTH;
    localparam L2_WEIGHT = L1_NEURON;
    localparam L3_WEIGHT = L2_NEURON;

    // 뱅크당 뉴런 수. NEURON이 COL로 나누어떨어지지 않으면 앞쪽 뱅크가 하나씩
    // 더 가져가므로, 깊이는 올림(ceil)으로 잡아야 한다.
    //   COL=5 -> L1=6, L2=4, L3=2   (딱 나누어떨어짐)
    //   COL=4 -> L1=8, L2=5, L3=3   (bank0,1만 실제로 최대치를 씀)
    localparam L1_NEURON_PER_BANK = (L1_NEURON+COL-1) / COL;
    localparam L2_NEURON_PER_BANK = (L2_NEURON+COL-1) / COL;
    localparam L3_NEURON_PER_BANK = (L3_NEURON+COL-1) / COL;

    localparam L1_DEPTH = L1_NEURON_PER_BANK * L1_WEIGHT;
    localparam L2_DEPTH = L2_NEURON_PER_BANK * L2_WEIGHT;
    localparam L3_DEPTH = L3_NEURON_PER_BANK * L3_WEIGHT;

    reg [DATA_WIDTH-1:0] rom_l1 [0:L1_DEPTH-1];
    reg [DATA_WIDTH-1:0] rom_l2 [0:L2_DEPTH-1];
    reg [DATA_WIDTH-1:0] rom_l3 [0:L3_DEPTH-1];

    // ---------------------------------------------------------------- boot
    // 뉴런별 파일을 배열의 [n*W : (n+1)*W-1] 구간에 각각 적재.
    // 파일명은 $sformatf 없이(=Verilog-2001 범위 내에서) ASCII 조립한다.
    // 뉴런 인덱스는 최대 2자리(0~29)이므로 자릿수만 나눠 처리하면 된다.
    integer   i, n, idx;
    reg [7:0] c_hi, c_lo;   // 인덱스 각 자리의 ASCII 문자 ("0"=48이므로 "0"+n = 숫자 n의 문자)

    initial begin
        // NEURON이 COL로 나누어떨어지지 않는 뱅크는 뒷부분이 빈 채로 남으므로,
        // x가 돌아다니지 않게 먼저 0으로 채워둔다.
        for (i=0; i<L1_DEPTH; i=i+1) rom_l1[i] = {DATA_WIDTH{1'b0}};
        for (i=0; i<L2_DEPTH; i=i+1) rom_l2[i] = {DATA_WIDTH{1'b0}};
        for (i=0; i<L3_DEPTH; i=i+1) rom_l3[i] = {DATA_WIDTH{1'b0}};

        // ---- layer 1 ----
        for (n=0; n<L1_NEURON_PER_BANK; n=n+1) begin
            idx  = BANK + n*COL;
            c_hi = "0" + (idx / 10);
            c_lo = "0" + (idx % 10);
            if (idx < L1_NEURON) begin
                if (idx < 10)
                    $readmemb({CFG_PATH, "weight/w_1_", c_lo, ".mif"}, rom_l1, n*L1_WEIGHT, (n+1)*L1_WEIGHT - 1);
                else
                    $readmemb({CFG_PATH, "weight/w_1_", c_hi, c_lo, ".mif"}, rom_l1, n*L1_WEIGHT, (n+1)*L1_WEIGHT - 1);
            end
        end
        // ---- layer 2 ----
        for (n=0; n<L2_NEURON_PER_BANK; n=n+1) begin
            idx  = BANK + n*COL;
            c_hi = "0" + (idx / 10);
            c_lo = "0" + (idx % 10);
            if (idx < L2_NEURON) begin
                if (idx < 10)
                    $readmemb({CFG_PATH, "weight/w_2_", c_lo, ".mif"}, rom_l2, n*L2_WEIGHT, (n+1)*L2_WEIGHT - 1);
                else
                    $readmemb({CFG_PATH, "weight/w_2_", c_hi, c_lo, ".mif"}, rom_l2, n*L2_WEIGHT, (n+1)*L2_WEIGHT - 1);
            end
        end
        // ---- layer 3 ----
        for (n=0; n<L3_NEURON_PER_BANK; n=n+1) begin
            idx  = BANK + n*COL;
            c_hi = "0" + (idx / 10);
            c_lo = "0" + (idx % 10);
            if (idx < L3_NEURON) begin
                if (idx < 10)
                    $readmemb({CFG_PATH, "weight/w_3_", c_lo, ".mif"}, rom_l3, n*L3_WEIGHT, (n+1)*L3_WEIGHT - 1);
                else
                    $readmemb({CFG_PATH, "weight/w_3_", c_hi, c_lo, ".mif"}, rom_l3, n*L3_WEIGHT, (n+1)*L3_WEIGHT - 1);
            end
        end
    end

    // ---------------------------------------------------------------- read
    // 주소는 레이어별 stride로 따로 계산된다. 주소 범위는 npu_top이
    // "현재 레이어"에 대해서만 보장해줄 수 있으므로, 나머지 두 ROM은
    // read enable로 아예 접근하지 않는다 (범위 밖 접근/불필요한 전력 제거).
    wire [31:0] w_addr_l1 = i_group_idx * L1_WEIGHT + i_weight_idx;
    wire [31:0] w_addr_l2 = i_group_idx * L2_WEIGHT + i_weight_idx;
    wire [31:0] w_addr_l3 = i_group_idx * L3_WEIGHT + i_weight_idx;

    reg [DATA_WIDTH-1:0] r_weight_l1, r_weight_l2, r_weight_l3;
    reg [1:0]            r_layer;

    // ROM 출력 레지스터는 "동기" 리셋으로 둔다.
    always @ (posedge clk) begin
        if (!rstn) begin
            r_layer <= 0;
        end else begin
            r_layer <= i_layer_idx;
        end
    end
    always @ (posedge clk) begin
        if (!rstn) begin
            r_weight_l1 <= 0;
        end else begin
            if (i_ren && i_layer_idx == 2'd0) begin
                r_weight_l1 <= rom_l1[w_addr_l1];
            end
        end
    end
    always @ (posedge clk) begin
        if (!rstn) begin
            r_weight_l2 <= 0;
        end else begin
            if (i_ren && i_layer_idx == 2'd1) begin
                r_weight_l2 <= rom_l2[w_addr_l2];
            end
        end
    end
    always @ (posedge clk) begin
        if (!rstn) begin
            r_weight_l3 <= 0;
        end else begin
            if (i_ren && i_layer_idx == 2'd2) begin
                r_weight_l3 <= rom_l3[w_addr_l3];
            end
        end
    end

    assign o_weight = (r_layer==2'd0) ? r_weight_l1 :
                      (r_layer==2'd1) ? r_weight_l2 :
                      (r_layer==2'd2) ? r_weight_l3 : 'h0;

endmodule
