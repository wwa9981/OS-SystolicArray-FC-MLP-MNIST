//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : environment.sv
// Description : connect Testbench component 
//               -> generator/driver/monitor/scoreboard/layer_checker/ref model(DPI-C)
//               get plusargs and provide value to each component
//
//   -testplusarg IMAGE_PATH=<dir> : directory which have test_data_XXXX.txt
//                                   (default :  "image/" = 2_SIM/image/)
//   -testplusarg IMAGE_MAX=<n>    : # of image files in IMAGE_PATH.
//                                   it is not generated in .sv file, but
//                                   generated in run_new.csh/regress.py
//                                   (ls | wc -l / glob)
//                                   if this value is not exist or 0,
//                                   simulation will finish with error.
//   -testplusarg IMAGE_NUM=<n>    : # of image files used in simulation.
//                                   if IMAGE_NUM > IMAGE_MAX, IMAGE_NUM will
//                                   interpreted by IMAGE_MAX
//   -testplusarg RESULT_DIR=<dir> : directory to write layer_result.log into
//                                   (default : "." - run_new.csh passes the
//                                   per-run test_yyyymmdd_hhmmss/ directory)
//////////////////////////////////////////////////////////////////////////////////

class environment;
    generator     gen;
    driver        drv;
    monitor       mon;
    scoreboard    scb;
    layer_checker chk;

    mailbox #(batch_item) mbox_gen_drv;   // gen -> drv
    mailbox #(batch_item) mbox_drv_mon;   // drv -> mon (expected batch)
    mailbox #(batch_item) mbox_drv_chk;   // drv -> chk (expected batch, for layer_checker)
    mailbox #(batch_item) mbox_mon_scb;   // mon -> scb
    mailbox #(bit)         mbox_chk_scb;   // chk -> scb (print-order token : "이 배치의 L1/L2/L3 출력을 다 찍었다")

    event gen_done, scb_done;

    string image_path;
    int    image_max;    // # of image file in image_path(image/) (provided by run script.)
    int    image_num;    // # of image file used in simulation (<= image_max)

    string result_dir;   // directory that layer_result.log is written into (RESULT_DIR plusarg)
    int    result_fd;    // layer_checker/scoreboard 의 상세 결과가 저장되는 파일 (<result_dir>/layer_result.log)

    function new(virtual dut_if vdif, virtual probe_if vpif);
        gen = new();
        drv = new(vdif);
        mon = new(vdif);
        scb = new();
        chk = new(vpif);

        mbox_gen_drv = new();
        mbox_drv_mon = new();
        mbox_drv_chk = new();
        mbox_mon_scb = new();
        mbox_chk_scb = new();
        gen.mbox_gen_drv = mbox_gen_drv;
        drv.mbox_gen_drv = mbox_gen_drv;
        drv.mbox_drv_mon = mbox_drv_mon;
        drv.mbox_drv_chk = mbox_drv_chk;
        mon.mbox_drv_mon = mbox_drv_mon;
        mon.mbox_mon_scb = mbox_mon_scb;
        scb.mbox_mon_scb = mbox_mon_scb;
        chk.mbox_drv_chk = mbox_drv_chk;
        chk.mbox_chk_scb = mbox_chk_scb;
        scb.mbox_chk_scb = mbox_chk_scb;

        gen.gen_done = gen_done;
        scb.scb_done = scb_done;

        // layer_checker/scoreboard 의 배치별 상세 결과(L1/L2/L3 RESULT, [SCB] 요약)는
        // terminal 이 아니라 이 파일로만 저장한다 - [ENHANCE LIST] 3번(2).
        if (!$value$plusargs("RESULT_DIR=%s", result_dir)) result_dir = ".";
        result_fd = $fopen({result_dir, "/layer_result.log"}, "w");
        if (result_fd == 0) begin
            $display("[ENV] ERROR : cannot open %s/layer_result.log for write.", result_dir);
            $finish;
        end
        chk.result_fd = result_fd;
        scb.result_fd = result_fd;

        cmodel_init(`CFG_PATH);   // initialize ref model (dpi/npu_ref_model.cpp) : load weight/bias/sigmoid

        if (!$value$plusargs("IMAGE_PATH=%s", image_path)) image_path = "image/";

        if (!$value$plusargs("IMAGE_MAX=%d", image_max)) begin
            $display("[%0d ns][ENV] ERROR : There's no 'IMAGE_MAX' plusargs.", $time);
            $display("[%0d ns][ENV] ERROR : Please run simulation by run_new.csh or scripts/regress.py.", $time);
            $display("[%0d ns][ENV] ERROR : If run directly by xsim, please add -testplusarg IMAGE_MAX=<n>", $time);
            $finish;
        end else if (image_max == 0) begin
            $display("[%0d ns][ENV] ERROR : 'IMAGE_MAX' plusargs is 0. i.e. there's no image data (test_data_*.txt) in %s", $time, image_path);
            $finish;
        end

        if ($value$plusargs("IMAGE_NUM=%d", image_num)) begin
            if (image_num > image_max) begin
                $display("[%0d ns][ENV] WARNING : User set IMAGE_NUM=%0d, but IMAGE_MAX=%0d in %s. IMAGE_NUM will be set to %0d automatically.",
                          $time, image_num, image_max, image_path, image_max);
                image_num = image_max;
            end
        end else begin
            image_num = image_max;
        end

        gen.image_path  = image_path;
        gen.image_num  = image_num;
        gen.batch_num  = (image_num + `ROW - 1) / `ROW;
        scb.batch_num  = gen.batch_num;
    endfunction

    task run();
        $display("=========================================================");
        $display(" [ENV] Neural Net RTL simulation");
        $display(" Image data path  : %s", image_path);
        $display(" Total images     : %0d", image_num);
        $display(" Batch            : %0d", `ROW);
        $display(" Total batches    : %0d", gen.batch_num);
        $display(" Detail result    : %s/layer_result.log", result_dir);
        $display("=========================================================");
        fork
            gen.run();
            drv.run();
            mon.run();
            scb.run();
            chk.run();
        join_any
        wait (scb_done.triggered);
        chk.report();
        $fclose(result_fd);
        disable fork;
        $finish;
    endtask

endclass
