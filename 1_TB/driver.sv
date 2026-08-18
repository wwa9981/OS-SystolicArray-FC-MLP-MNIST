//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : driver.sv
// Description : drives batch items w/ AXI-Stream protocol.
//               (driver -> npu_if -> DUT)
//               make ref C model output and fill transaction to this ref output.
//////////////////////////////////////////////////////////////////////////////////

class driver;
    virtual dut_if vdif;

    mailbox #(batch_item) mbox_gen_drv;    // generator -> driver
    mailbox #(batch_item) mbox_drv_mon;    // driver    -> monitor (expected batch handoff)
    mailbox #(batch_item) mbox_drv_chk;    // driver    -> layer_checker (expected batch handoff)

    function new(virtual dut_if vdif);
        this.vdif = vdif;
    endfunction

    task automatic load_ref(batch_item tr);
        byte px [0:`L1_WEIGHT-1];
        for (int i = 0; i < `ROW; i++) begin
            for (int k = 0; k < `L1_WEIGHT; k++) begin
                px[k] = byte'(tr.img[i].pixel[k]);
            end
            npu_ref_load_image(i, px);
        end
        npu_ref_compute();
        for (int i = 0; i < `ROW; i++) begin
            tr.img[i].ref_pred = npu_ref_get_pred(i);
        end
    endtask

    task automatic drive_batch(batch_item tr);
        @(vdif.cb); vdif.cb.i_start <= 1'b1; // start pulse : irq / warn clear
        @(vdif.cb); vdif.cb.i_start <= 1'b0;

        for (int k = 0; k < `L1_WEIGHT; k++) begin        // 784-words transaction (AXI4-Stream)
            @(vdif.cb);
            while (vdif.cb.o_tready !== 1'b1) @(vdif.cb); // wait for handshake
            vdif.cb.i_tvalid <= 1'b1;
            vdif.cb.i_tlast  <= (k == `L1_WEIGHT - 1);
            for (int i = 0; i < `ROW; i++)
                vdif.cb.i_tdata[i*`DATA_WIDTH +: `DATA_WIDTH] <= tr.img[i].pixel[k];
        end

        @(vdif.cb);
        vdif.cb.i_tvalid <= 1'b0;
        vdif.cb.i_tlast  <= 1'b0;
    endtask

    task run();
        batch_item tr;
        $display("[%0d ns][DRV] run() started.", $time);
        forever begin
            mbox_gen_drv.get(tr);   // get transaction from generator.
            tr.print("DRV");
            tr.t_issue = $time;
            load_ref(tr);           // get inference value of ref C model.
            mbox_drv_mon.put(tr);   // tr -> monitor (waiting o_irq)
            mbox_drv_chk.put(tr);   // tr -> layer_checker (same object - fills rtl_l1/ref_l1/... as batch runs)
            drive_batch(tr);        // data streaming
            $display("[%0d ns][DRV] batch %s - streaming batch to DUT", $time, tr.tag);
            @(posedge vdif.o_irq);  // waiting o_irq
            @(vdif.cb);
        end
    endtask
endclass
