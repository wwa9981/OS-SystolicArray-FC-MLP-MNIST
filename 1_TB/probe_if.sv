//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : probe_if.sv
// Description : npu_top 내부 신호(Systolic Array raw psum, activator 출력)를
//               DPI-C golden model과 비교하기 위한 whitebox probe.
//               RTL 파일은 전혀 건드리지 않는다 - tb_top.sv 가 자신이
//               인스턴스한 DUT(dut)의 내부 reg/wire를 계층적 경로로 읽어
//               (시뮬레이션에서만 가능한, 흔히 쓰는 방식) 이 interface 에
//               continuous assign 으로 연결해준다. (tb_review.txt OPEN-1 참조)
//////////////////////////////////////////////////////////////////////////////////

interface probe_if (input logic clk);

    // ---- Systolic Array raw psum (group 전체 COL개 뉴런 x ROW개 이미지)
    //      u0_systolic_array.o_done 이 뜨는 사이클에 유효
    logic [1:0]                        layer;      // r_layer_cnt (0=L1, 1=L2, 2=L3)
    logic [`GRP_W-1:0]                 group;      // r_group_cnt
    logic                              mm_done;    // u0_systolic_array.o_done
    logic [`PSUM_WIDTH*`ROW*`COL-1:0]  mm_out;     // u0_systolic_array.o_sum

    // ---- activator 출력 (뉴런 1개 x ROW개 이미지)
    //      activator 내부 sigmoid_mem 의 registered read 때문에 1 cycle
    //      latency 가 있다 (npu_top.v 의 "WB 는 activator 의 1 cycle latency
    //      때문에 r_wb_cnt=1 부터 (열 r_wb_cnt-1) 을 기록" 주석 참조).
    //      w_act_en/r_wb_cnt 는 "이번 사이클에 읽기 시작하는 열"이라 그대로
    //      쓰면 한 열 밀려서 잡힌다 - npu_buffer 에 실제로 쓰여지는 시점과
    //      같은 조건(c_state==S_WB && r_wb_cnt!=0)을 써서 열 번호를
    //      r_wb_cnt-1 로 보정한 act_valid/act_col 을 둔다.
    logic                              act_valid;  // (c_state==S_WB) && (r_wb_cnt!=0)
    logic [`COL_W-1:0]                 act_col;    // r_wb_cnt - 1 (보정된 열 번호)
    logic [`DATA_WIDTH*`ROW-1:0]       act_data;   // w_act_data

endinterface
