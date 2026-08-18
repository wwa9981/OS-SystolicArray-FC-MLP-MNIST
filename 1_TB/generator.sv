//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : generator.sv
// Description : stimulus generator component. generate batch w/ image files. 
//               (test_data_0000.txt ~ test_data_0100.txt)
//////////////////////////////////////////////////////////////////////////////////

class generator;
    mailbox #(batch_item) mbox_gen_drv;

    string image_path;       // 2_SIM/image/
    int    image_num;        // the number of image (from env)
    int    batch_num;        // the number of batch (image_num + ROW - 1) / ROW (from env)

    event  gen_done;

    task run();
        batch_item tr;
        int base, count;
        $display("[%0d ns][GEN] run() started : image_num=%0d batch_num=%0d image_path=%s",
                  $time, image_num, batch_num, image_path);

        for (int b = 0; b < batch_num; b++) begin
            base  = b * `ROW;   // base : 0, 5, 10, 15, ...
            count = ((base + `ROW) <= image_num) ? `ROW : (image_num - base);
            tr = new();
            tr.set_valid_lane(base, count);
            tr.load_batch(image_path);
            tr.print("GEN");
            mbox_gen_drv.put(tr);
            $display("[%0d ns][GEN] load batch to driver : batch %0d, base %0d, # of valid lane %0d",
                      $time, b, base, count);
        end
        ->gen_done;
        $display("[%0d ns][GEN] run() done", $time);
    endtask
endclass
