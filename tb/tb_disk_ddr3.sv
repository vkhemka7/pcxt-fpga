`timescale 1ns / 1ps                              // 1 ns time unit

module tb_disk_ddr3;                               // disk_ddr3 against a behavioural MIG that stores data the way sdcard_init does

  logic clk = 1'b0;                                // ui_clk stand-in
  always #3 clk = ~clk;

  logic         rst;
  logic         req, done;                         // command handshake
  logic [1:0]   cmd;
  logic [23:0]  lba;
  logic [26:0]  app_addr;
  logic [2:0]   app_cmd;
  logic         app_en, app_rdy;
  logic [63:0]  app_wdf_data, app_rd_data;
  logic         app_wdf_wren, app_wdf_end, app_wdf_rdy;
  logic         app_rd_data_valid, app_rd_data_end;
  logic [8:0]   buf_addr;
  logic         buf_we;
  logic [7:0]   buf_wdata, buf_rdata;

  disk_ddr3 dut (
    .clk               (clk),
    .rst               (rst),
    .req_async         (req),
    .cmd               (cmd),
    .lba               (lba),
    .done              (done),
    .app_addr          (app_addr),
    .app_cmd           (app_cmd),
    .app_en            (app_en),
    .app_rdy           (app_rdy),
    .app_wdf_data      (app_wdf_data),
    .app_wdf_wren      (app_wdf_wren),
    .app_wdf_end       (app_wdf_end),
    .app_wdf_rdy       (app_wdf_rdy),
    .app_rd_data       (app_rd_data),
    .app_rd_data_valid (app_rd_data_valid),
    .app_rd_data_end   (app_rd_data_end),
    .buf_addr          (buf_addr),
    .buf_we            (buf_we),
    .buf_wdata         (buf_wdata),
    .buf_rdata         (buf_rdata)
  );

  // ---------------------------------------------------------------- the sector window (port B only)
  logic [7:0] win [0:511];
  always @(posedge clk) begin                      // plain always: the test also writes these variables
    if (buf_we) win[buf_addr] <= buf_wdata;
    buf_rdata <= win[buf_addr];
  end

  // ---------------------------------------------------------------- behavioural MIG
  // Memory holds 128-bit bursts indexed by MIG address / 8. sdcard_init writes data_r[127:64] first
  // and data_r[63:0] second, with SD byte i in data_r[8i +: 8]; reads return the halves in that order.
  logic [127:0] mem [0:4095];                      // 4096 bursts = 64 KB = 128 sectors
  logic [26:0]  rd_q [$];                          // accepted read commands
  logic [26:0]  wr_addr;
  logic         wr_pending, wr_second;
  logic [63:0]  wr_hi;
  int           rd_wait;

  function automatic byte unsigned pattern(input int sector, input int i);  // the image's byte i of a sector
    return byte'((sector * 7 + i * 13 + (i >> 8)) & 8'hFF);
  endfunction

  initial begin                                    // what sdcard_init would have put in DDR3
    for (int b = 0; b < 4096; b++) begin
      for (int i = 0; i < 16; i++) mem[b][8*i +: 8] = pattern(b / 32, (b % 32) * 16 + i);
    end
  end

  always @(posedge clk) begin                      // plain always: the test also writes these variables
    app_rdy     <= ($urandom_range(0, 3) != 0);    // random back-pressure
    app_wdf_rdy <= ($urandom_range(0, 3) != 0);
    app_rd_data_valid <= 1'b0;
    app_rd_data_end   <= 1'b0;
    if (app_en && app_rdy) begin
      if (app_cmd == 3'b001) rd_q.push_back(app_addr);
      else begin
        wr_addr    <= app_addr;
        wr_pending <= 1'b1;
      end
    end
    if (app_wdf_wren && app_wdf_rdy) begin
      if (!app_wdf_end) wr_hi <= app_wdf_data;     // first half
      else begin
        mem[wr_addr[14:3]] <= {wr_hi, app_wdf_data};
        wr_pending <= 1'b0;
      end
    end
    if (rd_q.size() != 0) begin                    // answer reads after a few clocks, high half first
      if (rd_wait < 6) rd_wait <= rd_wait + 1;
      else if (!wr_second) begin
        app_rd_data       <= mem[rd_q[0][14:3]][127:64];
        app_rd_data_valid <= 1'b1;
        wr_second         <= 1'b1;
      end else begin
        app_rd_data       <= mem[rd_q[0][14:3]][63:0];
        app_rd_data_valid <= 1'b1;
        app_rd_data_end   <= 1'b1;
        wr_second         <= 1'b0;
        rd_wait           <= 0;
        void'(rd_q.pop_front());
      end
    end
  end

  // ---------------------------------------------------------------- test
  int fails;

  task automatic run(input logic [1:0] c, input int sector);  // one command, wait for done
    logic old;
    old = done;
    cmd = c;
    lba = 24'(sector);
    @(posedge clk);
    req = ~req;
    while (done == old) @(posedge clk);
    repeat (3) @(posedge clk);
  endtask

  initial begin
    rst = 1'b1;  req = 1'b0;  cmd = 2'd0;  lba = 24'd0;  fails = 0;
    wr_pending = 1'b0;  wr_second = 1'b0;  rd_wait = 0;
    repeat (5) @(posedge clk);
    rst = 1'b0;

    for (int s = 0; s < 3; s++) begin              // read sectors 0, 1, 2
      run(2'd1, s * 37 % 128);
      for (int i = 0; i < 512; i++)
        if (win[i] !== pattern(s * 37 % 128, i)) begin
          if (fails < 10) $display("  FAIL read sector %0d byte %0d: %h, expected %h", s * 37 % 128, i, win[i], pattern(s * 37 % 128, i));
          fails++;
        end
    end

    for (int i = 0; i < 512; i++) win[i] = 8'(i * 3 + 1);  // write a new sector 5
    run(2'd2, 5);
    for (int i = 0; i < 512; i++) win[i] = 8'h00;
    run(2'd1, 6);                                  // read something else in between
    run(2'd1, 5);                                  // read sector 5 back
    for (int i = 0; i < 512; i++)
      if (win[i] !== 8'(i * 3 + 1)) begin
        if (fails < 20) $display("  FAIL write/read-back byte %0d: %h, expected %h", i, win[i], 8'(i * 3 + 1));
        fails++;
      end
    for (int i = 0; i < 16; i++)                   // and the stored burst uses the sdcard_init byte order
      if (mem[5 * 32][8*i +: 8] !== 8'(i * 3 + 1)) begin
        $display("  FAIL byte order in DDR3: byte %0d", i);
        fails++;
      end

    $display("\n==== disk_ddr3: %0d failures ====", fails);
    if (fails == 0) $display("ALL PASSED");
    $finish;
  end

endmodule
