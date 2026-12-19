`timescale 1ns/1ps
module tb_gpu;                                     // replays tb/vectors/gpu.vec (from tools/gpu_model.py) on gpu.sv through its I/O ports
  // Plusargs: VEC=<absolute path to gpu.vec> (required), STALL=<percent of clocks the CPU holds bank A, default 30>.
  // Acts like the CPU: byte writes and reads on 2C0h-2CFh, polling the status port. Keeps its own copy of
  // bank A from the a_we port, reads bank B back through the scan-out port, and compares checksums with the
  // model. Also checks: no bank A write while the CPU holds the port, the frame counter advances.

  logic        clk = 1'b0;
  logic        rst, io_sel, rd_done, wr_done, scan_vblank, gpu_on, front_b, a_stall, a_we;
  logic [3:0]  port;
  logic [7:0]  wdata, io_rdata, a_data, b_scan_pix;
  logic [15:0] a_addr, scan_addr;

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
    .m_addr      (),                               // Doom engine memory port: not used here (tb_gpu_doom tests it)
    .m_rd        (),
    .m_wr        (),
    .m_wdata     (),
    .m_rdata     (8'h00),
    .m_ready     (1'b1)
  );

  // ---------------------------------------------------------------- the world around the GPU
  logic [7:0] bank_a [0:65535];                    // bank A as the vga13 framebuffer would hold it
  int         stall_pct, a_conflicts, vcount;

  always @(posedge clk) begin                      // plain always: the test also initialises bank_a
    a_stall     <= ($urandom_range(99) < stall_pct);
    vcount      <= (vcount == 2999) ? 0 : vcount + 1;
    scan_vblank <= (vcount >= 2500);               // a short "frame": 3000 clocks, the last 500 below the picture
    if (a_we) begin
      if (a_stall) a_conflicts++;
      bank_a[a_addr] <= a_data;
    end
  end

  // ---------------------------------------------------------------- CPU-style I/O
  task automatic io_write(input logic [3:0] p, input logic [7:0] v);
    @(negedge clk);  io_sel = 1'b1;  port = p;  wdata = v;  wr_done = 1'b1;
    @(negedge clk);  io_sel = 1'b0;  wr_done = 1'b0;
    if ($urandom_range(3) == 0) @(negedge clk);    // the CPU is slower than this; vary the gaps
  endtask

  task automatic io_read(input logic [3:0] p, output logic [7:0] v);
    @(negedge clk);  io_sel = 1'b1;  port = p;  rd_done = 1'b1;
    #1 v = io_rdata;                               // combinational, sampled before the edge that completes the read
    @(negedge clk);  io_sel = 1'b0;  rd_done = 1'b0;
  endtask

  function automatic logic [31:0] sum_a();
    logic [31:0] s;
    s = 32'd0;
    for (int i = 0; i < 64000; i++) s += 32'(bank_a[i]) * 32'(i + 1);
    return s;
  endfunction

  task automatic sum_b(output logic [31:0] s);     // bank B through the scan-out read port (one clock latency)
    s = 32'd0;
    @(negedge clk);  scan_addr = 16'd0;
    for (int i = 0; i < 64000; i++) begin
      @(negedge clk);
      scan_addr = 16'(i + 1);
      s += 32'(b_scan_pix) * 32'(i + 1);
    end
  endtask

  // ---------------------------------------------------------------- the vectors
  string       vec;
  int          fd, op, n, a0, a1, fails, checks, ops, tries;
  logic [7:0]  v, f0, f1, lo8, hi8;
  logic [31:0] want_a, want_b, got_a, got_b;
  int          want_front, want_tris;

  initial begin
    rst = 1'b1;  io_sel = 1'b0;  rd_done = 1'b0;  wr_done = 1'b0;  port = 4'h0;  wdata = 8'h00;
    scan_addr = 16'd0;  scan_vblank = 1'b0;  vcount = 0;  a_conflicts = 0;
    fails = 0;  checks = 0;  ops = 0;
    if (!$value$plusargs("STALL=%d", stall_pct)) stall_pct = 30;
    if (!$value$plusargs("VEC=%s", vec)) begin
      $display("give -testplusarg VEC=<absolute path>/tb/vectors/gpu.vec");
      $finish;
    end
    fd = $fopen(vec, "r");
    if (fd == 0) begin
      $display("cannot open %s", vec);
      $finish;
    end
    for (int i = 0; i < 65536; i++) bank_a[i] = 8'h00;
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
        5, 2: begin                                // poll the status port like a program would
          tries = 0;
          do begin
            io_read(4'h2, v);
            tries++;
          end while (((op == 5) ? !v[5] : v[0]) && tries < 2_000_000);
          if (tries >= 2_000_000) begin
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
          io_read(4'h6, lo8);                      // low byte first: it holds the high byte for port 7
          io_read(4'h7, hi8);
          if ({hi8, lo8} !== 16'(want_tris)) begin
            fails++;  $display("  FAIL check %0d: triangle counter %0d, expected %0d", checks, {hi8, lo8}, want_tris);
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

    io_read(4'h3, f0);                             // the frame counter must move
    repeat (7000) @(negedge clk);
    io_read(4'h3, f1);
    if (f1 === f0) begin
      fails++;  $display("  FAIL: frame counter stuck at %0d", f0);
    end
    if (a_conflicts != 0) begin
      fails++;  $display("  FAIL: %0d bank A writes while the CPU held the port", a_conflicts);
    end
    $display("gpu: %0d operations, %0d checks, CPU holds bank A %0d%% of clocks", ops, checks, stall_pct);
    if (fails == 0 && checks > 0) $display("ALL PASSED");
    else                          $display("%0d FAILED", fails);
    $finish;
  end

endmodule
