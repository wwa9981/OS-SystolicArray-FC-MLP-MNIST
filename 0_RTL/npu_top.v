//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : npu_top.v
// Description : 3-layer MLP inference top (batch = ROW images, fixed).
//////////////////////////////////////////////////////////////////////////////////

module npu_top #(
    // ---- 여기 있는 값만 외부에서 받는다. 나머지는 전부 아래 localparam 으로 계산됨.
    parameter DATA_WIDTH = 8,       // 활성값 / weight 1개의 비트폭
    parameter ROW        = 5,       // systolic array 행 = 한 번에 처리하는 이미지 수(batch)
    parameter COL        = 5,       // systolic array 열 = 한 번에 처리하는 뉴런 수
    parameter DATA_LENGTH = 784,    // 입력 벡터 길이 (= 이미지 1장의 픽셀 수)
    parameter L1_NEURON  = 30,      // 레이어 1 뉴런 수
    parameter L2_NEURON  = 20,      // 레이어 2 뉴런 수
    parameter L3_NEURON  = 10,      // 레이어 3 뉴런 수 (= 분류 클래스 수)
    parameter SIG_W      = 10,      // sigmoid LUT 주소 폭 (해상도)
    parameter CFG_PATH   = "../0_RTL/"      // weight / bias / sigmoid .mif 경로
)(
    input                                       clk,
    input                                       rstn,

    // ---- control
    input                                       i_start,    // 1 pulse -> LOAD 시작

    // ---- input stream (AXI4-Stream slave)
    input                                       i_tvalid,
    output                                      o_tready,
    input                                       i_tlast,
    input  [DATA_WIDTH*ROW-1:0]                 i_tdata,    // 이미지 ROW장의 픽셀 1개씩

    // ---- result
    //   포트 폭에는 body 의 localparam 을 쓸 수 없으므로 parameter 로 직접 계산한다.
    output [ROW*$clog2(L3_NEURON)-1:0]          o_result,   // 이미지별 예측 숫자 (0 .. L3_NEURON-1)
    output                                      o_irq,      // 추론 완료. i_start 가 올 때까지 유지
    output                                      o_warn      // tlast 와 입력 개수 불일치. i_start 까지 유지
);

    // ---------------------------------------------------------------- state
    localparam S_IDLE   = 3'd0;
    localparam S_LOAD   = 3'd1;
    localparam S_CLR    = 3'd2;
    localparam S_CALC   = 3'd3;
    localparam S_DRAIN  = 3'd4;
    localparam S_WB     = 3'd5;
    localparam S_SCAN   = 3'd6;
    localparam S_DONE   = 3'd7;

    // ---------------------------------------------------------------- derived
    localparam PSUM_WIDTH   = 2 * DATA_WIDTH;                   // 누산기 폭

    // 레이어 N 의 입력 개수 = 레이어 N-1 의 뉴런 개수.
    // 레이어 1 의 입력은 이미지 그 자체이므로 DATA_LENGTH 가 곧 L1_WEIGHT.
    localparam L1_WEIGHT    = DATA_LENGTH;                      // 784
    localparam L2_WEIGHT    = L1_NEURON;                        // 30
    localparam L3_WEIGHT    = L2_NEURON;                        // 20

    // 뉴런을 COL 개씩 묶은 그룹 수 (나누어떨어지지 않으면 올림)
    localparam L1_GRP       = (L1_NEURON + COL - 1) / COL;      // 6
    localparam L2_GRP       = (L2_NEURON + COL - 1) / COL;      // 4
    localparam L3_GRP       = (L3_NEURON + COL - 1) / COL;      // 2
    localparam GRP_MAX      = L1_GRP;

    localparam GRP_W        = $clog2(GRP_MAX);
    localparam COL_W        = $clog2(COL);
    localparam MAX_W        = $clog2(L3_NEURON);
    localparam WGT_AW       = $clog2(L1_WEIGHT);

    // 공용 버퍼 주소맵 : 입력 + 각 레이어 출력
    localparam BUF_IN_BASE  = 0;
    localparam BUF_L1_BASE  = L1_WEIGHT;
    localparam BUF_L2_BASE  = BUF_L1_BASE + L1_NEURON;
    localparam BUF_L3_BASE  = BUF_L2_BASE + L2_NEURON;
    localparam BUF_DEPTH    = BUF_L3_BASE + L3_NEURON;
    localparam BUF_AW       = $clog2(BUF_DEPTH);

    reg [2:0]           c_state, n_state;

    // ---------------------------------------------------------------- wires
    wire                          w_mm_done;
    wire [DATA_WIDTH*COL-1:0]     w_weight;
    wire [DATA_WIDTH*COL-1:0]     w_bias;
    wire [PSUM_WIDTH*ROW*COL-1:0] w_psum;
    wire [DATA_WIDTH*ROW-1:0]     w_act_data;
    wire [DATA_WIDTH*ROW-1:0]     w_buf_rdata;

    // ---------------------------------------------------------------- counter
    reg [1:0]           r_layer_cnt;    // 0 = L1, 1 = L2, 2 = L3
    reg [GRP_W-1:0]     r_group_cnt;    // 뉴런 그룹
    reg [WGT_AW-1:0]    r_weight_cnt;   // CALC 의 k (0 .. W-1)
    reg [BUF_AW-1:0]    r_load_cnt;     // LOAD 의 워드 카운트
    reg [COL_W:0]       r_wb_cnt;       // WB 의 열 카운트 (0 .. COL)
    reg [MAX_W:0]       r_scan_cnt;     // SCAN 의 뉴런 카운트 (0 .. L3_NEURON)

    reg                 r_sa_en;        // 메모리 1 cycle latency 보상용
    reg                 r_irq;
    reg                 r_warn;

    // ---------------------------------------------------------------- layer decode
    reg [WGT_AW-1:0]   w_num_weight;   // 이번 레이어의 입력 개수 W
    reg [GRP_W:0]      w_num_group;    // 이번 레이어의 그룹 수
    reg [BUF_AW-1:0]   w_read_base;
    reg [BUF_AW-1:0]   w_write_base;

    always @ (*) begin
        case (r_layer_cnt)
            2'd0 : begin                    // Layer 1
                w_num_weight = L1_WEIGHT;
                w_num_group  = L1_GRP;
                w_read_base  = BUF_IN_BASE;
                w_write_base = BUF_L1_BASE;
            end
            2'd1 : begin                    // Layer 2
                w_num_weight = L2_WEIGHT;
                w_num_group  = L2_GRP;
                w_read_base  = BUF_L1_BASE;
                w_write_base = BUF_L2_BASE;
            end
            default : begin                 // Layer 3
                w_num_weight = L3_WEIGHT;
                w_num_group  = L3_GRP;
                w_read_base  = BUF_L2_BASE;
                w_write_base = BUF_L3_BASE;
            end
        endcase
    end

    wire w_last_weight = (r_weight_cnt == w_num_weight - 1);
    wire w_last_group  = (r_group_cnt  == w_num_group  - 1);
    wire w_last_layer  = (r_layer_cnt  == 2'd2);   // 0,1,2 -> 2 가 마지막
    wire w_hs          = i_tvalid & o_tready;                   // stream handshake
    wire w_last_load   = w_hs & ((r_load_cnt == L1_WEIGHT-1) | i_tlast);

    // ---------------------------------------------------------------- FSM
    always @ (posedge clk or negedge rstn) begin
        if (!rstn) c_state <= S_IDLE;
        else       c_state <= n_state;
    end

    always @ (*) begin
        n_state = c_state;
        case (c_state)
            S_IDLE  : if (i_start)      n_state = S_LOAD;
            S_LOAD  : if (w_last_load)  n_state = S_CLR;
            S_CLR   :                   n_state = S_CALC;
            S_CALC  : if (w_last_weight)n_state = S_DRAIN;
            S_DRAIN : if (w_mm_done)    n_state = S_WB;
            S_WB    : if (r_wb_cnt == COL) begin
                          if (!w_last_group)      n_state = S_CLR;   // 다음 그룹
                          else if (!w_last_layer) n_state = S_CLR;   // 다음 레이어
                          else                    n_state = S_SCAN;  // 추론 완료
                      end
            S_SCAN  : if (r_scan_cnt == L3_NEURON) n_state = S_DONE;
            S_DONE  :                   n_state = S_IDLE;
            default :                   n_state = S_IDLE;
        endcase
    end

    // ---------------------------------------------------------------- counters
    always @ (posedge clk or negedge rstn) begin
        if (!rstn) begin
            r_layer_cnt  <= 2'd0;
            r_group_cnt  <= 'h0;
            r_weight_cnt <= 'h0;
            r_load_cnt   <= 'h0;
            r_wb_cnt     <= 'h0;
            r_scan_cnt   <= 'h0;
        end else begin
            case (c_state)
                S_IDLE : begin
                    r_layer_cnt  <= 2'd0;
                    r_group_cnt  <= 'h0;
                    r_weight_cnt <= 'h0;
                    r_load_cnt   <= 'h0;
                    r_wb_cnt     <= 'h0;
                    r_scan_cnt   <= 'h0;
                end

                S_LOAD : begin
                    if (w_last_load)  r_load_cnt <= 'h0;
                    else if (w_hs)    r_load_cnt <= r_load_cnt + 'h1;
                end

                S_CLR : begin
                    r_weight_cnt <= 'h0;
                    r_wb_cnt     <= 'h0;
                end

                S_CALC : begin
                    r_weight_cnt <= r_weight_cnt + 'h1;
                end

                S_WB : begin
                    if (r_wb_cnt == COL) begin
                        r_wb_cnt <= 'h0;
                        if (!w_last_group) begin
                            r_group_cnt <= r_group_cnt + 'h1;       // 다음 그룹
                        end else begin
                            r_group_cnt <= 'h0;                     // 다음 레이어
                            r_layer_cnt <= r_layer_cnt + 'h1;
                        end
                    end else begin
                        r_wb_cnt <= r_wb_cnt + 'h1;
                    end
                end

                S_SCAN : begin
                    r_scan_cnt <= r_scan_cnt + 'h1;
                end

                default : ;
            endcase
        end
    end

    // sa_os 에 넣는 en 은 메모리 read latency(1) 만큼 늦춰야 데이터와 정렬된다
    always @ (posedge clk or negedge rstn) begin
        if (!rstn) r_sa_en <= 1'b0;
        else       r_sa_en <= (c_state == S_CALC);
    end

    // ---------------------------------------------------------------- control
    wire w_sa_clr = (c_state == S_CLR);

    // buffer read : CALC(입력 스트리밍) / SCAN(L3 결과 스캔)
    wire w_buf_ren   = (c_state == S_CALC) |
                       ((c_state == S_SCAN) & (r_scan_cnt < L3_NEURON));
    wire [BUF_AW-1:0] w_buf_raddr = (c_state == S_SCAN) ?
                                     (BUF_L3_BASE + {{(BUF_AW-MAX_W-1){1'b0}}, r_scan_cnt}) :
                                     (w_read_base  + r_weight_cnt[BUF_AW-1:0]);

    // buffer write : LOAD(입력 적재) / WB(활성값 기록)
    //   WB 는 activator 의 1 cycle latency 때문에 r_wb_cnt=1 부터 (열 r_wb_cnt-1) 을 기록
    wire w_buf_wen   = ((c_state == S_LOAD) & w_hs) |
                       ((c_state == S_WB)   & (r_wb_cnt != 'h0));
    wire [BUF_AW-1:0] w_buf_waddr = (c_state == S_LOAD) ?
                                     r_load_cnt :
                                     (w_write_base + r_group_cnt*COL + (r_wb_cnt - 'h1));
    wire [DATA_WIDTH*ROW-1:0] w_buf_wdata = (c_state == S_LOAD) ? i_tdata : w_act_data;

    assign o_tready = (c_state == S_LOAD);

    // ---------------------------------------------------------------- sub modules
    weight_bank #(
        .DATA_WIDTH     (DATA_WIDTH),
        .COL            (COL),
        .DATA_LENGTH    (DATA_LENGTH),
        .L1_NEURON      (L1_NEURON),
        .L2_NEURON      (L2_NEURON),
        .L3_NEURON      (L3_NEURON),
        .CFG_PATH       (CFG_PATH)
    ) u1_weight_bank (
        .clk            (clk),
        .rstn           (rstn),
        .i_ren          (c_state == S_CALC),
        .i_layer_idx    (r_layer_cnt),
        .i_group_idx    (r_group_cnt),
        .i_weight_idx   (r_weight_cnt),
        .o_weight       (w_weight)
    );

    sa_os #(
        .DATA_WIDTH     (DATA_WIDTH),
        .ROW            (ROW),
        .COL            (COL)
    ) u0_systolic_array (
        .clk            (clk),
        .rstn           (rstn),
        .i_clr          (w_sa_clr),
        .i_en           (r_sa_en),
        .i_data         (w_buf_rdata),
        .i_weight       (w_weight),
        .o_mul          (),                 // debug only
        .o_sum          (w_psum),
        .o_done         (w_mm_done)
    );

    bias_mem #(
        .DATA_WIDTH     (DATA_WIDTH),
        .COL            (COL),
        .L1_NEURON      (L1_NEURON),
        .L2_NEURON      (L2_NEURON),
        .L3_NEURON      (L3_NEURON),
        .CFG_PATH       (CFG_PATH)
    ) u2_bias_mem (
        .i_layer_idx    (r_layer_cnt),
        .i_group_idx    (r_group_cnt),
        .o_bias         (w_bias)
    );

    // 열 단위 activation : r_wb_cnt 가 곧 처리할 열 번호.
    //   r_wb_cnt 는 0..COL 까지 가는데(마지막 열의 결과를 기록하는 사이클 때문),
    //   COL 은 유효한 열이 아니므로 0 으로 눌러 psum 배열 범위 밖 접근을 막는다.
    wire w_act_en = (c_state == S_WB) & (r_wb_cnt < COL);

    activator #(
        .DATA_WIDTH     (DATA_WIDTH),
        .ROW            (ROW),
        .COL            (COL),
        .SIG_W          (SIG_W),
        .CFG_PATH       (CFG_PATH)
    ) u3_activator (
        .clk            (clk),
        .rstn           (rstn),
        .i_data         (w_psum),
        .i_bias         (w_bias),
        .i_col          (w_act_en ? r_wb_cnt[COL_W-1:0] : {COL_W{1'b0}}),
        .i_en           (w_act_en),
        .o_data         (w_act_data)
    );

    // 레이어 입출력 공용 버퍼.
    //   워드 폭 = ROW*DATA_WIDTH (이미지 ROW장의 같은 인덱스 값을 한 워드로 묶음)
    //   깊이    = 784(입력) + 30(L1) + 20(L2) + 10(L3) = 844
    //   read/write 가 CALC/WB 로 시간 분리되므로 single port 로 충분
    npu_buffer #(
        .DATA_WIDTH     (DATA_WIDTH),
        .ROW            (ROW),
        .DEPTH          (BUF_DEPTH)
    ) u4_npu_buffer (
        .clk            (clk),
        .rstn           (rstn),

        .i_wen          (w_buf_wen),
        .i_waddr        (w_buf_waddr),
        .i_wdata        (w_buf_wdata),

        .i_ren          (w_buf_ren),
        .i_raddr        (w_buf_raddr),
        .o_rdata        (w_buf_rdata)
    );

    // SCAN : buffer 의 L3 영역을 순차로 읽어 이미지별 max_finder 에 흘려준다.
    //        read latency 1 이므로 r_scan_cnt=1 부터 유효 (뉴런 r_scan_cnt-1)
    wire w_mf_clr   = (c_state == S_SCAN) & (r_scan_cnt == 'h0);
    wire w_mf_valid = (c_state == S_SCAN) & (r_scan_cnt != 'h0);

    genvar img;
    generate
        for (img = 0; img < ROW; img = img + 1) begin : MAX_FINDER
            max_finder #(
                .DATA_WIDTH (DATA_WIDTH),
                .NUM_INPUT  (L3_NEURON)
            ) u5_max_finder (
                .clk        (clk),
                .rstn       (rstn),
                .i_clr      (w_mf_clr),
                .i_valid    (w_mf_valid),
                .i_data     (w_buf_rdata[(img+1)*DATA_WIDTH-1 : img*DATA_WIDTH]),
                .o_max_idx  (o_result[(img+1)*MAX_W-1 : img*MAX_W]),
                .o_done     ()
            );
        end
    endgenerate

    // ---------------------------------------------------------------- irq / warn
    // review 14번 : o_irq, o_warn 모두 다음 i_start 가 올 때까지 level 로 유지
    always @ (posedge clk or negedge rstn) begin
        if (!rstn)                                          r_irq <= 1'b0;
        else if (i_start)                                   r_irq <= 1'b0;
        else if ((c_state == S_SCAN) & (n_state == S_DONE)) r_irq <= 1'b1;
    end

    // tlast 와 784 count 불일치 (review 14번 : 관대하게 진행하되 flag 만 세움)
    //   early : 784 워드를 다 받기 전에 tlast 가 옴
    //   late  : 784 워드를 다 받았는데 tlast 가 없음
    wire w_warn_early = (c_state == S_LOAD) & w_hs &  i_tlast & (r_load_cnt != L1_WEIGHT-1);
    wire w_warn_late  = (c_state == S_LOAD) & w_hs & ~i_tlast & (r_load_cnt == L1_WEIGHT-1);

    always @ (posedge clk or negedge rstn) begin
        if (!rstn)                            r_warn <= 1'b0;
        else if (i_start)                     r_warn <= 1'b0;
        else if (w_warn_early | w_warn_late)  r_warn <= 1'b1;
    end

    assign o_irq  = r_irq;
    assign o_warn = r_warn;

endmodule
