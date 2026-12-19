`timescale 1ns / 1ps                               // 1 ns time unit

module tb_cpu_irq;                                 // interrupt tests: INTR/STI/HLT, interrupted REP, MOV SS
  import cpu8088_pkg::*;

  localparam logic [7:0] VEC = 8'h21;              // vector the fake interrupt controller returns

  logic clk = 1'b0;                                // clock starts low
  always #5 clk = ~clk;                            // 100 MHz clock

  logic                       rst;                 // reset
  logic [19:0]                addr;                // bus address
  logic [7:0]                 wdata, rdata;        // bus data out of / into the CPU
  logic                       rd, wr, io, inta;    // bus strobes
  logic                       intr;                // interrupt request to the CPU
  logic                       dbg_hold, dbg_load;  // testbench control of the CPU
  logic [DBG_WORDS-1:0][15:0] st_in, st;           // registers to load / registers read back
  logic                       dbg_boundary, dbg_halted;  // CPU is between instructions / halted

  cpu8088_core dut (                               // the CPU under test
    .clk          (clk),
    .rst          (rst),
    .addr         (addr),
    .wdata        (wdata),
    .rdata        (rdata),
    .rd           (rd),
    .wr           (wr),
    .io           (io),
    .inta         (inta),
    .ready        (1'b1),                          // no wait states
    .intr         (intr),
    .nmi          (1'b0),                          // NMI not used here
    .dbg_hold     (dbg_hold),
    .dbg_load     (dbg_load),
    .dbg_state_in (st_in),
    .dbg_state    (st),
    .dbg_boundary (dbg_boundary),
    .dbg_inhibit  (),
    .dbg_halted   (dbg_halted)
  );

  logic [7:0] mem [0:65535];                       // 64 KB of memory is enough for these tests
  int         inta_cycles;                         // INTA cycles seen so far
  int         fails;                               // failed checks
  logic       intr_set;                            // pulse from the test: raise INTR
  logic       intr_clear;                          // pulse from the test: drop INTR without an acknowledge

  assign rdata = inta ? (inta_cycles[0] ? VEC : 8'hFF)  // second INTA cycle returns the vector
                      : (rd ? (io ? 8'hFF : mem[addr[15:0]]) : 8'hxx);  // otherwise memory data (I/O reads give FFh)

  always @(posedge clk) begin                      // memory writes and the fake interrupt controller
    if (wr && !io) mem[addr[15:0]] <= wdata;       // memory write
    if (intr_clear) begin                          // test forces INTR low
      intr <= 1'b0;
    end else if (intr_set) begin                   // test raises INTR
      intr <= 1'b1;
    end else if (inta && inta_cycles[0]) begin     // second INTA cycle: request acknowledged
      intr <= 1'b0;                                // acknowledged
    end
    if (inta) inta_cycles <= inta_cycles + 1;      // count INTA cycles
  end

  function automatic logic [15:0] mem_word(input logic [15:0] a);  // read a 16-bit word from memory
    mem_word = {mem[a + 16'd1], mem[a]};           // little-endian
  endfunction

  task automatic check(input string name, input logic cond);  // print one check and count failures
    if (cond === 1'b1) begin
      $display("  ok    %s", name);
    end else begin
      $display("  FAIL  %s", name);
      fails++;
    end
  endtask

  task automatic clear_mem();                      // zero the memory
    for (int i = 0; i < 65536; i++) mem[i] = 8'h00;
  endtask

  task automatic set_vector(input logic [7:0] v, input logic [15:0] target);  // point interrupt vector v at 0000:target
    mem[{6'b000000, v, 2'b00}] = target[7:0];      // offset low
    mem[{6'b000000, v, 2'b01}] = target[15:8];     // offset high
    mem[{6'b000000, v, 2'b10}] = 8'h00;            // segment = 0
    mem[{6'b000000, v, 2'b11}] = 8'h00;
  endtask

  task automatic start(input logic [15:0] cx_v, input logic [15:0] si_v,  // load the registers and start at 0000:0500
                       input logic [15:0] di_v, input logic [15:0] flags_v);
    @(negedge clk);                                // change inputs away from the clock edge
    st_in       = '0;                              // everything 0 unless set below
    st_in[1]    = cx_v;                            // CX
    st_in[4]    = 16'h1000;                        // SP
    st_in[6]    = si_v;                            // SI
    st_in[7]    = di_v;                            // DI
    st_in[12]   = 16'h0500;                        // IP
    st_in[13]   = flags_v;                         // FLAGS
    inta_cycles = 0;                               // restart the INTA count
    intr_clear  = 1'b1;                            // INTR low
    dbg_load    = 1'b1;                            // load on the next clock
    @(negedge clk);
    intr_clear  = 1'b0;
    dbg_load    = 1'b0;                            // load done
    dbg_hold    = 1'b0;                            // let the CPU run
  endtask

  task automatic raise_intr();                     // raise INTR (stays up until acknowledged)
    intr_set = 1'b1;                               // one-clock pulse
    @(negedge clk);
    intr_set = 1'b0;
  endtask

  task automatic wait_halt(input int limit, output logic ok);  // wait until the CPU halts, at most limit clocks
    int n;
    n = 0;
    while (!dbg_halted && (n < limit)) begin
      @(negedge clk);
      n++;
    end
    ok = dbg_halted;                               // 1 = it halted
  endtask

  logic        ok;                                 // result of a wait
  logic [15:0] cx_seen, ret_seen;                  // values sampled during test 2
  int          n;                                  // loop counter

  initial begin                                    // main sequence
    fails      = 0;
    intr       = 1'b0;
    intr_set   = 1'b0;
    intr_clear = 1'b0;
    dbg_hold   = 1'b1;                             // CPU held until a test starts
    dbg_load   = 1'b0;
    st_in      = '0;
    inta_cycles = 0;
    rst = 1'b1;                                    // reset for four clocks
    repeat (4) @(negedge clk);
    rst = 1'b0;

    $display("Test 1: INTR, STI delay, HLT wake-up");  // test 1
    clear_mem();
    mem[16'h0500] = 8'hFB;                         // sti
    mem[16'h0501] = 8'h40;                         // inc ax      must run before the interrupt
    mem[16'h0502] = 8'hF4;                         // hlt
    mem[16'h0503] = 8'h43;                         // inc bx
    mem[16'h0504] = 8'hF4;                         // hlt
    mem[16'h0600] = 8'h9C;                         // pushf
    mem[16'h0601] = 8'h5A;                         // pop dx      flags as seen inside the handler
    mem[16'h0602] = 8'h41;                         // inc cx
    mem[16'h0603] = 8'hCF;                         // iret
    set_vector(VEC, 16'h0600);                     // handler for vector 21h
    start(16'h0000, 16'h0000, 16'h0000, 16'hF002);  // IF = 0 at the start
    raise_intr();                                  // request is pending before STI runs
    wait_halt(2000, ok);                           // runs until the first HLT
    check("halts", ok);
    check("inc ax ran before the handler", (st[0] == 16'h0001) && (st[1] == 16'h0001));
    check("first HLT reached", (st[12] == 16'h0503) && (st[3] == 16'h0000));
    check("two INTA cycles", inta_cycles == 2);
    check("IF clear inside the handler", st[2][F_IF] == 1'b0);
    check("IF set again after IRET", st[13][F_IF] == 1'b1);
    check("return address pushed", mem_word(16'h0FFA) == 16'h0502);
    check("SP restored", st[4] == 16'h1000);
    repeat (50) @(negedge clk);                    // nothing should happen now
    check("stays halted without a request", dbg_halted);
    raise_intr();                                  // second request
    repeat (3) @(negedge clk);                     // give the CPU time to leave HLT
    wait_halt(2000, ok);                           // runs until the second HLT
    check("HLT wakes on INTR", ok);
    check("second handler ran, then inc bx",
          (st[1] == 16'h0002) && (st[3] == 16'h0001) && (st[12] == 16'h0505));

    $display("Test 2: REP MOVSB interrupted and resumed");  // test 2
    clear_mem();
    mem[16'h0500] = 8'h26;                         // es:
    mem[16'h0501] = 8'hF3;                         // rep
    mem[16'h0502] = 8'hA4;                         // movsb
    mem[16'h0503] = 8'hF4;                         // hlt
    mem[16'h0600] = 8'h42;                         // inc dx
    mem[16'h0601] = 8'hCF;                         // iret
    set_vector(VEC, 16'h0600);                     // handler for vector 21h
    mem[16'h2000] = 8'hA0;                         // source bytes A0..A7 at 2000h
    mem[16'h2001] = 8'hA1;                         // (written one by one: the loop version wiped memory in xsim)
    mem[16'h2002] = 8'hA2;
    mem[16'h2003] = 8'hA3;
    mem[16'h2004] = 8'hA4;
    mem[16'h2005] = 8'hA5;
    mem[16'h2006] = 8'hA6;
    mem[16'h2007] = 8'hA7;
    start(16'h0008, 16'h2000, 16'h3000, 16'hF202);  // CX = 8, IF = 1
    n = 0;                                         // wait until three bytes are copied
    while ((st[1] != 16'h0005) && (n < 2000)) begin
      @(negedge clk);
      n++;
    end
    raise_intr();                                  // interrupt in the middle of the REP
    n = 0;
    while ((st[2] != 16'h0001) && (n < 2000)) begin  // wait for the handler's inc dx
      @(negedge clk);
      n++;
    end
    cx_seen  = st[1];                              // CX when the handler ran
    ret_seen = mem_word(16'h0FFA);                 // return address the CPU pushed
    wait_halt(4000, ok);                           // let the copy finish
    check("halts", ok);
    check("handler ran once in the middle", (st[2] == 16'h0001) && (cx_seen > 16'h0000) && (cx_seen < 16'h0008));
    check("resume address is the first prefix", ret_seen == 16'h0500);
    ok = 1'b1;                                     // compare source and destination
    for (int i = 0; i < 8; i++)
      if (mem[16'h3000 + i] !== mem[16'h2000 + i]) ok = 1'b0;
    check("copy completed", ok);
    check("final registers", (st[1] == 16'h0000) && (st[6] == 16'h2008) &&
                             (st[7] == 16'h3008) && (st[12] == 16'h0504));

    $display("Test 3: no interrupt between MOV SS and the next instruction");  // test 3
    clear_mem();
    mem[16'h0500] = 8'h8E;                         // mov ss,ax
    mem[16'h0501] = 8'hD0;                         // ModR/M: ss <- ax
    mem[16'h0502] = 8'hBC;                         // mov sp,2000h
    mem[16'h0503] = 8'h00;                         // imm16 low
    mem[16'h0504] = 8'h20;                         // imm16 high
    mem[16'h0505] = 8'hF4;                         // hlt
    mem[16'h0600] = 8'h42;                         // inc dx
    mem[16'h0601] = 8'hCF;                         // iret
    set_vector(VEC, 16'h0600);                     // handler for vector 21h
    start(16'h0000, 16'h0000, 16'h0000, 16'hF202);  // IF = 1
    @(negedge clk);                                // CPU has left the boundary
    raise_intr();                                  // request arrives during MOV SS
    wait_halt(2000, ok);
    check("halts", ok);
    check("handler ran", st[2] == 16'h0001);
    check("interrupt used the new stack, after MOV SP", mem_word(16'h1FFA) == 16'h0505);

    $display("");                                  // final summary
    if (fails == 0) $display("ALL PASSED");
    else            $display("%0d FAILED", fails);
    $finish;                                       // end the simulation
  end

endmodule
