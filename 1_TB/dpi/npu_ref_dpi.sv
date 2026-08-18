//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : npu_ref_dpi.sv
// Description : dpi/npu_ref_model.c 의 golden model 함수를 SV 로 끌어오는
//               DPI-C import 선언. 이 프로젝트는 xvlog 한 번의 호출로 모든
//               1_TB/*.sv 를 같은 compilation unit 으로 컴파일하므로
//               (2_SIM/filelist_new.f 참조), package 없이 여기서 선언만 해도
//               다른 모든 파일에서 바로 호출할 수 있다. filelist_new.f 에서
//               가장 먼저 컴파일되어야 한다.
//
//               고정 크기 배열(byte data[NPU_L1_WEIGHT] 등)의 크기는
//               npu_ref_model.c 의 NPU_* 매크로와 반드시 일치해야 한다
//               (즉 npu_define.v 의 ROW/COL/L1_WEIGHT 등과 일치) -
//               tb_review.txt REMINDER 참조.
//////////////////////////////////////////////////////////////////////////////////

import "DPI-C" function void cmodel_init(input string cfg_path);

import "DPI-C" function void npu_ref_load_image(input int row, input byte data[0:`L1_WEIGHT-1]);

import "DPI-C" function void npu_ref_compute();

// psum_out[r*COL+c] : layer 의 grp 번째 그룹, (image r, column c) 의 raw MAC 합
import "DPI-C" function void npu_ref_get_psum(input int layer, input int grp, output int psum_out[0:`ROW*`COL-1]);

// act_out[r] : layer 의 (grp*COL+col) 번째 뉴런, image r 의 활성화(sigmoid) 출력
import "DPI-C" function void npu_ref_get_act(input int layer, input int grp, input int col, output byte act_out[0:`ROW-1]);

import "DPI-C" function int npu_ref_get_pred(input int row);
