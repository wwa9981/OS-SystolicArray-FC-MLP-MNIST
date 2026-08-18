//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : transaction.sv
// Description : mnist image batch transaction. 
//                image_item : test_data_XXXX.txt (784-pixel + answer label)
//                batch_item : image_item 'ROW'ea.
//                AXI4-Stream 1-word (5-byte) == same index of batch
//                t0   - {image_0[0],image_1[0],image_2[0],image_3[0],image_4[0]}
//                t1   - {image_0[1],image_1[1],image_2[1],image_3[1],image_4[1]}
//                t2   - {image_0[2],image_1[2],image_2[2],image_3[2],image_4[2]}
//                ...
//                t784 - {image_0[784],image_1[784],image_2[784],image_3[784],image_4[784]}
//
//                if image files of last batch is less than row size,
//                empty line with valid=0 will be generated.
//                ex) 0000~0013 (14장, ROW=5)
//                    -> [0,1,2,3,4] [5,6,7,8,9] [10,11,12,13,(empty)]
//////////////////////////////////////////////////////////////////////////////////

class image_item;
    localparam int PIXELS = `L1_WEIGHT;         // 784

    int                       idx;              // idx : test_data_XXXX (empty lane : -1)
    bit                       valid;            // (empty lane : 0) -> 0 padding, pixel/label
    bit [`DATA_WIDTH-1:0]     pixel [];         // [0:PIXELS-1]
    bit [`MAX_W-1:0]          label;            // answer (785 line)

    // ---- from monitor
    bit [`MAX_W-1:0]          pred;              // RTL prediction

    // ---- from driver -> C model (dpi/npu_ref_model.cpp)
    int                       ref_pred;       // C model prediction

    // ---- from layer_checker : full per-layer activation vectors (for combined print)
    byte                      rtl_l1 [`L1_NEURON];
    byte                      ref_l1 [`L1_NEURON];
    byte                      rtl_l2 [`L2_NEURON];
    byte                      ref_l2 [`L2_NEURON];
    byte                      rtl_l3 [`L3_NEURON];
    byte                      ref_l3 [`L3_NEURON];

    function new();
        pixel = new[PIXELS];
        idx   = -1;
        valid = 1'b0;
    endfunction

    task automatic load(string img_file);
        bit [`DATA_WIDTH-1:0] tmp_mem [0:PIXELS];
        $readmemb(img_file, tmp_mem);
        for (int k = 0; k < PIXELS; k++) begin
            pixel[k] = tmp_mem[k];
        end
        label = tmp_mem[PIXELS][`MAX_W-1:0];
        valid = 1'b1;
    endtask

    // empty row : 0 padding, excluded from test
    function void load_empty();
        for (int k = 0; k < PIXELS; k++) pixel[k] = '0;
        label = '0;
        idx   = -1;
        valid = 1'b0;
    endfunction

    function void print(string comp = "");
        if (valid) $display("[%0d ns][%s] image idx=%0d label=%0d", $time, comp, idx, label);
        else       $display("[%0d ns][%s] image (empty/padding lane)", $time, comp);
    endfunction
endclass


class batch_item;
    int               idx   [`ROW];           // test_data index of each lane from batch (empty lane : -1)
    bit               valid [`ROW];           // valid of each lane
    string            tag;                    // string tag for log
    image_item        img [`ROW];

    // ---- flag, time from monitor
    bit               warn;
    time              t_issue;
    time              t_done;

    function new();
        for (int i = 0; i < `ROW; i++) begin 
            img[i] = new();
        end
    endfunction

    // base, base+1, ..., base+count-1 (count < ROW -> remainder is empty lane)
    function void set_valid_lane (int base, int count = `ROW);
        for (int i = 0; i < `ROW; i++) begin
            if (i < count) begin 
                idx[i] = base + i;
                valid[i] = 1'b1;
            end else begin 
                idx[i] = -1;
                valid[i] = 1'b0;
            end
        end
        tag = $sformatf("base : %0d", base);
    endfunction

    task automatic load_batch(string test_path);    // test_path : image/
        string file_name;
        for (int i = 0; i < `ROW; i++) begin
            if (valid[i]) begin
                file_name = $sformatf("%stest_data_%04d.txt", test_path, idx[i]);
                img[i].idx = idx[i];
                img[i].load(file_name);
            end else begin
                img[i].load_empty();
            end
        end
    endtask

    function void print(string comp = "");
        string s, tok;
        s = "";
        for (int i = 0; i < `ROW; i++) begin
            if (valid[i]) tok = $sformatf("%04d", idx[i]);
            else          tok = "----";
            if (i != 0) s = {s, ","};
            s = {s, tok};
        end
        $display("[%0d ns][%s] batch %s (test_data_%s)", $time, comp, tag, s);
        // [] batch base : 5 (test_data_0005,0006,0007,0008,----)
    endfunction
endclass
