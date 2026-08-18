//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : scoreboard.sv
// Description : check result sent from monitor (pred)
//                미리 떠 둔 golden model 예측(ref_pred) 및 정답 라벨과
//                비교해 각 이미지를 아래 세 카테고리 중 하나로 분류한다
//                (tb_review.txt REMINDER-7 [ANSWER]) :
//
//                  PASS           : rtl == ref == label
//                  RTL_ERROR      : rtl != ref               (ERROR)
//                  INFERENCE_FAIL : rtl == ref, but != label (WARNING)
//////////////////////////////////////////////////////////////////////////////////

class scoreboard;
    mailbox #(batch_item) mbox_mon_scb;
    mailbox #(bit)        mbox_chk_scb;   // layer_checker -> scoreboard (print-order token)

    int result_fd;   // environment 가 열어서 넘겨주는 2_SIM/result.txt 파일 핸들 (layer_checker 와 공유)

    int batch_num;               // from environment
    int total;
    int pass_cnt;
    int rtl_error_cnt;           // rtl != ref          (RTL error)
    int inference_fail_cnt;      // rtl == ref != label (warning)
    int warn_cnt;
    int batch_cnt;
    time t_start;

    event scb_done;

    task run();
        batch_item tr;
        bit        tok;
        $display("[%0d ns][SCB] run() started.", $time);
        total = 0;
        pass_cnt = 0;
        rtl_error_cnt = 0;
        inference_fail_cnt = 0;
        warn_cnt = 0;
        batch_cnt = 0;
        t_start = $time;

        while (batch_cnt < batch_num) begin
            mbox_mon_scb.get(tr);
            mbox_chk_scb.get(tok);   // wait until layer_checker output writing
            check_batch(tr);
            batch_cnt++;
        end

        report();
        ->scb_done;
    endtask

    function void check_batch(batch_item tr);
        for (int i = 0; i < `ROW; i++) begin
            automatic bit rtl_eq_ref, ref_eq_label;
            automatic string cat, line;

            if (!tr.valid[i]) begin     // empty line skip
                line = "[SCB] [SKIP] (padding)";
                $fdisplay(result_fd, "%s", line);
                $display("[%0d ns]%s   # image%0d", $time, line, i);
                continue;
            end

            total++;
            rtl_eq_ref   = (tr.img[i].pred     === tr.img[i].ref_pred);
            ref_eq_label = (tr.img[i].ref_pred === int'(tr.img[i].label));

            if (!rtl_eq_ref) begin
                rtl_error_cnt++;
                cat = "RTL_ERROR";
            end else if (!ref_eq_label) begin
                inference_fail_cnt++;
                cat = "INFERENCE_FAIL";
            end else begin
                pass_cnt++;
                cat = "PASS";
            end

            line = $sformatf("[SCB] [%s] RTL : %0d , REF_C : %0d , LABEL : %0d",
                              cat, tr.img[i].pred, tr.img[i].ref_pred, tr.img[i].label);
            $fdisplay(result_fd, "%s", line);       // write to layer log file
            $display("[%0d ns]%s", $time, line);    // terminal display
        end
        if (tr.warn) begin
            warn_cnt++;
            $display("[%0d ns][SCB] [WARN] o_warn asserted (tlast / count mismatch) - batch %s", $time, tr.tag);
        end
    endfunction

    function void report();
        $display("=========================================================");
        $display(" [SCB] SIMULATION FINISHED");
        $display(" total          = %0d", total);
        $display(" pass           = %0d", pass_cnt);
        $display(" rtl_error      = %0d   (rtl != ref)", rtl_error_cnt);
        $display(" inference_fail = %0d   (rtl == ref != label)", inference_fail_cnt);
        $display(" warn batches   = %0d", warn_cnt);
        $display(" elapsed = %0d ns", ($time - t_start));
        $display("=========================================================");
        if (rtl_error_cnt == 0) $display(" [SCB] TEST PASS  (RTL == ref, bit-exact)");
        else                     $display(" [SCB] TEST FAIL  (%0d RTL_ERROR)", rtl_error_cnt);
        $display("=========================================================");
    endfunction
endclass
