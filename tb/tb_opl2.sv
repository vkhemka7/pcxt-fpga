`timescale 1ns/1ps
module tb_opl2;                                    // replays tb/vectors/opl2.vec (from tools/opl2_model.py) on opl2.sv
  // Plusargs: VEC=<absolute path to opl2.vec> (required).
  // Vector lines: "W reg value" = register write through ports 388h/389h (done between samples, while the
  // synthesiser is idle, as the model assumes); "S n hash" = the next n samples, hashed h = h * 31 + sample.
  // Then: the AdLib detection sequence, timer 1 and timer 2 overflow times, a masked timer, and audio_dac's
  // bit stream density for a few levels.

  logic               clk = 1'b0;
  logic               rst, io_sel, port0, rd_done, wr_done, sample_stb, busy;
  logic [7:0]         wdata, io_rdata;
  logic signed [15:0] sample;

  always #20 clk = ~clk;                           // 25 MHz

  opl2 #(.SAMPLE_CLKS(503), .TIMER_CLKS(2000)) dut (
    .clk        (clk),
    .rst        (rst),
    .io_sel     (io_sel),
    .port0      (port0),
    .rd_done    (rd_done),
    .wr_done    (wr_done),
    .wdata      (wdata),
    .io_rdata   (io_rdata),
    .sample     (sample),
    .sample_stb (sample_stb),
    .busy       (busy)
  );

  // ---------------------------------------------------------------- audio_dac on the side
  logic               d_spk, d_full, d_mute, d_out;
  logic signed [15:0] d_fm;
  audio_dac u_dac (
    .clk  (clk),
    .rst  (rst),
    .spk  (d_spk),
    .fm   (d_fm),
    .full (d_full),
    .mute (d_mute),
    .out  (d_out)
  );

  int errors = 0;
  logic [16:0] t_levels [0:4] = '{17'h00000, 17'h02000, 17'h1E000, 17'h17FFF, 17'h08000};
  // audio_dac test levels {spk, fm}: silence, fm +8192, spk with fm -8192, spk with fm +32767 (clamps), fm -32768

  task automatic io_write(input logic p, input logic [7:0] v);
    @(negedge clk);  io_sel = 1'b1;  port0 = p;  wdata = v;  wr_done = 1'b1;
    @(negedge clk);  io_sel = 1'b0;  wr_done = 1'b0;
  endtask

  task automatic io_read(input logic p, output logic [7:0] v);
    @(negedge clk);  io_sel = 1'b1;  port0 = p;  rd_done = 1'b1;
    #1 v = io_rdata;
    @(negedge clk);  io_sel = 1'b0;  rd_done = 1'b0;
  endtask

  task automatic reg_write(input logic [7:0] a, input logic [7:0] v);  // between samples only
    if (busy) begin
      errors++;
      if (errors < 10) $display("ERROR: vector write while the synthesiser is busy (reg %02h)", a);
    end
    io_write(1'b0, a);
    io_write(1'b1, v);
    if (busy) begin
      errors++;
      if (errors < 10) $display("ERROR: vector write ran into the next sample (reg %02h)", a);
    end
  endtask

  task automatic next_sample(output logic signed [15:0] v);
    do @(negedge clk); while (!sample_stb);
    v = sample;
  endtask

  task automatic timer_wait(input int bit_no, output int clocks);  // clocks until a status bit is set
    logic [7:0] st;
    clocks = 0;
    do begin
      io_read(1'b0, st);
      clocks += 2;
    end while (!st[bit_no] && clocks < 200_000);
  endtask

  initial begin
    string      path, line;
    int         fd, a, v, n, nlines, nblocks, nsamples, nwrites, c;
    longint     want;
    logic [31:0] h;
    logic signed [15:0] smp;
    logic [7:0] s1, s2;
    int         ones, t;

    if (!$value$plusargs("OPLVEC=%s", path)) path = "/home/user/ECE385/final_project2/pcxt/tb/vectors/opl2.vec";   // own name: sim_1 passes VEC=gpu.vec to every bench
    fd = $fopen(path, "r");
    if (fd == 0) begin
      $display("ERROR: cannot open %s", path);
      $finish;
    end

    io_sel = 1'b0;  port0 = 1'b0;  rd_done = 1'b0;  wr_done = 1'b0;  wdata = 8'h00;
    d_spk = 1'b0;  d_fm = 16'sd0;  d_full = 1'b1;  d_mute = 1'b0;
    rst = 1'b1;
    repeat (5) @(negedge clk);
    rst = 1'b0;
    do @(negedge clk); while (busy);               // the register clear after reset

    nlines = 0;  nblocks = 0;  nsamples = 0;  nwrites = 0;
    while (!$feof(fd)) begin
      void'($fgets(line, fd));
      if (line.len() < 2 || line[0] == "#") continue;
      nlines++;
      if (line[0] == "W") begin
        void'($sscanf(line, "W %d %d", a, v));
        reg_write(a[7:0], v[7:0]);
        nwrites++;
      end else if (line[0] == "S") begin
        void'($sscanf(line, "S %d %d", n, want));
        h = 32'd0;
        for (int i = 0; i < n; i++) begin
          next_sample(smp);
          h = h * 32'd31 + {16'd0, smp};
        end
        if (h != want[31:0]) begin
          errors++;
          if (errors < 10) $display("ERROR: block %0d (samples %0d-%0d): hash %0d, model %0d",
                                    nblocks, nsamples, nsamples + n - 1, h, want);
        end
        nblocks++;
        nsamples += n;
      end
    end
    $fclose(fd);
    $display("vectors: %0d writes, %0d samples in %0d blocks", nwrites, nsamples, nblocks);

    // ---------------------------------------------------------------- timers
    io_write(1'b0, 8'h04);  io_write(1'b1, 8'h60);  // the usual AdLib detection
    io_write(1'b0, 8'h04);  io_write(1'b1, 8'h80);
    io_read(1'b0, s1);
    io_write(1'b0, 8'h02);  io_write(1'b1, 8'hFF);
    io_write(1'b0, 8'h04);  io_write(1'b1, 8'h21);
    repeat (2100) @(negedge clk);
    io_read(1'b0, s2);
    if ((s1 & 8'hE0) != 8'h00 || (s2 & 8'hE0) != 8'hC0 || s1[4:0] != 5'h06) begin
      errors++;
      $display("ERROR: detection read %02h then %02h (want 06h then E6h/C6h)", s1, s2);
    end else $display("detection: %02h then %02h", s1, s2);

    io_write(1'b0, 8'h04);  io_write(1'b1, 8'h80);  // timer 1: 16 steps of 80 us
    io_write(1'b0, 8'h02);  io_write(1'b1, 8'hF0);
    io_write(1'b0, 8'h04);  io_write(1'b1, 8'h01);
    timer_wait(6, t);
    if (t < 30_000 || t > 32_100) begin
      errors++;
      $display("ERROR: timer 1 preset F0h overflowed after %0d clocks (want 30000-32000)", t);
    end else $display("timer 1: %0d clocks for 16 steps", t);

    io_write(1'b0, 8'h04);  io_write(1'b1, 8'h80);  // timer 2: 2 steps of 320 us
    io_write(1'b0, 8'h03);  io_write(1'b1, 8'hFE);
    io_write(1'b0, 8'h04);  io_write(1'b1, 8'h02);
    timer_wait(5, t);
    if (t < 8_000 || t > 16_100) begin
      errors++;
      $display("ERROR: timer 2 preset FEh overflowed after %0d clocks (want 8000-16000)", t);
    end else $display("timer 2: %0d clocks for 2 steps", t);

    io_write(1'b0, 8'h04);  io_write(1'b1, 8'h80);  // masked timer 1: no flag
    io_write(1'b0, 8'h02);  io_write(1'b1, 8'hFF);
    io_write(1'b0, 8'h04);  io_write(1'b1, 8'h41);
    repeat (10_000) @(negedge clk);
    io_read(1'b0, s1);
    if (s1[7:5] != 3'b000) begin
      errors++;
      $display("ERROR: masked timer 1 set the status: %02h", s1);
    end

    // ---------------------------------------------------------------- audio_dac density
    foreach (t_levels[i]) begin
      d_fm = t_levels[i][15:0];
      d_spk = t_levels[i][16];
      repeat (20) @(negedge clk);
      ones = 0;
      for (c = 0; c < 65536; c++) begin
        @(negedge clk);
        ones += d_out;
      end
      t = t_levels[i][16] ? 16384 : -16384;        // PWM version: the speaker is a +-16384 square
      t = t + int'($signed(t_levels[i][15:0]));
      if (t > 32767) t = 32767;
      if (t < -32768) t = -32768;
      t = ((t + 32768) >> 8) * 256;                // 8-bit PWM: duty = top byte / 256
      if (ones < t - 2 || ones > t + 2) begin
        errors++;
        $display("ERROR: audio_dac fm %0d spk %0d: %0d ones in 65536, want %0d", $signed(t_levels[i][15:0]),
                 t_levels[i][16], ones, t);
      end
    end
    d_mute = 1'b1;
    repeat (20) @(negedge clk);
    ones = 0;
    for (c = 0; c < 1000; c++) begin
      @(negedge clk);
      ones += d_out;
    end
    if (ones != 0) begin
      errors++;
      $display("ERROR: audio_dac muted but sent %0d ones", ones);
    end

    if (errors == 0) $display("PASS: tb_opl2");
    else             $display("FAIL: tb_opl2, %0d errors", errors);
    $finish;
  end

endmodule
