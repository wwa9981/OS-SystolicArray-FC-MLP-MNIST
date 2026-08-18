//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : monitor.sv
// Description : monitor component. when detecting o_irq assert,
//               (1) get DUT output(o_result, o_warn).
//                   fill transaction w/ this values.
//               (2) send total transaction to scoreboard
//////////////////////////////////////////////////////////////////////////////////

class monitor;
    virtual dut_if vdif;

    mailbox #(batch_item) mbox_drv_mon;    // driver  -> monitor (expected batch)
    mailbox #(batch_item) mbox_mon_scb;    // monitor -> scoreboard

    function new(virtual dut_if vdif);
        this.vdif = vdif;
    endfunction

    task run();
        batch_item tr;
        $display("[%0d ns][MON] run() started.", $time);
        forever begin
            mbox_drv_mon.get(tr);
            @(posedge vdif.o_irq);
            @(vdif.cb);

            tr.warn   = vdif.cb.o_warn;
            tr.t_done = $time;
            // DUT -> MON : prediction of each image
            for (int i = 0; i < `ROW; i++) begin
                tr.img[i].pred = vdif.cb.o_result[i*`MAX_W +: `MAX_W];
            end

            tr.print("MON");
            mbox_mon_scb.put(tr);
            $display("[%0d ns][MON] batch %s - drive batch w/ result to SCB", $time, tr.tag);
        end
    endtask
endclass
