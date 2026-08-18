//////////////////////////////////////////////////////////////////////////////////
// GitHub      : wwa9981
// File Name   : test.sv
// Description : test class including environment.
//////////////////////////////////////////////////////////////////////////////////

class test;
    environment env;

    function new(virtual dut_if vdif, virtual probe_if vpif);
        env = new(vdif, vpif);
    endfunction

    task run();
        env.run();
    endtask
endclass
