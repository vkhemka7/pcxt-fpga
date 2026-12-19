`timescale 1ns / 1ps

module tb_ddr3_test;                               // ddr3_test against a behavioural MIG (same model as tb_disk_ddr3), small memory

  localparam int BURSTS = 256;                     // 4 KB: enough to check the sequencing

  logic clk = 1'b0;
  always #3 clk = ~clk;

  logic         rst, calib;
  logic [26:0]  app_addr;
  logic [2:0]   app_cmd;
  logic         app_en, app_rdy;
  logic [63:0]  app_wdf_data, app_rd_data;
  logic         app_wdf_wren, app_wdf_end, app_wdf_rdy;
  logic         app_rd_data_valid, app_rd_data_end;
  logic [15:0]  passes, errors;
  logic [22:0]  first_err, burst;
  logic [1:0]   phase;

  ddr3_test #(.BURSTS(BURSTS)) dut (
    .clk (clk), .rst (rst), .calib_done (calib),
    .app_addr (app_addr), .app_cmd (app_cmd), .app_en (app_en), .app_rdy (app_rdy),
    .app_wdf_data (app_wdf_data), .app_wdf_wren (app_wdf_wren), .app_wdf_end (app_wdf_end), .app_wdf_rdy (app_wdf_rdy),
    .app_rd_data (app_rd_data), .app_rd_data_valid (app_rd_data_valid), .app_rd_data_end (app_rd_data_end),
    .passes (passes), .errors (errors), .first_err (first_err), .phase (phase), .burst (burst), .dbg_state (), .dbg_stuck ()
  );

  // ---------------------------------------------------------------- behavioural MIG: 128-bit bursts, random back-pressure
  logic [127:0] mem [0:BURSTS-1];
  logic [26:0]  rd_addr [0:15];                    // accepted reads (plain array: xsim and queues don't mix well)
  int           rd_head, rd_tail, rd_wait;
  logic [63:0]  wr_hi;                             // first data beat of the write being received
  logic [26:0]  wa_q [0:15];                       // write command FIFO (addresses)
  logic [127:0] wd_q [0:15];                       // write data FIFO (whole bursts)
  int           wa_head, wa_tail, wd_head, wd_tail;
  logic         second, stuck;                     // stuck = force data bit 5 to 1 on writes (fault injection)

  // Like the real MIG: write commands and write data are queued separately and paired in order,
  // so the data may come before or after its command.
  always @(posedge clk) begin
    app_rdy     <= ($urandom_range(0, 3) != 0);
    app_wdf_rdy <= ($urandom_range(0, 3) != 0);
    app_rd_data_valid <= 1'b0;
    app_rd_data_end   <= 1'b0;
    if (app_en && app_rdy) begin
      if (app_cmd == 3'b001) begin
        rd_addr[rd_tail % 16] <= app_addr;
        rd_tail <= rd_tail + 1;
      end else begin
        wa_q[wa_tail % 16] <= app_addr;
        wa_tail <= wa_tail + 1;
      end
    end
    if (app_wdf_wren && app_wdf_rdy) begin
      if (!app_wdf_end) wr_hi <= app_wdf_data;
      else begin
        wd_q[wd_tail % 16] <= {wr_hi, app_wdf_data};
        wd_tail <= wd_tail + 1;
      end
    end
    if (wa_head != wa_tail && wd_head != wd_tail) begin   // pair the oldest command with the oldest data
      mem[wa_q[wa_head % 16][3 +: $clog2(BURSTS)]] <= wd_q[wd_head % 16] | (stuck ? 128'h20 : 128'h0);
      wa_head <= wa_head + 1;
      wd_head <= wd_head + 1;
    end
    if (rd_head != rd_tail) begin
      if (rd_wait < 6) rd_wait <= rd_wait + 1;
      else if (!second) begin
        app_rd_data       <= mem[rd_addr[rd_head % 16][3 +: $clog2(BURSTS)]][127:64];
        app_rd_data_valid <= 1'b1;
        second            <= 1'b1;
      end else begin
        app_rd_data       <= mem[rd_addr[rd_head % 16][3 +: $clog2(BURSTS)]][63:0];
        app_rd_data_valid <= 1'b1;
        app_rd_data_end   <= 1'b1;
        second            <= 1'b0;
        rd_wait           <= 0;
        rd_head           <= rd_head + 1;
      end
    end
  end

  // ---------------------------------------------------------------- test
  int fails = 0;

  initial begin
    rst = 1'b1;  calib = 1'b0;  stuck = 1'b0;  second = 1'b0;
    rd_head = 0;  rd_tail = 0;  rd_wait = 0;  wa_head = 0;  wa_tail = 0;  wd_head = 0;  wd_tail = 0;
    repeat (5) @(posedge clk);
    rst = 1'b0;
    repeat (20) @(posedge clk);
    calib = 1'b1;

    wait (passes == 16'd3);                        // three clean passes
    @(posedge clk);
    if (errors !== 16'd0) begin
      $display("  FAIL: %0d errors on a good memory (first at burst %0d)", errors, first_err);
      fails++;
    end else $display("  ok    3 passes over %0d bursts, 0 errors", BURSTS);

    stuck = 1'b1;                                  // now break the memory: it must notice
    wait (passes == 16'd5);
    @(posedge clk);
    if (errors == 16'd0) begin
      $display("  FAIL: a stuck data bit was not detected");
      fails++;
    end else $display("  ok    stuck bit detected: %0d errors, first at burst %0d", errors, first_err);

    if (fails == 0) $display("ALL PASSED");
    else            $display("%0d FAILED", fails);
    $finish;
  end

  initial begin                                    // safety net
    #50ms;
    $display("FAIL: timeout (passes=%0d phase=%0d burst=%0d)", passes, phase, burst);
    $finish;
  end

endmodule
