`timescale 1ns / 1ps

module tb_uart_disk;                               // Mac link + image upload + disk sectors + RAM, all sharing one behavioural MIG
  // What it checks:
  //   1. ping gets 'P' back
  //   2. keyboard bytes come out of the keyboard queue in order
  //   3. a 4-sector image uploaded over the serial line is held in reset, answered with 'D' + the right sum, and sets disk_ready
  //   4. disk_ddr3 reads every sector back byte for byte (so the upload uses the same byte order as the disk device)
  //   5. a sector written by the PC side reads back correctly
  //   6. a zero-length upload is refused with 'E'; the reset command pulses pc_hold
  //   7. a batch: 05 writes sectors at an offset, 06 zero-fills part of them, 07 boots; the PC stays held in between
  //   8. a batch with an out-of-range step ends with the image not ready
  //   all while the RAM port does random line writes and reads through the arbiter, which are checked too

  localparam int CPB      = 8;                     // clocks per bit in this test (faster than the board's 27, to keep it short)
  localparam real BIT_NS  = 8 * 40.0 * 1.006;      // the "Mac" sends 0.6% slow, like a real baud-rate mismatch
  localparam int SECTORS  = 4;
  localparam logic [26:0] DISK_BASE = 27'h0000000;
  localparam logic [26:0] RAM_BASE  = 27'h2000000;

  logic clk = 1'b0;                                // PC clock, 25 MHz
  always #20 clk = ~clk;
  logic ui_clk = 1'b0;                             // MIG clock, ~166 MHz
  always #3 ui_clk = ~ui_clk;

  logic rst, ui_rst;
  int   fails;

  // ---------------------------------------------------------------- the design under test
  logic         rxd, txd;
  logic [7:0]   kb_data;
  logic         kb_valid, kb_ready;
  logic         pc_hold, disk_ready, loading, load_error;
  logic         ln_req, ln_done;
  logic [21:0]  ln_idx;
  logic [127:0] ln_data;

  uart_host #(.CLKS_PER_BIT(CPB), .TIMEOUT_CLKS(2_000_000)) dut_host (
    .clk (clk), .rst (rst), .rxd (rxd), .txd (txd),
    .kb_data (kb_data), .kb_valid (kb_valid), .kb_ready (kb_ready),
    .pc_hold (pc_hold), .disk_ready (disk_ready), .loading (loading), .load_error (load_error),
    .ln_req (ln_req), .ln_idx (ln_idx), .ln_data (ln_data), .ln_done_async (ln_done),
    .dbg_rx_lines (), .dbg_wr_lines (), .dbg_frame_errs (),
    .snap_save (), .snap_load ()
  );

  logic [26:0]      app_addr;
  logic [2:0]       app_cmd;
  logic             app_en, app_rdy;
  logic [63:0]      app_wdf_data, app_rd_data;
  logic             app_wdf_wren, app_wdf_end, app_wdf_rdy;
  logic             app_rd_data_valid, app_rd_data_end;
  logic [2:0][26:0] m_addr;
  logic [2:0][2:0]  m_cmd;
  logic [2:0]       m_en, m_rdy;
  logic [2:0][63:0] m_wdf_data;
  logic [2:0]       m_wdf_wren, m_wdf_end, m_wdf_rdy, m_rd_valid;

  mig_arbiter dut_arb (
    .clk (ui_clk), .rst (ui_rst),
    .m_addr (m_addr), .m_cmd (m_cmd), .m_en (m_en), .m_rdy (m_rdy),
    .m_wdf_data (m_wdf_data), .m_wdf_wren (m_wdf_wren), .m_wdf_end (m_wdf_end), .m_wdf_rdy (m_wdf_rdy),
    .m_rd_valid (m_rd_valid),
    .app_addr (app_addr), .app_cmd (app_cmd), .app_en (app_en), .app_rdy (app_rdy),
    .app_wdf_data (app_wdf_data), .app_wdf_wren (app_wdf_wren), .app_wdf_end (app_wdf_end), .app_wdf_rdy (app_wdf_rdy),
    .app_rd_data_valid (app_rd_data_valid), .app_rd_data_end (app_rd_data_end)
  );

  logic         ram_req, ram_wb, ram_done;         // master 0, driven by the test like ram_cache would
  logic [15:0]  ram_wb_line, ram_rd_line;
  logic [127:0] ram_wline, ram_rline;

  ram_ddr3_port #(.BASE(RAM_BASE)) dut_ram (
    .clk (ui_clk), .rst (ui_rst), .req_async (ram_req), .wb (ram_wb), .wb_line (ram_wb_line), .rd_line (ram_rd_line), .wb_hi (1'b0), .rd_hi (1'b0),
    .wline (ram_wline), .done (ram_done), .rline (ram_rline),
    .app_addr (m_addr[0]), .app_cmd (m_cmd[0]), .app_en (m_en[0]), .app_rdy (m_rdy[0]),
    .app_wdf_data (m_wdf_data[0]), .app_wdf_wren (m_wdf_wren[0]), .app_wdf_end (m_wdf_end[0]), .app_wdf_rdy (m_wdf_rdy[0]),
    .app_rd_data (app_rd_data), .app_rd_data_valid (m_rd_valid[0]), .app_rd_data_end (app_rd_data_end)
  );

  logic        disk_req, disk_done;                // master 1, driven by the test like xt_disk would
  logic [1:0]  disk_cmd;
  logic [23:0] disk_lba;
  logic [8:0]  bb_addr;
  logic        bb_we;
  logic [7:0]  bb_wdata, bb_rdata;

  disk_ddr3 #(.BASE(DISK_BASE)) dut_disk (
    .clk (ui_clk), .rst (ui_rst), .req_async (disk_req), .cmd (disk_cmd), .lba (disk_lba), .done (disk_done),
    .app_addr (m_addr[1]), .app_cmd (m_cmd[1]), .app_en (m_en[1]), .app_rdy (m_rdy[1]),
    .app_wdf_data (m_wdf_data[1]), .app_wdf_wren (m_wdf_wren[1]), .app_wdf_end (m_wdf_end[1]), .app_wdf_rdy (m_wdf_rdy[1]),
    .app_rd_data (app_rd_data), .app_rd_data_valid (m_rd_valid[1]), .app_rd_data_end (app_rd_data_end),
    .buf_addr (bb_addr), .buf_we (bb_we), .buf_wdata (bb_wdata), .buf_rdata (bb_rdata)
  );

  logic [8:0] ba_addr;                             // the CPU's side of the sector window
  logic       ba_we;
  logic [7:0] ba_wdata, ba_rdata;

  sector_buf dut_buf (
    .clk_a (clk), .addr_a (ba_addr), .we_a (ba_we), .wdata_a (ba_wdata), .rdata_a (ba_rdata),
    .clk_b (ui_clk), .addr_b (bb_addr), .we_b (bb_we), .wdata_b (bb_wdata), .rdata_b (bb_rdata)
  );

  disk_line_writer #(.BASE(DISK_BASE)) dut_wr (
    .clk (ui_clk), .rst (ui_rst), .req_async (ln_req), .idx (ln_idx), .data (ln_data), .done (ln_done),
    .app_addr (m_addr[2]), .app_cmd (m_cmd[2]), .app_en (m_en[2]), .app_rdy (m_rdy[2]),
    .app_wdf_data (m_wdf_data[2]), .app_wdf_wren (m_wdf_wren[2]), .app_wdf_end (m_wdf_end[2]), .app_wdf_rdy (m_wdf_rdy[2])
  );

  // ---------------------------------------------------------------- behavioural MIG: random stalls, reads answered 10 clocks later
  logic [127:0] mem [0:4095];                      // lines 0-2047: disk area; 2048-4095: RAM lines 0-2047
  logic [26:0]  rd_addr [0:15];
  int           rd_head, rd_tail, rd_wait;
  logic [63:0]  wr_lo;
  logic [26:0]  wa_q [0:15];
  logic [127:0] wd_q [0:15];
  int           wa_head, wa_tail, wd_head, wd_tail;
  logic         second;
  int           bad_addr;

  function automatic int slot_of(input logic [26:0] a);
    if (a >= RAM_BASE) slot_of = 2048 + int'((a - RAM_BASE) >> 3) % 2048;
    else               slot_of = int'(a >> 3) % 2048;
  endfunction

  always @(posedge ui_clk) begin
    app_rdy           <= ($urandom_range(0, 3) != 0);
    app_wdf_rdy       <= ($urandom_range(0, 3) != 0);
    app_rd_data_valid <= 1'b0;
    app_rd_data_end   <= 1'b0;
    if (app_en && app_rdy) begin
      if (app_addr[2:0] != 3'b000) bad_addr++;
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
        wd_q[wd_tail % 16] <= {app_wdf_data, wr_lo};   // first beat low, as it is read back
        wd_tail <= wd_tail + 1;
      end
    end
    if (wa_head != wa_tail && wd_head != wd_tail) begin
      mem[slot_of(wa_q[wa_head % 16])] <= wd_q[wd_head % 16];
      wa_head <= wa_head + 1;
      wd_head <= wd_head + 1;
    end
    if (rd_head != rd_tail) begin
      if (rd_wait < 10) rd_wait <= rd_wait + 1;
      else if (!second) begin
        app_rd_data       <= mem[slot_of(rd_addr[rd_head % 16])][63:0];
        app_rd_data_valid <= 1'b1;
        second            <= 1'b1;
      end else begin
        app_rd_data       <= mem[slot_of(rd_addr[rd_head % 16])][127:64];
        app_rd_data_valid <= 1'b1;
        app_rd_data_end   <= 1'b1;
        second            <= 1'b0;
        rd_wait           <= 0;
        rd_head           <= rd_head + 1;
      end
    end
  end

  // ---------------------------------------------------------------- the "Mac": serial out, serial in
  task automatic send_byte(input logic [7:0] b);
    rxd = 1'b0;                                    // start bit
    #(BIT_NS);
    for (int i = 0; i < 8; i++) begin
      rxd = b[i];
      #(BIT_NS);
    end
    rxd = 1'b1;                                    // stop bit
    #(BIT_NS);
  endtask

  logic [7:0] got [0:127];                          // bytes the board sent back
  int         got_n;

  always begin                                     // serial receiver for txd (board side runs at exactly CPB clocks per bit)
    @(negedge txd);
    #(CPB * 40 * 1.5);                             // middle of bit 0
    begin : rx_byte
      logic [7:0] b;
      for (int i = 0; i < 8; i++) begin
        b[i] = txd;
        #(CPB * 40);
      end
      if (txd !== 1'b1) begin
        $display("  FAIL: bad stop bit from the board");
        fails++;
      end
      got[got_n] = b;
      got_n++;
    end
  end

  int reply_base;                                  // replies already checked

  task automatic expect_reply(input int n, input logic [7:0] b0, input logic [7:0] b1, input logic [7:0] b2, input string what);
    int t;
    logic [7:0] want [3];
    want[0] = b0;  want[1] = b1;  want[2] = b2;
    t = 0;
    while (got_n < reply_base + n && t < 200000) begin
      @(posedge clk);
      t++;
    end
    if (got_n < reply_base + n) begin
      $display("  FAIL: %s: no reply", what);
      fails++;
    end else begin
      for (int i = 0; i < n; i++) begin
        if (got[reply_base + i] !== want[i]) begin
          $display("  FAIL: %s: reply byte %0d is %02h, expected %02h", what, i, got[reply_base + i], want[i]);
          fails++;
        end
      end
      $display("  %s: ok", what);
    end
    reply_base = reply_base + n;
  endtask

  // ---------------------------------------------------------------- keyboard side: take bytes whenever there are any
  logic [7:0] keys [0:15];
  int         keys_n;
  assign kb_ready = 1'b1;
  always @(posedge clk) if (kb_valid && kb_ready) begin
    keys[keys_n] <= kb_data;
    keys_n <= keys_n + 1;
  end

  // ---------------------------------------------------------------- RAM traffic in the background (PC clock side)
  logic [127:0] ram_ref [0:2047];
  logic         ram_known [0:2047];
  logic         ram_stop;
  int           ram_ops;

  initial begin : ram_traffic
    ram_req = 1'b0;  ram_wb = 1'b0;  ram_wb_line = '0;  ram_rd_line = '0;  ram_wline = '0;
    ram_ops = 0;
    wait (rst == 1'b0);
    repeat (20) @(posedge clk);
    while (!ram_stop) begin : one_op
      logic [15:0] wl, rl;
      logic        do_wb;
      int          t;
      wl    = 16'($urandom_range(0, 2047));
      rl    = 16'($urandom_range(0, 2047));
      do_wb = ($urandom_range(0, 1) == 1);
      if (do_wb) rl = wl;                          // write a line, then read it straight back
      @(negedge clk);
      ram_wb      = do_wb;
      ram_wb_line = wl;
      ram_rd_line = rl;
      ram_wline   = {$urandom, $urandom, $urandom, $urandom};
      if (do_wb) begin
        ram_ref[wl]   = ram_wline;
        ram_known[wl] = 1'b1;
      end
      ram_req = ~ram_req;
      t = 0;
      while (ram_done !== ram_req && t < 10000) begin
        @(posedge clk);
        t++;
      end
      if (t >= 10000) begin
        $display("  FAIL: RAM port stuck");
        fails++;
        break;
      end
      @(posedge clk);
      if (ram_known[rl] && ram_rline !== ram_ref[rl]) begin
        if (fails < 10) $display("  FAIL: RAM line %0d read back wrong", rl);
        fails++;
      end
      ram_ops++;
      repeat ($urandom_range(0, 30)) @(posedge clk);
    end
  end

  // ---------------------------------------------------------------- disk side: what xt_disk and the CPU would do
  task automatic disk_cmd_run(input int lba, input logic [1:0] c);
    int t;
    @(negedge clk);
    disk_lba = 24'(lba);
    disk_cmd = c;
    disk_req = ~disk_req;
    t = 0;
    while (disk_done !== disk_req && t < 100000) begin
      @(posedge clk);
      t++;
    end
    if (t >= 100000) begin
      $display("  FAIL: disk command %0d on sector %0d never finished", c, lba);
      fails++;
    end
    repeat (2) @(posedge clk);
  endtask

  task automatic buf_read(input int a, output logic [7:0] d);
    @(negedge clk);
    ba_addr = 9'(a);
    ba_we   = 1'b0;
    @(posedge clk);
    @(negedge clk);
    d = ba_rdata;
  endtask

  task automatic buf_write(input int a, input logic [7:0] d);
    @(negedge clk);
    ba_addr  = 9'(a);
    ba_wdata = d;
    ba_we    = 1'b1;
    @(negedge clk);
    ba_we    = 1'b0;
  endtask

  // ---------------------------------------------------------------- the test
  logic [7:0] img [0:SECTORS*512-1];
  logic [15:0] sum;
  logic        saw_hold;

  always @(posedge clk) if (pc_hold) saw_hold <= 1'b1;

  initial begin
    fails = 0;  got_n = 0;  reply_base = 0;  keys_n = 0;  bad_addr = 0;  saw_hold = 1'b0;  ram_stop = 1'b0;
    rd_head = 0;  rd_tail = 0;  rd_wait = 0;  wa_head = 0;  wa_tail = 0;  wd_head = 0;  wd_tail = 0;  second = 1'b0;
    for (int i = 0; i < 4096; i++) mem[i] = '0;
    for (int i = 0; i < 2048; i++) ram_known[i] = 1'b0;
    rxd = 1'b1;
    disk_req = 1'b0;  disk_cmd = 2'd0;  disk_lba = '0;
    ba_addr = '0;  ba_we = 1'b0;  ba_wdata = '0;
    rst = 1'b1;  ui_rst = 1'b1;
    repeat (10) @(posedge clk);
    ui_rst = 1'b0;
    repeat (2) @(posedge clk);
    rst = 1'b0;
    repeat (20) @(posedge clk);

    // 1. ping
    send_byte(8'h04);
    expect_reply(1, "P", 8'h00, 8'h00, "ping");

    // 2. keyboard
    send_byte(8'h01);  send_byte(8'h1E);           // 'a' down
    send_byte(8'h01);  send_byte(8'h9E);           // 'a' up
    send_byte(8'h01);  send_byte(8'h1C);           // Enter down
    repeat (50) @(posedge clk);
    if (keys_n != 3 || keys[0] !== 8'h1E || keys[1] !== 8'h9E || keys[2] !== 8'h1C) begin
      $display("  FAIL: keyboard: got %0d bytes", keys_n);
      fails++;
    end else $display("  keyboard: ok");

    // 3. upload
    sum = 16'd0;
    for (int i = 0; i < SECTORS * 512; i++) begin
      img[i] = 8'($urandom);
      sum    = sum + 16'(img[i]);
    end
    send_byte(8'h02);
    send_byte(8'(SECTORS));  send_byte(8'h00);  send_byte(8'h00);
    for (int i = 0; i < SECTORS * 512; i++) begin
      send_byte(img[i]);
      if (i == 100 && !pc_hold) begin
        $display("  FAIL: PC not held in reset during the upload");
        fails++;
      end
    end
    expect_reply(3, "D", sum[7:0], sum[15:8], "upload reply and sum");
    repeat (5) @(posedge clk);
    if (!disk_ready || pc_hold || load_error) begin
      $display("  FAIL: after upload: ready %b hold %b error %b", disk_ready, pc_hold, load_error);
      fails++;
    end

    // 4. read every sector back through disk_ddr3
    begin : readback
      int bad;
      logic [7:0] d;
      bad = 0;
      for (int s = 0; s < SECTORS; s++) begin
        disk_cmd_run(s, 2'd1);
        for (int i = 0; i < 512; i++) begin
          buf_read(i, d);
          if (d !== img[s * 512 + i]) begin
            if (bad < 5) $display("  FAIL: sector %0d byte %0d is %02h, expected %02h", s, i, d, img[s * 512 + i]);
            bad++;
          end
        end
      end
      fails += bad;
      if (bad == 0) $display("  sector read-back: ok");
    end

    // 5. the PC writes sector 2, then reads it back
    begin : sector_write
      int bad;
      logic [7:0] d;
      bad = 0;
      for (int i = 0; i < 512; i++) begin
        img[2 * 512 + i] = 8'(i * 7 + 3);
        buf_write(i, img[2 * 512 + i]);
      end
      disk_cmd_run(2, 2'd2);
      for (int i = 0; i < 512; i++) buf_write(i, 8'h00);   // wipe the window
      disk_cmd_run(1, 2'd1);                       // read another sector in between
      disk_cmd_run(2, 2'd1);
      for (int i = 0; i < 512; i++) begin
        buf_read(i, d);
        if (d !== img[2 * 512 + i]) bad++;
      end
      fails += bad;
      if (bad == 0) $display("  sector write: ok");
      else          $display("  FAIL: sector write: %0d bytes wrong", bad);
    end

    // 6. a bad upload, and the reset command
    send_byte(8'h02);  send_byte(8'h00);  send_byte(8'h00);  send_byte(8'h00);
    expect_reply(3, "E", 8'h00, 8'h00, "zero-length upload refused");
    if (!disk_ready) begin
      $display("  FAIL: a refused upload dropped the old image");
      fails++;
    end
    saw_hold = 1'b0;
    send_byte(8'h03);
    repeat (40) @(posedge clk);
    if (!saw_hold) begin
      $display("  FAIL: reset command did not hold the PC");
      fails++;
    end else $display("  reset command: ok");

    // 7. batch: write sectors 4-7, zero sectors 4-5, boot
    begin : batch_test
      logic [7:0]  b [0:2047];
      logic [15:0] bsum;
      logic [7:0]  d;
      int          bad;
      bsum = 16'd0;
      for (int i = 0; i < 2048; i++) begin
        b[i] = 8'($urandom) | 8'h01;               // never zero, so the zero fill shows
        bsum = bsum + 16'(b[i]);
      end
      send_byte(8'h05);
      send_byte(8'h04); send_byte(8'h00); send_byte(8'h00);   // start sector 4
      send_byte(8'h04); send_byte(8'h00); send_byte(8'h00);   // 4 sectors
      for (int i = 0; i < 2048; i++) send_byte(b[i]);
      expect_reply(3, "D", bsum[7:0], bsum[15:8], "batch write 05");
      repeat (50) @(posedge clk);
      if (!pc_hold || disk_ready) begin
        $display("  FAIL: during a batch the PC must stay held and the image not ready (hold %b ready %b)", pc_hold, disk_ready);
        fails++;
      end
      send_byte(8'h06);
      send_byte(8'h04); send_byte(8'h00); send_byte(8'h00);   // start sector 4
      send_byte(8'h02); send_byte(8'h00); send_byte(8'h00);   // 2 sectors
      expect_reply(3, "D", 8'h00, 8'h00, "batch zero fill 06");
      send_byte(8'h07);
      expect_reply(1, "K", 8'h00, 8'h00, "batch end 07");
      repeat (50) @(posedge clk);
      if (pc_hold || !disk_ready || load_error) begin
        $display("  FAIL: after 07: hold %b ready %b error %b", pc_hold, disk_ready, load_error);
        fails++;
      end
      bad = 0;
      for (int s = 4; s < 8; s++) begin
        disk_cmd_run(s, 2'd1);
        for (int i = 0; i < 512; i++) begin
          buf_read(i, d);
          if (d !== ((s < 6) ? 8'h00 : b[(s - 4) * 512 + i])) bad++;
        end
      end
      fails += bad;
      if (bad == 0) $display("  batch contents: ok");
      else          $display("  FAIL: batch contents: %0d bytes wrong", bad);

      // 8. a step past the end spoils the batch
      send_byte(8'h06);
      send_byte(8'hFE); send_byte(8'hFF); send_byte(8'h01);   // start sector 131070
      send_byte(8'h05); send_byte(8'h00); send_byte(8'h00);   // 5 sectors: past the end
      expect_reply(3, "E", 8'h00, 8'h00, "out-of-range fill refused");
      send_byte(8'h07);
      expect_reply(1, "K", 8'h00, 8'h00, "batch end after an error");
      repeat (50) @(posedge clk);
      if (disk_ready || !load_error) begin
        $display("  FAIL: a spoiled batch must leave the image not ready (ready %b error %b)", disk_ready, load_error);
        fails++;
      end else $display("  spoiled batch: ok");
    end


    ram_stop = 1'b1;
    repeat (2000) @(posedge clk);
    $display("  RAM port: %0d line transfers checked alongside", ram_ops);
    if (bad_addr != 0) begin
      $display("  FAIL: %0d DDR3 commands not on a burst boundary", bad_addr);
      fails++;
    end
    if (fails == 0) $display("ALL PASSED");
    else            $display("%0d FAILED", fails);
    $finish;
  end

endmodule
