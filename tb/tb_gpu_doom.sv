`timescale 1ns/1ps
module tb_gpu_doom;                                // replays tb/vectors/gpu_doom.vec (tools/gpu_doom_vectors.py) on gpu.sv
  // Plusargs: VEC=<absolute path to gpu_doom.vec> (required), STALL=<percent of clocks the CPU holds bank A, default 30>,
  // LAT=<largest memory latency in clocks, default 5>.
  // PC memory is a 1 MB array starting as pm(i) (as in the vector script); the GPU's memory port gets each
  // transfer done after a random 1..LAT clocks, like ram_cache with hits and misses. Checks: memory region
  // hashes, bank checksums, the front bank, and no bank A write while the CPU holds the port.

  logic        clk = 1'b0;
  logic        rst, io_sel, rd_done, wr_done, scan_vblank, gpu_on, front_b, a_stall, a_we;
  logic [3:0]  port;
  logic [7:0]  wdata, io_rdata, a_data, b_scan_pix;
  logic [15:0] a_addr, scan_addr;
  logic [19:0] m_addr;
  logic        m_rd, m_wr, m_ready;
  logic [7:0]  m_wdata, m_rdata;

  always #20 clk = ~clk;                           // 25 MHz

  gpu dut (
    .clk         (clk),
    .rst         (rst),
    .io_sel      (io_sel),
    .port        (port),
    .rd_done     (rd_done),
    .wr_done     (wr_done),
    .wdata       (wdata),
    .io_rdata    (io_rdata),
    .scan_vblank (scan_vblank),
    .gpu_on      (gpu_on),
    .front_b     (front_b),
    .a_stall     (a_stall),
    .a_we        (a_we),
    .a_addr      (a_addr),
    .a_data      (a_data),
    .scan_addr   (scan_addr),
    .b_scan_pix  (b_scan_pix),
    .m_addr      (m_addr),
    .m_rd        (m_rd),
    .m_wr        (m_wr),
    .m_wdata     (m_wdata),
    .m_rdata     (m_rdata),
    .m_ready     (m_ready)
  );

  // ---------------------------------------------------------------- the world around the GPU
  logic [7:0] bank_a [0:65535];
  logic [7:0] pcmem  [0:1048575];
  int         stall_pct, lat_max, a_conflicts, vcount, wait_left, xfers;
  logic       in_xfer;

  always @(posedge clk) begin
    a_stall     <= ($urandom_range(99) < stall_pct);
    vcount      <= (vcount == 2999) ? 0 : vcount + 1;
    scan_vblank <= (vcount >= 2500);
    if (a_we) begin
      if (a_stall) a_conflicts++;
      bank_a[a_addr] <= a_data;
    end
  end

  // memory port: a transfer completes (m_ready for one clock) 1..lat_max clocks after its strobe appears
  assign m_ready = in_xfer && (wait_left == 0) && (m_rd || m_wr);
  assign m_rdata = pcmem[m_addr];
  always @(posedge clk) begin
    if (rst) begin
      in_xfer <= 1'b0;
    end else if (!in_xfer) begin
      if (m_rd || m_wr) begin
        in_xfer   <= 1'b1;
        wait_left <= $urandom_range(lat_max - 1);
      end
    end else if (m_ready) begin
      if (m_wr) pcmem[m_addr] <= m_wdata;
      in_xfer <= 1'b0;
      xfers++;
    end else begin
      wait_left <= wait_left - 1;
    end
  end

  // ---------------------------------------------------------------- CPU-style I/O
  task automatic io_write(input logic [3:0] p, input logic [7:0] v);
    @(negedge clk);  io_sel = 1'b1;  port = p;  wdata = v;  wr_done = 1'b1;
    @(negedge clk);  io_sel = 1'b0;  wr_done = 1'b0;
    if ($urandom_range(3) == 0) @(negedge clk);
  endtask

  task automatic io_read(input logic [3:0] p, output logic [7:0] v);
    @(negedge clk);  io_sel = 1'b1;  port = p;  rd_done = 1'b1;
    #1 v = io_rdata;
    @(negedge clk);  io_sel = 1'b0;  rd_done = 1'b0;
  endtask

  function automatic logic [31:0] sum_a();
    logic [31:0] s;
    s = 32'd0;
    for (int i = 0; i < 64000; i++) s += 32'(bank_a[i]) * 32'(i + 1);
    return s;
  endfunction

  task automatic sum_b(output logic [31:0] s);
    s = 32'd0;
    @(negedge clk);  scan_addr = 16'd0;
    for (int i = 0; i < 64000; i++) begin
      @(negedge clk);
      scan_addr = 16'(i + 1);
      s += 32'(b_scan_pix) * 32'(i + 1);
    end
  endtask

  function automatic logic [31:0] mem_hash(input int start, input int n);
    logic [31:0] s;
    s = 32'd0;
    for (int i = 0; i < n; i++) s += 32'(pcmem[(start + i) & 20'hFFFFF]) * 32'(i + 1);
    return s;
  endfunction

  // ---------------------------------------------------------------- the vectors
  string       vec;
  int          fd, op, n, a0, a1, a2, fails, checks, ops, tries;
  logic [7:0]  v;
  logic [31:0] want_a, want_b, got_a, got_b, want_h, got_h;
  int          want_front, want_tris;

  initial begin
    rst = 1'b1;  io_sel = 1'b0;  rd_done = 1'b0;  wr_done = 1'b0;  port = 4'h0;  wdata = 8'h00;
    scan_addr = 16'd0;  scan_vblank = 1'b0;  vcount = 0;  a_conflicts = 0;  xfers = 0;
    fails = 0;  checks = 0;  ops = 0;
    if (!$value$plusargs("STALL=%d", stall_pct)) stall_pct = 30;
    if (!$value$plusargs("LAT=%d", lat_max)) lat_max = 5;
    if (lat_max < 1) lat_max = 1;
    if (!$value$plusargs("DOOMVEC=%s", vec)) vec = "/home/user/ECE385/final_project2/pcxt/tb/vectors/gpu_doom.vec";   // own name: sim_1 passes VEC=gpu.vec to every bench
    fd = $fopen(vec, "r");
    if (fd == 0) begin
      $display("cannot open %s", vec);
      $finish;
    end
    for (int i = 0; i < 65536; i++) bank_a[i] = 8'h00;
    for (int i = 0; i < 1048576; i++) pcmem[i] = 8'((i * 151) ^ (i >> 7) ^ (i >> 13));
    repeat (4) @(posedge clk);
    rst = 1'b0;

    forever begin
      n = $fscanf(fd, "%d", op);
      if (n != 1 || op == 9) break;
      ops++;
      case (op)
        1: begin
          n = $fscanf(fd, "%d %d", a0, a1);
          io_write(a0[3:0], a1[7:0]);
        end
        5, 2: begin
          tries = 0;
          do begin
            io_read(4'h2, v);
            tries++;
          end while (((op == 5) ? !v[5] : v[0]) && tries < 5_000_000);
          if (tries >= 5_000_000) begin
            $display("  FAIL op %0d: status %02h never became ready", ops, v);
            fails++;
          end
        end
        3: begin
          n = $fscanf(fd, "%d %h %h %d", want_front, want_a, want_b, want_tris);
          checks++;
          io_read(4'h2, v);
          if (v[4] !== want_front[0]) begin
            fails++;  $display("  FAIL check %0d: front bank %0d, expected %0d", checks, v[4], want_front);
          end
          got_a = sum_a();
          if (got_a !== want_a) begin
            fails++;  $display("  FAIL check %0d: bank A checksum %08h, expected %08h", checks, got_a, want_a);
          end
          sum_b(got_b);
          if (got_b !== want_b) begin
            fails++;  $display("  FAIL check %0d: bank B checksum %08h, expected %08h", checks, got_b, want_b);
          end
        end
        7: begin
          n = $fscanf(fd, "%d %d %d", a0, a1, want_h);
          checks++;
          got_h = mem_hash(a0, a1);
          if (got_h !== want_h) begin
            fails++;  $display("  FAIL check %0d: memory %05h+%0d hash %0d, expected %0d", checks, a0, a1, got_h, want_h);
          end
        end
        6: begin
          n = $fscanf(fd, "%d %d", a0, a1);
          io_read(a0[3:0], v);
          if (v !== a1[7:0]) begin
            fails++;  $display("  FAIL op %0d: port 2C%0hh read %02h, expected %02h", ops, a0[3:0], v, a1[7:0]);
          end
        end
        default: begin
          $display("  bad vector op %0d", op);
          fails++;
        end
      endcase
    end
    $fclose(fd);

    if (a_conflicts != 0) begin
      fails++;  $display("  FAIL: %0d bank A writes while the CPU held the port", a_conflicts);
    end
    $display("gpu_doom: %0d operations, %0d checks, %0d memory transfers", ops, checks, xfers);
    if (fails == 0 && checks > 0) $display("ALL PASSED");
    else                          $display("%0d FAILED", fails);
    $finish;
  end

endmodule
