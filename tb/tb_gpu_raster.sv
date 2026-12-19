`timescale 1ns/1ps
module tb_gpu_raster;                              // replays tb/vectors/gpu_raster.vec (from tools/gpu_model.py) on gpu_raster
  // Plusargs: VEC=<absolute path to gpu_raster.vec> (required), STALL=<percent of clocks with stall high, default 25>.
  // Keeps its own framebuffer from the write port and compares its checksum with the model's after every command.
  // Also checks that no pixel is written outside the screen and that busy drops within a sane time.
  // The texture memory here starts with the model's tex_pattern(i) and answers tex_addr one clock later (when tex_re).

  logic               clk = 1'b0;
  logic               rst;
  logic               start, op_tri, cull, stall, busy, fb_we, gouraud, dither, textured, transp, tex_re;
  logic [7:0]         s0, s1, s2, u0, v0, u1, v1, u2, v2, tex_q;
  logic [14:0]        tex_addr;
  logic signed [11:0] x0, y0, x1, y1, x2, y2;
  logic [7:0]         color, fb_data;
  logic [15:0]        fb_addr;

  always #20 clk = ~clk;                           // 25 MHz

  gpu_raster dut (
    .clk     (clk),
    .rst     (rst),
    .start   (start),
    .op_tri  (op_tri),
    .x0      (x0),
    .y0      (y0),
    .x1      (x1),
    .y1      (y1),
    .x2      (x2),
    .y2      (y2),
    .color   (color),
    .cull    (cull),
    .gouraud (gouraud),
    .dither  (dither),
    .s0      (s0),
    .s1      (s1),
    .s2      (s2),
    .textured(textured),
    .transp  (transp),
    .u0      (u0),
    .v0      (v0),
    .u1      (u1),
    .v1      (v1),
    .u2      (u2),
    .v2      (v2),
    .tex_addr(tex_addr),
    .tex_re  (tex_re),
    .tex_q   (tex_q),
    .stall   (stall),
    .busy    (busy),
    .fb_we   (fb_we),
    .fb_addr (fb_addr),
    .fb_data (fb_data)
  );

  logic [7:0] fb [0:63999];                        // what the GPU has written
  logic [7:0] tmem [0:32767];                      // texture memory

  always @(posedge clk) if (tex_re) tex_q <= tmem[tex_addr];
  int         bad_addr;
  longint     clocks, writes;
  int         stall_pct;

  always @(posedge clk) begin                      // plain always: the test also writes fb (clears it at the start)
    stall <= ($urandom_range(99) < stall_pct);
    if (fb_we) begin
      if (fb_addr > 16'd63999) bad_addr++;
      else                     fb[fb_addr] <= fb_data;
      writes++;
    end
    clocks++;
  end

  function automatic logic [31:0] fb_sum();
    logic [31:0] s;
    s = 32'd0;
    for (int i = 0; i < 64000; i++) s += 32'(fb[i]) * 32'(i + 1);
    return s;
  endfunction

  string       vec;
  int          fd, op, n, fails, checks, cmds, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, timeout;
  int          a12, a13, a14, a15, a16, a17, a18, t;
  logic [31:0] want, got;

  initial begin
    rst = 1'b1;  start = 1'b0;  op_tri = 1'b0;  cull = 1'b0;  gouraud = 1'b0;  dither = 1'b0;
    textured = 1'b0;  transp = 1'b0;
    s0 = '0;  s1 = '0;  s2 = '0;  u0 = '0;  v0 = '0;  u1 = '0;  v1 = '0;  u2 = '0;  v2 = '0;
    x0 = '0;  y0 = '0;  x1 = '0;  y1 = '0;  x2 = '0;  y2 = '0;  color = '0;
    fails = 0;  checks = 0;  cmds = 0;  bad_addr = 0;  clocks = 0;  writes = 0;
    if (!$value$plusargs("STALL=%d", stall_pct)) stall_pct = 25;
    if (!$value$plusargs("VEC=%s", vec)) begin
      $display("give -testplusarg VEC=<absolute path>/tb/vectors/gpu_raster.vec");
      $finish;
    end
    fd = $fopen(vec, "r");
    if (fd == 0) begin
      $display("cannot open %s", vec);
      $finish;
    end
    for (int i = 0; i < 64000; i++) fb[i] = 8'h00;
    for (int i = 0; i < 32768; i++) begin          // tools/gpu_model.py tex_pattern
      t = ((i * 37) ^ (i >> 7)) & 255;
      tmem[i] = ((t & 7) == 0) ? 8'h00 : t[7:0];
    end
    repeat (4) @(posedge clk);
    rst = 1'b0;
    @(posedge clk);

    forever begin
      n = $fscanf(fd, "%d", op);
      if (n != 1 || op == 9) break;
      if (op == 2) begin                           // compare the framebuffer
        n = $fscanf(fd, "%h", want);
        got = fb_sum();
        checks++;
        if (got !== want) begin
          fails++;
          if (fails <= 10) $display("  FAIL after command %0d: checksum %08h, expected %08h", cmds, got, want);
        end
        continue;
      end
      if (op == 0) begin
        n = $fscanf(fd, "%d", a0);
        op_tri = 1'b0;  gouraud = 1'b0;  textured = 1'b0;  color = a0[7:0];
      end else if (op == 1) begin
        n = $fscanf(fd, "%d %d %d %d %d %d %d %d", a0, a1, a2, a3, a4, a5, a6, a7);
        op_tri = 1'b1;  gouraud = 1'b0;  textured = 1'b0;
        x0 = a0[11:0];  y0 = a1[11:0];  x1 = a2[11:0];  y1 = a3[11:0];  x2 = a4[11:0];  y2 = a5[11:0];
        color = a6[7:0];  cull = a7[0];
      end else if (op == 4) begin                  // textured triangle
        n = $fscanf(fd, "%d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d",
                    a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15, a16, a17, a18);
        op_tri = 1'b1;  textured = 1'b1;  color = 8'd0;
        x0 = a0[11:0];  y0 = a1[11:0];  x1 = a2[11:0];  y1 = a3[11:0];  x2 = a4[11:0];  y2 = a5[11:0];
        cull = a6[0];  dither = a7[0];  gouraud = a8[0];  transp = a9[0];
        u0 = a10[7:0];  v0 = a11[7:0];  u1 = a12[7:0];  v1 = a13[7:0];  u2 = a14[7:0];  v2 = a15[7:0];
        s0 = a16[7:0];  s1 = a17[7:0];  s2 = a18[7:0];
      end else begin                               // 3: Gouraud triangle
        n = $fscanf(fd, "%d %d %d %d %d %d %d %d %d %d %d %d", a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11);
        op_tri = 1'b1;  gouraud = 1'b1;  textured = 1'b0;
        x0 = a0[11:0];  y0 = a1[11:0];  x1 = a2[11:0];  y1 = a3[11:0];  x2 = a4[11:0];  y2 = a5[11:0];
        color = a6[7:0];  cull = a7[0];  dither = a8[0];  s0 = a9[7:0];  s1 = a10[7:0];  s2 = a11[7:0];
      end
      cmds++;
      @(negedge clk);  start = 1'b1;               // one clock of start, away from the sampling edge
      @(negedge clk);  start = 1'b0;
      timeout = 0;
      while (busy) begin                           // a full-screen triangle needs about 64,160 clocks; allow for stall
        @(negedge clk);
        timeout = timeout + 1;
        if (timeout > 1_000_000) begin
          $display("  FAIL command %0d: still busy after 1,000,000 clocks", cmds);
          fails++;
          break;
        end
      end
      @(negedge clk);                              // (busy covers the output stage: every write has landed)
    end
    $fclose(fd);

    if (bad_addr != 0) begin
      $display("  FAIL: %0d writes outside the 320x200 framebuffer", bad_addr);
      fails++;
    end
    $display("gpu_raster: %0d commands, %0d checks, %0d pixel writes, %0d clocks (stall %0d%%)",
             cmds, checks, writes, clocks, stall_pct);
    if (fails == 0 && checks > 0) $display("ALL PASSED");
    else                          $display("%0d FAILED", fails);
    $finish;
  end

endmodule
