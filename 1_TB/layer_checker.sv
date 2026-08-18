//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : layer_checker.sv
// Description : DUT -> probe_if -> layer_checker
//                (1) Batch : trace all(L1,L2,L3) mm/activaiton pulse -> save layer output to transaction
//                (2) L1/L2/L3/ACTIVATION RESULT -> layer_result.txt
//                (3) send done flag to scoreboard -> scoreboard will report final result.
//////////////////////////////////////////////////////////////////////////////////

class layer_checker;
    virtual probe_if vpif;

    mailbox #(batch_item) mbox_drv_chk;   // driver        -> layer_checker (expected batch)
    mailbox #(bit)        mbox_chk_scb;   // layer_checker -> scoreboard (print-order token)

    int result_fd;                        // file pointer of layer output log 

    longint psum_pass, psum_fail;         // error count
    longint act_pass,  act_fail;          // error count

    localparam int L1_GRP    = (`L1_NEURON + `COL - 1) / `COL;  // L1 : 30 = 5 * 6-group
    localparam int L2_GRP    = (`L2_NEURON + `COL - 1) / `COL;  // L2 : 20 = 5 * 4-group
    localparam int L3_GRP    = (`L3_NEURON + `COL - 1) / `COL;  // L3 : 10 = 5 * 2-group
    localparam int TOTAL_GRP = L1_GRP + L2_GRP + L3_GRP;        // total 'mm_done' pulse of batch
    localparam int TOTAL_ACT = TOTAL_GRP * `COL;                // total 'act_valid' pulse of batch

    function new(virtual probe_if vpif);
        this.vpif = vpif;
    endfunction

    task run();
        batch_item tr;
        forever begin               // Batch processing
            mbox_drv_chk.get(tr);
            collect_batch(tr);      // Batch : trace all(L1,L2,L3) mm/activaiton pulse -> save layer output to transaction
            print_batch(tr);        // L1/L2/L3 RESULT -> layer_result.txt
            mbox_chk_scb.put(1'b1); // done flag to scoreboard : layer output saving 
        end
    endtask

    // blocking until batch processing is done. (L1 ~ L3)
    // collect L1/L2/L3/Activation value
    task automatic collect_batch(batch_item tr);
        int psum_seen, act_seen;
        int layer_i, grp_i, col_i, neuron;
        int  rtl_psum [`ROW*`COL];
        int  ref_psum [`ROW*`COL];
        byte rtl_act  [`ROW];
        byte ref_act  [`ROW];

        psum_seen = 0;
        act_seen  = 0;

        while (psum_seen < TOTAL_GRP || act_seen < TOTAL_ACT) begin
            @(posedge vpif.clk);

            if (vpif.mm_done && psum_seen < TOTAL_GRP) begin
                layer_i = int'(vpif.layer);
                grp_i   = int'(vpif.group);
                for (int i = 0; i < `ROW*`COL; i++)
                    rtl_psum[i] = $signed(vpif.mm_out[i*`PSUM_WIDTH +: `PSUM_WIDTH]);

                npu_ref_get_psum(layer_i, grp_i, ref_psum);

                for (int i = 0; i < `ROW*`COL; i++) begin
                    if (rtl_psum[i] !== ref_psum[i]) begin
                        psum_fail++;
                        $display("[%0d ns][CHK][MM][FAIL] layer=%0d grp=%0d row=%0d col=%0d : rtl=%0d ref=%0d",
                                  $time, layer_i, grp_i, i / `COL, i % `COL, rtl_psum[i], ref_psum[i]);
                    end else begin
                        psum_pass++;
                    end
                end
                psum_seen++;
            end

            if (vpif.act_valid && act_seen < TOTAL_ACT) begin
                layer_i = int'(vpif.layer);
                grp_i   = int'(vpif.group);
                col_i   = int'(vpif.act_col);
                neuron  = grp_i * `COL + col_i;

                for (int i = 0; i < `ROW; i++)
                    rtl_act[i] = byte'(vpif.act_data[i*`DATA_WIDTH +: `DATA_WIDTH]);

                npu_ref_get_act(layer_i, grp_i, col_i, ref_act);

                for (int i = 0; i < `ROW; i++) begin
                    if (rtl_act[i] !== ref_act[i]) begin
                        act_fail++;
                        $display("[%0d ns][CHK][ACT][FAIL] layer=%0d grp=%0d col=%0d row=%0d : rtl=%0d ref=%0d",
                                  $time, layer_i, grp_i, col_i, i, rtl_act[i], ref_act[i]);
                    end else begin
                        act_pass++;
                    end

                    case (layer_i)
                        0: if (neuron < `L1_NEURON) begin
                               tr.img[i].rtl_l1[neuron] = rtl_act[i];
                               tr.img[i].ref_l1[neuron] = ref_act[i];
                           end
                        1: if (neuron < `L2_NEURON) begin
                               tr.img[i].rtl_l2[neuron] = rtl_act[i];
                               tr.img[i].ref_l2[neuron] = ref_act[i];
                           end
                        default: if (neuron < `L3_NEURON) begin
                               tr.img[i].rtl_l3[neuron] = rtl_act[i];
                               tr.img[i].ref_l3[neuron] = ref_act[i];
                           end
                    endcase
                end
                act_seen++;
            end
        end
    endtask

    // print L1/L2/L3 result of batch (layer_result.txt : image-wise report)
    function automatic void print_vec(string label, byte vec[], int n);
        int idx;
        string line;
        string indent;
        indent = "";
        for (int k = 0; k < label.len() + 3; k++) indent = {indent, " "};

        idx = 0;
        while (idx < n) begin
            line = (idx == 0) ? $sformatf("%s : [", label) : {indent, "["};
            for (int j = 0; j < 10 && idx < n; j++) begin
                line = {line, $sformatf("%3d", vec[idx])};
                idx++;
                if (j != 9 && idx < n) line = {line, " "};
            end
            line = {line, "]"};
            $fdisplay(result_fd, "%s", line);
        end
    endfunction

    function automatic void print_batch(batch_item tr);
        $fdisplay(result_fd, "================================================");
        for (int i = 0; i < `ROW; i++) begin
            if (tr.valid[i]) begin
                $fdisplay(result_fd, "test_data_%04d.txt", tr.img[i].idx);
                $fdisplay(result_fd, "[CHK] L1 RESULT");
                print_vec("REF_C", tr.img[i].ref_l1, `L1_NEURON);
                print_vec("RTL  ", tr.img[i].rtl_l1, `L1_NEURON);
                $fdisplay(result_fd, "[CHK] L2 RESULT");
                print_vec("REF_C", tr.img[i].ref_l2, `L2_NEURON);
                print_vec("RTL  ", tr.img[i].rtl_l2, `L2_NEURON);
                $fdisplay(result_fd, "[CHK] L3 RESULT");
                print_vec("REF_C", tr.img[i].ref_l3, `L3_NEURON);
                print_vec("RTL  ", tr.img[i].rtl_l3, `L3_NEURON);
            end else begin
                $fdisplay(result_fd, "(empty lane - padding)");
            end
            $fdisplay(result_fd, "-----------------------------------------------");
        end
    endfunction

    // total mm, act report
    function void report();
        $display("=========================================================");
        $display(" [CHK] mm   : pass=%0d fail=%0d", psum_pass, psum_fail);
        $display(" [CHK] act  : pass=%0d fail=%0d", act_pass, act_fail);
        $display("=========================================================");
    endfunction
endclass
