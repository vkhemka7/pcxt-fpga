`timescale 1ns / 1ps                               // 1 ns time unit

module tb_cpu_sst;                                 // replays SingleStepTests vectors (tools/sst2vec.py, tools/sst286.py) on the CPU
  // +C186=1 runs the vectors on a second copy of the core built with CPU186 = 1 (80186/80286 instructions),
  // for the 286 vectors in tb/vectors/286/: +LIST=<abs>/tb/vectors/286/all.lst +DIR=<abs>/tb/vectors/286/ +C186=1
  import cpu8088_pkg::*;

  localparam int MAX_RAM   = 1024;                 // most RAM bytes per test; must match tools/sst2vec.py
  localparam int TIMEOUT   = 200000;               // give up on an instruction after this many clocks
  localparam int MAX_PRINT = 20;                   // failing tests printed per file

  logic clk = 1'b0;                                // clock starts low
  always #5 clk = ~clk;                            // 100 MHz clock

  logic                       rst;                 // reset
  logic [19:0]                addr;                // bus address
  logic [7:0]                 wdata, rdata;        // bus data out of / into the CPU
  logic                       rd, wr, io, inta, ready;  // bus strobes and ready
  logic                       dbg_hold, dbg_load;  // testbench control of the CPU
  logic [DBG_WORDS-1:0][15:0] st_in, st_out;       // registers to load / registers read back
  logic                       dbg_boundary, dbg_halted;  // CPU is between instructions / halted

  int          c186 = 0;                           // +C186=1: use the CPU186 = 1 core
  logic [19:0]                addr0, addr1;        // the two cores' outputs, one of them selected
  logic [7:0]                 wdata0, wdata1;
  logic                       rd0, rd1, wr0, wr1, io0, io1, inta0, inta1;
  logic [DBG_WORDS-1:0][15:0] st_out0, st_out1;
  logic                       bnd0, bnd1, hlt0, hlt1;

  cpu8088_core #(.CPU186(1'b0)) dut (              // the CPU under test: the 8088
    .clk          (clk),
    .rst          (rst),
    .addr         (addr0),
    .wdata        (wdata0),
    .rdata        (rdata),
    .rd           (rd0),
    .wr           (wr0),
    .io           (io0),
    .inta         (inta0),
    .ready        (ready),
    .intr         (1'b0),                          // no interrupts in these tests
    .nmi          (1'b0),
    .dbg_hold     (dbg_hold),
    .dbg_load     (dbg_load),
    .dbg_state_in (st_in),
    .dbg_state    (st_out0),
    .dbg_boundary (bnd0),
    .dbg_inhibit  (),
    .dbg_halted   (hlt0)
  );

  cpu8088_core #(.CPU186(1'b1)) dut186 (           // the same CPU with the 80186/80286 instructions
    .clk          (clk),
    .rst          (rst),
    .addr         (addr1),
    .wdata        (wdata1),
    .rdata        (rdata),
    .rd           (rd1),
    .wr           (wr1),
    .io           (io1),
    .inta         (inta1),
    .ready        (ready),
    .intr         (1'b0),
    .nmi          (1'b0),
    .dbg_hold     (dbg_hold),
    .dbg_load     (dbg_load),
    .dbg_state_in (st_in),
    .dbg_state    (st_out1),
    .dbg_boundary (bnd1),
    .dbg_inhibit  (),
    .dbg_halted   (hlt1)
  );

  assign addr         = c186 ? addr1   : addr0;
  assign wdata        = c186 ? wdata1  : wdata0;
  assign rd           = c186 ? rd1     : rd0;
  assign wr           = c186 ? wr1     : wr0;
  assign io           = c186 ? io1     : io0;
  assign inta         = c186 ? inta1   : inta0;
  assign st_out       = c186 ? st_out1 : st_out0;
  assign dbg_boundary = c186 ? bnd1    : bnd0;
  assign dbg_halted   = c186 ? hlt1    : hlt0;

  logic [7:0]  mem [0:1048575];                    // 1 MB memory

  logic [19:0] exp_addr [0:MAX_RAM-1];             // addresses the test expects to be touched
  logic [7:0]  exp_val  [0:MAX_RAM-1];             // expected final value of each
  logic [7:0]  exp_mask [0:MAX_RAM-1];             // which bits of each to compare
  int          n_exp;                              // how many of them

  int          wait_mode;                          // 1 = random wait states
  int          stray_writes;                       // writes to addresses the test does not list
  int          proto_errors;                       // bus protocol violations seen
  logic        prev_done;                          // a transfer finished in the previous cycle
  bit          found;                              // write address is in the expected list

  assign rdata = (rd && ready) ? (io ? 8'hFF : mem[addr]) : 8'hxx;  // data only valid when a read completes; I/O reads give FFh

  always @(negedge clk) begin                      // drive ready away from the clock edge
    if (wait_mode == 0) ready <= 1'b1;             // no wait states
    else                ready <= ($urandom_range(0, 2) != 0);  // ready two cycles out of three
  end

  always @(posedge clk) begin                      // memory writes and protocol checks
    if (rst) begin
      prev_done <= 1'b0;
    end else begin
      if (wr && ready && !io) begin                // memory write completes
        found = 1'b0;                              // look the address up in the expected list
        for (int k = 0; k < n_exp; k++)
          if (exp_addr[k] == addr) found = 1'b1;
        if (!found) begin                          // the test does not expect this write
          stray_writes <= stray_writes + 1;        // count it as an error
          $display("      write to unlisted address %05h <= %02h", addr, wdata);
        end
        mem[addr] <= wdata;                        // do the write
      end

      if ((rd && wr) || (rd && inta) || (wr && inta)) begin  // only one strobe may be high
        proto_errors <= proto_errors + 1;
        $display("      PROTOCOL: more than one strobe at %0t", $time);
      end
      if (prev_done && (rd || wr || inta)) begin   // strobes must drop for one cycle after a transfer
        proto_errors <= proto_errors + 1;
        $display("      PROTOCOL: no idle cycle between transfers at %0t", $time);
      end
      prev_done <= (rd || wr || inta) && ready;    // remember for the next cycle
    end
  end

  int total_tests, total_fails, total_files, failed_files;  // totals over all files

  function automatic string reg_name(input int k);  // register name for messages
    case (k)
      0:  reg_name = "AX";
      1:  reg_name = "CX";
      2:  reg_name = "DX";
      3:  reg_name = "BX";
      4:  reg_name = "SP";
      5:  reg_name = "BP";
      6:  reg_name = "SI";
      7:  reg_name = "DI";
      8:  reg_name = "ES";
      9:  reg_name = "CS";
      10: reg_name = "SS";
      11: reg_name = "DS";
      12: reg_name = "IP";
      default: reg_name = "FLAGS";
    endcase
  endfunction

  task automatic run_file(input string path);      // run every test in one vector file
    int          fd, code, ntests, idx, n_init, cyc, fails, errs, printed;  // file handle, counters
    logic [15:0] mask;                             // mask of defined flag bits
    logic [15:0] init_reg [0:13];                  // initial registers
    logic [15:0] exp_reg  [0:13];                  // expected registers
    logic [19:0] a;                                // address read from the file
    logic [7:0]  v;                                // value read from the file
    bit          show;                             // still printing failures

    fd = $fopen(path, "r");                        // open the vector file
    if (fd == 0) begin
      $display("ERROR: cannot open %s", path);
      $finish;
    end
    code    = $fscanf(fd, "%h", ntests);           // first number: how many tests
    fails   = 0;
    printed = 0;

    for (int t = 0; t < ntests; t++) begin         // one test per loop
      code = $fscanf(fd, "%h %h %h %h", idx, mask, n_init, n_exp);  // test header
      if (code != 4) begin
        $display("ERROR: bad vector file %s at test %0d", path, t);
        $finish;
      end
      for (int k = 0; k < 14; k++) code = $fscanf(fd, "%h", init_reg[k]);  // 14 initial register words
      for (int k = 0; k < 14; k++) code = $fscanf(fd, "%h", exp_reg[k]);  // 14 expected register words
      for (int k = 0; k < n_init; k++) begin       // initial memory bytes
        code   = $fscanf(fd, "%h %h", a, v);
        mem[a] = v;                                // put them in memory
      end
      for (int k = 0; k < n_exp; k++)              // expected memory bytes
        code = $fscanf(fd, "%h %h %h", exp_addr[k], exp_val[k], exp_mask[k]);

      @(negedge clk);                              // change inputs away from the clock edge
      for (int k = 0; k < 14; k++) st_in[k] = init_reg[k];  // registers to load
      stray_writes = 0;                            // start counting stray writes
      dbg_load     = 1'b1;                         // load them on the next clock
      @(negedge clk);
      dbg_load     = 1'b0;                         // load done
      dbg_hold     = 1'b0;                         // let the CPU go
      @(negedge clk);
      dbg_hold     = 1'b1;                         // stop it at the next boundary

      cyc = 0;                                     // clock counter
      while (!(dbg_boundary || dbg_halted) && (cyc < TIMEOUT)) begin  // run until the instruction ends (or HLT)
        @(negedge clk);
        cyc++;
      end

      errs = stray_writes;                         // stray writes count as errors
      show = (printed < MAX_PRINT);                // limit the printing
      if (cyc >= TIMEOUT) begin                    // never finished
        errs++;
        if (show) $display("      timeout");
      end
      for (int k = 0; k < 13; k++) begin           // the 13 registers before FLAGS
        if (st_out[k] !== exp_reg[k]) begin        // must match exactly
          errs++;
          if (show) $display("      %s = %04h, expected %04h", reg_name(k), st_out[k], exp_reg[k]);
        end
      end
      if (((st_out[13] ^ exp_reg[13]) & mask) !== 16'h0000) begin  // FLAGS: only the defined bits
        errs++;
        if (show) $display("      FLAGS = %04h, expected %04h (mask %04h)", st_out[13], exp_reg[13], mask);
      end
      for (int k = 0; k < n_exp; k++) begin        // every memory byte the test lists
        if (((mem[exp_addr[k]] ^ exp_val[k]) & exp_mask[k]) !== 8'h00) begin  // compare through its mask
          errs++;
          if (show) $display("      mem[%05h] = %02h, expected %02h", exp_addr[k], mem[exp_addr[k]], exp_val[k]);
        end
      end
      if (errs != 0) begin                         // this test failed
        fails++;
        if (show) begin
          $display("    FAIL %s test %0d (%0d errors)", path, idx, errs);
          printed++;
        end
      end
    end

    $fclose(fd);                                   // done with the file
    total_tests += ntests;                         // add to the totals
    total_fails += fails;
    total_files += 1;
    if (fails != 0) failed_files += 1;
    $display("%s: %0d tests, %0d failed", path, ntests, fails);  // one summary line per file
  endtask

  initial begin                                    // main sequence
    string vec, list, dir, name;                   // file names from the plusargs
    int    fl, code, pass;
    bit    both;

    total_tests  = 0;                              // clear the totals
    total_fails  = 0;
    total_files  = 0;
    failed_files = 0;
    proto_errors = 0;
    stray_writes = 0;
    n_exp        = 0;
    wait_mode    = 0;                              // no wait states by default
    ready        = 1'b1;
    dbg_hold     = 1'b1;                           // CPU held until a test starts
    dbg_load     = 1'b0;
    st_in        = '0;

    if (!$value$plusargs("WAITS=%d", wait_mode)) wait_mode = 0;  // +WAITS=1 turns random wait states on
    if (!$value$plusargs("C186=%d", c186))       c186 = 0;       // +C186=1: the CPU186 core
    if (c186 != 0) $display("running the CPU186 = 1 core");
    both = !$value$plusargs("LIST=%s", list);     // no +LIST=: run the 8088 suite, then the 286 suite on the CPU186 core
    if (both) list = "/home/user/ECE385/final_project2/pcxt/tb/vectors/all.lst";
    if (!$value$plusargs("DIR=%s", dir))         dir  = "/home/user/ECE385/final_project2/pcxt/tb/vectors/";  // +DIR= folder of the vector files

    rst = 1'b1;                                    // reset for four clocks
    repeat (4) @(negedge clk);
    rst = 1'b0;
    repeat (2) @(negedge clk);

    if ($value$plusargs("SSTVEC=%s", vec)) begin   // +SSTVEC= runs a single file (not VEC: sim_1 passes VEC=gpu.vec to every bench)
      run_file(vec);
    end else begin                                 // otherwise run every file in the list
      for (pass = 0; pass < (both ? 2 : 1); pass++) begin
        if (pass == 1) begin                       // second pass: the 286 vectors on the CPU186 core
          c186 = 1;
          dir  = "/home/user/ECE385/final_project2/pcxt/tb/vectors/286/";
          list = {dir, "all.lst"};
          $display("==== 8088 suite done: %0d tests, %0d failed; now the 286 suite on the CPU186 core ====",
                   total_tests, total_fails);
          rst = 1'b1;
          repeat (4) @(negedge clk);
          rst = 1'b0;
          repeat (2) @(negedge clk);
        end
        fl = $fopen(list, "r");
        if (fl == 0) begin
          $display("ERROR: cannot open list %s (use +LIST= and +DIR=, or +SSTVEC=)", list);
          $finish;
        end
        while ($fscanf(fl, "%s", name) == 1) begin // one file name per line
          run_file({dir, name});                   // run it
        end
        $fclose(fl);
      end
    end

    $display("");                                  // final summary
    $display("==== %0d tests in %0d files: %0d failed (%0d files), %0d bus protocol errors ====",
             total_tests, total_files, total_fails, failed_files, proto_errors);
    if ((total_fails == 0) && (proto_errors == 0)) $display("ALL PASSED");
    $finish;                                       // end the simulation
  end

endmodule
