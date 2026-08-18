//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : test_prog.sv
// Description : program block for running test after reset.
//////////////////////////////////////////////////////////////////////////////////

program test_prog (input logic clk, rstn, dut_if dif, probe_if pif);

    test t0;

    initial begin
        t0 = new(dif, pif);
        @(posedge rstn);
        t0.run();
    end

endprogram
