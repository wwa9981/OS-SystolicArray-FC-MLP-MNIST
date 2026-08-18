/*////////////////////////////////////////////////////////////////////////////
 * GitHub      : wwa9981
 * File Name   : npu_ref_model.cpp
 * Description : npu_top 의 3-layer MLP 를 RTL(pe_os.v/sa_os.v/activator.v)과
 *               동일한 고정소수점 연산(8x8 signed 곱, 16-bit saturating
 *               accumulate, bias Q-align, sigmoid LUT offset-binary 주소)으로
 *               재현하는 DPI-C golden model.
 *
 *               weight/bias/sigmoid 는 RTL 이 읽는 것과 동일한 .mif
 *               (개행으로 구분된 8bit 이진 문자열, $readmemb 포맷) 파일을
 *               그대로 읽는다.
 *
 *               ROW/COL/DATA_WIDTH/L1..L3_WEIGHT/NEURON/SIG_W 는 현재
 *               npu_define.v 값(ROW=COL=5, DATA_WIDTH=8, L1=784/30,
 *               L2=30/20, L3=20/10, SIG_W=10)에 맞춰 하드코딩했다.
 *               npu_define.v 가 바뀌면 이 파일의 매크로도 같이 바꿔야
 *               한다 - tb_review.txt REMINDER 참조.
 *
 * DPI-C API (npu_ref_dpi.sv 의 import 선언과 1:1 대응) :
 *   void npu_ref_init(const char *cfg_path);
 *   void npu_ref_load_image(int row, const char data[NPU_L1_WEIGHT]);
 *   void npu_ref_compute(void);
 *   void npu_ref_get_psum(int layer, int grp, int psum_out[NPU_ROW*NPU_COL]);
 *   void npu_ref_get_act (int layer, int grp, int col, char act_out[NPU_ROW]);
 *   int  npu_ref_get_pred(int row);
 *
 *               DPI-C 로 SV 에서 직접 호출되는 함수들은 C++ 이름 맹글링을
 *               피하기 위해 extern "C" 로 감싼다 - 아래 "DPI-C API" 절 참조.
 *////////////////////////////////////////////////////////////////////////////

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>

/* ---- npu_define.v 와 맞춰야 하는 상수들 (REMINDER 참조) ------------------ */
#define NPU_ROW         5
#define NPU_COL         5
#define NPU_DATA_WIDTH  8

#define NPU_L1_WEIGHT   784
#define NPU_L1_NEURON   30
#define NPU_L2_WEIGHT   30
#define NPU_L2_NEURON   20
#define NPU_L3_WEIGHT   20
#define NPU_L3_NEURON   10

#define NPU_SIG_W       10
#define NPU_SIG_DEPTH   1024

namespace {

/* ---- 저장 공간 ----------------------------------------------------------- */
int8_t  g_weight_l1[NPU_L1_NEURON][NPU_L1_WEIGHT];
int8_t  g_weight_l2[NPU_L2_NEURON][NPU_L2_WEIGHT];
int8_t  g_weight_l3[NPU_L3_NEURON][NPU_L3_WEIGHT];
int8_t  g_bias_l1[NPU_L1_NEURON];
int8_t  g_bias_l2[NPU_L2_NEURON];
int8_t  g_bias_l3[NPU_L3_NEURON];
int8_t  g_sigmoid[NPU_SIG_DEPTH];

int8_t  g_pixel_in[NPU_ROW][NPU_L1_WEIGHT];

int16_t g_psum_l1[NPU_ROW][NPU_L1_NEURON];
int8_t  g_act_l1 [NPU_ROW][NPU_L1_NEURON];
int16_t g_psum_l2[NPU_ROW][NPU_L2_NEURON];
int8_t  g_act_l2 [NPU_ROW][NPU_L2_NEURON];
int16_t g_psum_l3[NPU_ROW][NPU_L3_NEURON];
int8_t  g_act_l3 [NPU_ROW][NPU_L3_NEURON];

int     g_pred[NPU_ROW];
bool    g_inited = false;

/* ---- .mif ($readmemb 포맷) 로더 ------------------------------------------ */

/* 한 줄(개행 없는 최대 8자 '0'/'1' 문자열)을 부호 있는 8bit 값으로. 짧으면
 * $readmemb 와 동일하게 왼쪽(=MSB)을 0 으로 채운 것과 같은 효과. */
int8_t parse_bin8_line(const char *line) {
    unsigned v = 0;
    for (const char *p = line; *p; p++) {
        if (*p == '0' || *p == '1') v = (v << 1) | (unsigned)(*p - '0');
        /* 그 외 문자(개행/공백/carriage return 등)는 무시 */
    }
    v &= 0xFFu;
    return (int8_t)v;   /* 8bit 그대로 재해석 -> signed */
}

void load_mif(const char *path, int8_t *dst, int count) {
    FILE *fp = fopen(path, "r");
    char line[64];
    int i = 0;

    if (!fp) {
        fprintf(stderr, "[npu_ref_model] ERROR: cannot open %s\n", path);
        exit(1);
    }
    while (i < count && fgets(line, sizeof(line), fp)) {
        dst[i++] = parse_bin8_line(line);
    }
    fclose(fp);
    if (i != count) {
        fprintf(stderr, "[npu_ref_model] ERROR: %s : expected %d lines, got %d\n",
                path, count, i);
        exit(1);
    }
}

void load_all_weights(const char *cfg_path) {
    char path[512];

    for (int n = 0; n < NPU_L1_NEURON; n++) {
        snprintf(path, sizeof(path), "%sweight/w_1_%d.mif", cfg_path, n);
        load_mif(path, g_weight_l1[n], NPU_L1_WEIGHT);
    }
    for (int n = 0; n < NPU_L2_NEURON; n++) {
        snprintf(path, sizeof(path), "%sweight/w_2_%d.mif", cfg_path, n);
        load_mif(path, g_weight_l2[n], NPU_L2_WEIGHT);
    }
    for (int n = 0; n < NPU_L3_NEURON; n++) {
        snprintf(path, sizeof(path), "%sweight/w_3_%d.mif", cfg_path, n);
        load_mif(path, g_weight_l3[n], NPU_L3_WEIGHT);
    }

    snprintf(path, sizeof(path), "%sbias/bias_l1.mif", cfg_path);
    load_mif(path, g_bias_l1, NPU_L1_NEURON);
    snprintf(path, sizeof(path), "%sbias/bias_l2.mif", cfg_path);
    load_mif(path, g_bias_l2, NPU_L2_NEURON);
    snprintf(path, sizeof(path), "%sbias/bias_l3.mif", cfg_path);
    load_mif(path, g_bias_l3, NPU_L3_NEURON);

    snprintf(path, sizeof(path), "%ssigmoid.mif", cfg_path);
    load_mif(path, g_sigmoid, NPU_SIG_DEPTH);
}

/* ---- pe_os.v 의 saturating accumulate 재현 ------------------------------- */
int16_t sat_add16(int16_t a, int16_t b) {
    int32_t s = (int32_t)a + (int32_t)b;
    if (s > 32767)  return 32767;
    if (s < -32768) return -32768;
    return (int16_t)s;
}

int16_t mac_saturate(const int8_t *data, const int8_t *weight, int n) {
    int16_t acc = 0;
    for (int k = 0; k < n; k++) {
        int16_t mul = (int16_t)((int)data[k] * (int)weight[k]);  /* 8x8 -> 16, 항상 범위 안 */
        acc = sat_add16(acc, mul);
    }
    return acc;
}

/* ---- activator.v 재현 (bias add saturate + sigmoid LUT) ------------------ */
int8_t activate(int16_t psum, int8_t bias) {
    int16_t bias_aligned = (int16_t)((int)bias * 256);  /* {bias,8'b0}, 항상 16bit 범위 안 */
    int16_t sum = sat_add16(psum, bias_aligned);
    uint16_t usum = (uint16_t)sum;
    int sign_inv = (int)(((usum >> 15) & 1u) ^ 1u);
    int mid9     = (int)((usum >> 6) & 0x1FFu);
    int addr     = (sign_inv << 9) | mid9;                /* SIG_W=10 bit */
    return g_sigmoid[addr];
}

}  // namespace

/* ---- DPI-C API ------------------------------------------------------------
 * SV 의 import "DPI-C" 는 C 링키지 심볼을 찾으므로, C++ 이름 맹글링을 막기
 * 위해 extern "C" 로 감싼다. */
extern "C" {

void cmodel_init(const char *cfg_path) {
    load_all_weights(cfg_path);
    g_inited = true;
    fprintf(stderr, "[npu_ref_model] init done (cfg_path=%s)\n", cfg_path);
}

void npu_ref_load_image(int row, const char *data /* [NPU_L1_WEIGHT] */) {
    if (row < 0 || row >= NPU_ROW) return;
    for (int k = 0; k < NPU_L1_WEIGHT; k++) g_pixel_in[row][k] = (int8_t)data[k];
}

void npu_ref_compute(void) {
    if (!g_inited) {
        fprintf(stderr, "[npu_ref_model] ERROR: npu_ref_compute() called before npu_ref_init()\n");
        exit(1);
    }

    for (int r = 0; r < NPU_ROW; r++) {
        for (int n = 0; n < NPU_L1_NEURON; n++) {
            int16_t psum = mac_saturate(g_pixel_in[r], g_weight_l1[n], NPU_L1_WEIGHT);
            g_psum_l1[r][n] = psum;
            g_act_l1[r][n]  = activate(psum, g_bias_l1[n]);
        }
        for (int n = 0; n < NPU_L2_NEURON; n++) {
            int16_t psum = mac_saturate(g_act_l1[r], g_weight_l2[n], NPU_L2_WEIGHT);
            g_psum_l2[r][n] = psum;
            g_act_l2[r][n]  = activate(psum, g_bias_l2[n]);
        }
        for (int n = 0; n < NPU_L3_NEURON; n++) {
            int16_t psum = mac_saturate(g_act_l2[r], g_weight_l3[n], NPU_L3_WEIGHT);
            g_psum_l3[r][n] = psum;
            g_act_l3[r][n]  = activate(psum, g_bias_l3[n]);
        }

        int best = 0;
        for (int n = 1; n < NPU_L3_NEURON; n++)
            if (g_act_l3[r][n] > g_act_l3[r][best]) best = n;
        g_pred[r] = best;
    }
}

/* layer 인코딩은 RTL(npu_top.v 의 r_layer_cnt) 과 동일하게 0-base 다 :
 * 0=L1, 1=L2, 2=L3 (설계팀 통보 - 원래는 1-base 였다가 reset 값이 곧
 * "Layer 1"이 되도록 0-base 로 변경됨. tb_review.txt 참조). */
void npu_ref_get_psum(int layer, int grp, int *psum_out /* [NPU_ROW*NPU_COL] */) {
    for (int r = 0; r < NPU_ROW; r++) {
        for (int c = 0; c < NPU_COL; c++) {
            int neuron = grp * NPU_COL + c;
            int16_t v;
            if      (layer == 0) v = (neuron < NPU_L1_NEURON) ? g_psum_l1[r][neuron] : 0;
            else if (layer == 1) v = (neuron < NPU_L2_NEURON) ? g_psum_l2[r][neuron] : 0;
            else                 v = (neuron < NPU_L3_NEURON) ? g_psum_l3[r][neuron] : 0;
            psum_out[r * NPU_COL + c] = (int)v;
        }
    }
}

void npu_ref_get_act(int layer, int grp, int col, char *act_out /* [NPU_ROW] */) {
    int neuron = grp * NPU_COL + col;
    for (int r = 0; r < NPU_ROW; r++) {
        int8_t v;
        if      (layer == 0) v = (neuron < NPU_L1_NEURON) ? g_act_l1[r][neuron] : 0;
        else if (layer == 1) v = (neuron < NPU_L2_NEURON) ? g_act_l2[r][neuron] : 0;
        else                 v = (neuron < NPU_L3_NEURON) ? g_act_l3[r][neuron] : 0;
        act_out[r] = (char)v;
    }
}

int npu_ref_get_pred(int row) {
    if (row < 0 || row >= NPU_ROW) return -1;
    return g_pred[row];
}

}  // extern "C"
