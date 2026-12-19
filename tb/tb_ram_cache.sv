`timescale 1ns / 1ps

module tb_ram_cache;                               // ram_cache + ram_ddr3_port against a behavioural MIG, checked against a plain array

  localparam int OPS  = 40000;                     // CPU transfers to run
  localparam logic [26:0] BASE = 27'h0400000;

  logic clk = 1'b0;                                // PC clock, 25 MHz
  always #20 clk = ~clk;
  logic ui_clk = 1'b0;                             // MIG clock, ~166 MHz
  always #3 ui_clk = ~ui_clk;

  logic         rst, ui_rst;
  logic [19:0]  addr;
  logic         sel, rd, wr, ready;
  logic [7:0]   wdata, rdata;
  logic         req, wb, done;
  logic [15:0]  wb_line, rd_line;
  logic         wb_hi, rd_hi, snap_save, snap_load, snap_busy;
  logic [127:0] wline, rline;
  logic [26:0]  app_addr;
  logic [2:0]   app_cmd;
  logic         app_en, app_rdy;
  logic [63:0]  app_wdf_data, app_rd_data;
  logic         app_wdf_wren, app_wdf_end, app_wdf_rdy;
  logic         app_rd_data_valid, app_rd_data_end;

  ram_cache dut_cache (
    .clk (clk), .rst (rst), .addr (addr), .sel (sel), .rd (rd), .wr (wr), .wdata (wdata), .rdata (rdata), .ready (ready),
    .req (req), .wb (wb), .wb_line (wb_line), .rd_line (rd_line), .wline (wline), .done_async (done), .rline (rline),
    .wb_hi (wb_hi), .rd_hi (rd_hi), .snap_save (snap_save), .snap_load (snap_load), .snap_busy (snap_busy)
  );

  ram_ddr3_port #(.BASE(BASE)) dut_port (
    .clk (ui_clk), .rst (ui_rst), .req_async (req), .wb (wb), .wb_line (wb_line), .rd_line (rd_line), .wline (wline),
    .wb_hi (wb_hi), .rd_hi (rd_hi),
    .done (done), .rline (rline),
    .app_addr (app_addr), .app_cmd (app_cmd), .app_en (app_en), .app_rdy (app_rdy),
    .app_wdf_data (app_wdf_data), .app_wdf_wren (app_wdf_wren), .app_wdf_end (app_wdf_end), .app_wdf_rdy (app_wdf_rdy),
    .app_rd_data (app_rd_data), .app_rd_data_valid (app_rd_data_valid), .app_rd_data_end (app_rd_data_end)
  );

  // ---------------------------------------------------------------- behavioural MIG (same model as tb_ddr3_test), 1 MB of PC lines
  logic [127:0] mem [0:131071];                    // indexed by line number = (app_addr - BASE) / 8: the PC's MB, then the save-state MB
  logic [26:0]  rd_addr [0:15];
  int           rd_head, rd_tail, rd_wait;
  logic [63:0]  wr_lo;                             // first beat (bytes 0-7)
  logic [26:0]  wa_q [0:15];
  logic [127:0] wd_q [0:15];
  int           wa_head, wa_tail, wd_head, wd_tail;
  logic         second;
  int           bad_addr;

  function automatic int line_of(input logic [26:0] a);
    logic [26:0] off;
    off = a - BASE;
    line_of = int'(off[19:3]);
  endfunction

  always @(posedge ui_clk) begin
    app_rdy     <= ($urandom_range(0, 3) != 0);
    app_wdf_rdy <= ($urandom_range(0, 3) != 0);
    app_rd_data_valid <= 1'b0;
    app_rd_data_end   <= 1'b0;
    if (app_en && app_rdy) begin
      if (app_addr < BASE || app_addr[2:0] != 3'b000) bad_addr++;
      if (app_cmd == 3'b001) begin
        rd_addr[rd_tail % 16] <= app_addr;
        rd_tail <= rd_tail + 1;
      end else begin
        wa_q[wa_tail % 16] <= app_addr;
        wa_tail <= wa_tail + 1;
      end
    end
    if (app_wdf_wren && app_wdf_rdy) begin
      if (!app_wdf_end) wr_lo <= app_wdf_data;
      else begin
        wd_q[wd_tail % 16] <= {app_wdf_data, wr_lo};   // second beat = bytes 8-15
        wd_tail <= wd_tail + 1;
      end
    end
    if (wa_head != wa_tail && wd_head != wd_tail) begin
      mem[line_of(wa_q[wa_head % 16])] <= wd_q[wd_head % 16];
      wa_head <= wa_head + 1;
      wd_head <= wd_head + 1;
    end
    if (rd_head != rd_tail) begin
      if (rd_wait < 10) rd_wait <= rd_wait + 1;
      else if (!second) begin
        app_rd_data       <= mem[line_of(rd_addr[rd_head % 16])][63:0];
        app_rd_data_valid <= 1'b1;
        second            <= 1'b1;
      end else begin
        app_rd_data       <= mem[line_of(rd_addr[rd_head % 16])][127:64];
        app_rd_data_valid <= 1'b1;
        app_rd_data_end   <= 1'b1;
        second            <= 1'b0;
        rd_wait           <= 0;
        rd_head           <= rd_head + 1;
      end
    end
  end

  // ---------------------------------------------------------------- the CPU side: one transfer at a time, like cpu8088 with BUS_GAP = 1
  logic [7:0] ref_mem [0:1048575];                 // what memory should hold
  int         fails, reads, waits_total, max_wait;

  task automatic xfer(input logic [19:0] a, input logic is_wr, input logic [7:0] d, input bit gap);
    int w;                                         // called just after a negative edge
    addr = a;  sel = 1'b1;  rd = !is_wr;  wr = is_wr;  wdata = d;
    #1;
    w = 0;
    while (!ready) begin                           // ready is looked at mid-cycle: high means the next edge completes it
      @(negedge clk);
      #1;
      w++;
      if (w > 2000) begin
        $display("  FAIL: no ready after 2000 clocks at %05h", a);
        fails++;
        break;
      end
    end
    if (!is_wr) begin                              // the CPU samples rdata on that edge
      reads++;
      if (rdata !== ref_mem[a]) begin
        if (fails < 10) $display("  FAIL read %05h: %02h, expected %02h", a, rdata, ref_mem[a]);
        fails++;
      end
    end else ref_mem[a] = d;
    waits_total += w;
    if (w > max_wait) max_wait = w;
    @(negedge clk);                                // the completing edge has passed
    if (gap) begin                                 // BUS_GAP = 1: one idle clock; BUS_GAP = 0: the next transfer starts now
      rd = 1'b0;  wr = 1'b0;
      @(negedge clk);
    end
  endtask

  logic [7:0] saved_ref [0:1048575];             // memory as it was at the save

  task automatic snap(input logic load);         // like xt_system: hold the request until busy, wait until done
    int w;
    @(negedge clk);
    snap_save = !load;  snap_load = load;
    w = 0;
    while (!snap_busy) begin
      @(negedge clk);
      w++;
      if (w > 1000) begin $display("  FAIL: snapshot never started"); fails++; break; end
    end
    snap_save = 1'b0;  snap_load = 1'b0;
    w = 0;
    while (snap_busy) begin
      @(negedge clk);
      w++;
      if (w > 20_000_000) begin $display("  FAIL: snapshot never finished"); fails++; break; end
    end
  endtask

  int hot [4];
  logic [19:0] prev;                                     // a few busy regions, like code, stack and data

  initial begin
    for (int i = 0; i < 1048576; i++) ref_mem[i] = 8'h00;
    for (int i = 0; i < 131072; i++)  mem[i] = '0;
    snap_save = 1'b0;  snap_load = 1'b0;
    fails = 0;  reads = 0;  waits_total = 0;  max_wait = 0;  bad_addr = 0;
    rd_head = 0;  rd_tail = 0;  rd_wait = 0;  wa_head = 0;  wa_tail = 0;  wd_head = 0;  wd_tail = 0;  second = 1'b0;
    addr = '0;  sel = 1'b0;  rd = 1'b0;  wr = 1'b0;  wdata = '0;
    rst = 1'b1;  ui_rst = 1'b1;
    repeat (5) @(posedge clk);
    ui_rst = 1'b0;
    repeat (2) @(posedge clk);
    rst = 1'b0;
    @(negedge clk);

    hot[0] = 20'h00400;  hot[1] = 20'h0FF00;  hot[2] = 20'h12340;  hot[3] = 20'h9F000;
    for (int n = 0; n < OPS; n++) begin
      logic [19:0] a;
      int r;
      if (n == OPS / 2) $display("  first half done (bus gap after each transfer); second half back to back");
      r = $urandom_range(0, 99);
      if (r < 35 && n > 0) a = 20'(prev + 1);                                    // runs of sequential bytes (instruction fetch)
      else if (r < 70) a = 20'(hot[$urandom_range(0, 3)] + $urandom_range(0, 511));  // mostly near a hot spot
      else        a = 20'($urandom_range(0, 640*1024 - 1));                      // sometimes anywhere in 640 KB
      if (r < 15 && n % 5000 == 4999) hot[$urandom_range(0, 3)] = $urandom_range(0, 640*1024 - 600);  // hot spots move
      if (a >= 640*1024) a = 20'(a - 4096);
      xfer(a, $urandom_range(0, 2) == 0, 8'($urandom), n < OPS / 2);           // one write in three; first half with a bus gap
      prev = a;
    end

    for (int a = 0; a < 640*1024; a += 977) xfer(20'(a), 1'b0, 8'h00, 1'b0);           // final read-back sweep

    // ---------------------------------------------------------------- save state: save, scribble, load, everything as at the save
    begin
      int t0;
      t0 = $time;
      snap(1'b0);
      $display("  save state took %0d clocks", ($time - t0) / 40);
      for (int i = 0; i < 1048576; i++) saved_ref[i] = ref_mem[i];
      for (int n = 0; n < 5000; n++) begin          // change memory after the save
        logic [19:0] a;
        a = 20'($urandom_range(0, 640*1024 - 1));
        xfer(a, $urandom_range(0, 1) == 0, 8'($urandom), 1'b0);
      end
      t0 = $time;
      snap(1'b1);
      $display("  load state took %0d clocks", ($time - t0) / 40);
      for (int i = 0; i < 1048576; i++) ref_mem[i] = saved_ref[i];
      for (int a = 0; a < 640*1024; a += 97) xfer(20'(a), 1'b0, 8'h00, 1'b0);       // everything is back
      for (int n = 0; n < 3000; n++) begin          // and keeps working
        logic [19:0] a;
        a = 20'($urandom_range(0, 640*1024 - 1));
        xfer(a, $urandom_range(0, 2) == 0, 8'($urandom), n % 2 == 0);
      end
      for (int a = 0; a < 640*1024; a += 977) xfer(20'(a), 1'b0, 8'h00, 1'b0);
    end

    $display("\n  %0d transfers, %0d reads checked, average wait %0d.%02d clocks, longest %0d",
             OPS + 671, reads, waits_total / (OPS + 671), (waits_total * 100 / (OPS + 671)) % 100, max_wait);
    if (bad_addr != 0) begin
      $display("  FAIL: %0d DDR3 commands below BASE or not on a burst boundary", bad_addr);
      fails++;
    end
    if (fails == 0) $display("ALL PASSED");
    else            $display("%0d FAILED", fails);
    $finish;
  end

endmodule
