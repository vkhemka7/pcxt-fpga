`timescale 1ns / 1ps

module tb_rc3d;                                    // 3D engine + 3D scan-out, checked against the Python model (tools/rc3d)
  // 1. ports read back their reset values; a map cell written through 2A9h-2ABh reads back
  // 2. for 3 camera views: after a commit the engine renders the frame, the status port shows it finishing,
  //    every column the engine wrote equals the model's, and after the buffer swap every picture pixel
  //    (palette index and final RGB, with a HUD + crosshair in the framebuffer on top) equals the model's frame
  // 3. 3D view off: the picture is just the framebuffer
  // Writes rc3d_view0.ppm .. rc3d_view2.ppm (320x200) in the simulation folder.
  // Golden files: run tools/rc3d/gen_golden.py, point +RC3D_DIR= at the folder with rc3d_*.hex (default below).
  // Takes about 11 frames of 25 MHz time (~180 ms simulated): use "run all".

  logic clk = 1'b0;
  always #20 clk = ~clk;                           // 25 MHz

  logic        rst;
  logic        io_sel, rd_done, wr_done;
  logic [3:0]  port;
  logic [7:0]  wdata, io_rdata;
  logic        rc_on;
  logic [7:0]  ceil_c, floor_c;
  logic [8:0]  col_x;
  logic [45:0] col_data;
  logic [14:0] tex_addr;
  logic [5:0]  tex_data;

  // ---------------------------------------------------------------- 640x480 timing like vga_controller
  logic [9:0] x, y;
  logic       hs, vs, de;
  always @(posedge clk) begin
    if (rst) begin x <= 0; y <= 0; end
    else if (x == 799) begin x <= 0; y <= (y == 524) ? 10'd0 : y + 10'd1; end
    else x <= x + 10'd1;
  end
  assign hs = !(x >= 656 && x < 752);
  assign vs = !(y >= 490 && y < 492);
  assign de = (x < 640) && (y < 480);

  rc3d dut (
    .clk (clk), .rst (rst), .io_sel (io_sel), .port (port), .rd_done (rd_done), .wr_done (wr_done),
    .wdata (wdata), .io_rdata (io_rdata), .vs (vs), .rc_on (rc_on), .ceil_c (ceil_c), .floor_c (floor_c),
    .col_x (col_x), .col_data (col_data), .tex_addr (tex_addr), .tex_data (tex_data)
  );

  logic [15:0] scan_addr;
  logic [7:0]  scan_pix, pal_idx;
  logic [17:0] pal_rgb;
  logic [7:0]  red, green, blue;
  logic        hs_o, vs_o, de_o;

  vga13_scanout #(.RC3D(1'b1)) scan (
    .clk (clk), .rst (rst), .draw_x (x), .draw_y (y), .hs_in (hs), .vs_in (vs), .de_in (de),
    .scan_addr (scan_addr), .scan_pix (scan_pix), .pal_idx (pal_idx), .pal_rgb (pal_rgb),
    .rc_on (rc_on), .ceil_c (ceil_c), .floor_c (floor_c),
    .col_x (col_x), .col_data (col_data), .tex_addr (tex_addr), .tex_data (tex_data),
    .red (red), .green (green), .blue (blue), .hs_out (hs_o), .vs_out (vs_o), .de_out (de_o)
  );

  // ---------------------------------------------------------------- stand-ins for the vga13 framebuffer and palette
  logic [7:0]  m_fb  [0:63999];
  logic [17:0] m_pal [0:255];
  always @(posedge clk) scan_pix <= (scan_addr < 16'd64000) ? m_fb[scan_addr] : 8'd0;
  always @(posedge clk) pal_rgb  <= m_pal[pal_idx];

  function automatic logic [7:0] overlay(input int px, input int py);   // same as tools/rc3d/gen_golden.py
    if (py >= 184) return 8'(40 + (px >> 4));
    if ((px == 160 && py >= 96 && py <= 104) || (py == 100 && px >= 156 && px <= 164)) return 8'd15;
    return 8'd0;
  endfunction

  function automatic logic [7:0] w8(input logic [5:0] c);
    w8 = {c, c[5:4]};
  endfunction

  // ---------------------------------------------------------------- golden data
  localparam int NV = 3;
  logic [47:0] g_cols   [0:NV*320-1];
  logic [7:0]  g_frames [0:NV*64000-1];
  int unsigned v_px [NV] = '{(16 << 8) + 128, (8 << 8) + 50, (3 << 8) + 128};   // same as gen_golden.py VIEWS
  int unsigned v_py [NV] = '{(9 << 8) + 200, (12 << 8) + 128, (2 << 8) + 128};
  int unsigned v_ang[NV] = '{0, 256, 128};

  // ---------------------------------------------------------------- CPU side
  int fails;

  task automatic io_wr(input logic [3:0] p, input logic [7:0] d);
    @(negedge clk);
    io_sel = 1'b1; port = p; wdata = d; wr_done = 1'b1;
    @(negedge clk);
    io_sel = 1'b0; wr_done = 1'b0;
  endtask

  task automatic io_rd(input logic [3:0] p, output logic [7:0] d);
    @(negedge clk);
    io_sel = 1'b1; port = p; rd_done = 1'b1;
    #1 d = io_rdata;
    @(negedge clk);
    io_sel = 1'b0; rd_done = 1'b0;
  endtask

  task automatic io_chk(input logic [3:0] p, input logic [7:0] want, input string what);
    logic [7:0] d;
    io_rd(p, d);
    if (d !== want) begin
      $display("  FAIL: %s: port 2A%h read %02h, expected %02h", what, p, d, want);
      fails++;
    end
  endtask

  realtime t_frame;
  task automatic vs_fall;                          // wait for the start of vertical sync (the engine sees it one clock later)
    @(negedge vs);
    t_frame = $realtime;
    repeat (2) @(negedge clk);
  endtask

  // ---------------------------------------------------------------- frame check
  logic [9:0] xd [5], yd [5];                      // position delayed like the pipeline
  always @(posedge clk) begin
    for (int i = 4; i > 0; i--) begin xd[i] <= xd[i-1]; yd[i] <= yd[i-1]; end
    xd[0] <= x;  yd[0] <= y;
  end

  bit         checking, rc_expect;
  int         view, checked, frame_fails;
  logic [23:0] img [0:63999];                      // what came out, for the PPM

  function automatic logic [7:0] want_idx(input int sx, input int sy);
    logic [7:0] o;
    o = m_fb[sy * 320 + sx];
    if (!rc_expect) return o;
    return g_frames[view * 64000 + sy * 320 + sx];   // the model's frame already has the overlay on top
  endfunction

  always @(negedge clk) begin
    if (checking) begin
      // palette index: 3 clocks after the position
      if (yd[2] >= 40 && yd[2] < 440 && xd[2] < 640) begin
        int sx, sy;
        logic [7:0] w;
        sx = xd[2] >> 1;  sy = (yd[2] - 40) >> 1;
        w  = want_idx(sx, sy);
        checked++;
        if (pal_idx !== w) begin
          frame_fails++;
          if (frame_fails <= 8)
            $display("  FAIL: view %0d pixel (%0d,%0d): palette index %02h, expected %02h", view, sx, sy, pal_idx, w);
        end
      end
      // colour: 5 clocks after the position
      if (de_o && yd[4] >= 40 && yd[4] < 440) begin
        int sx, sy;
        logic [17:0] c;
        sx = xd[4] >> 1;  sy = (yd[4] - 40) >> 1;
        c  = m_pal[want_idx(sx, sy)];
        if ({red, green, blue} !== {w8(c[17:12]), w8(c[11:6]), w8(c[5:0])}) begin
          frame_fails++;
          if (frame_fails <= 8)
            $display("  FAIL: view %0d pixel (%0d,%0d): colour %06h, expected %06h", view, sx, sy,
                     {red, green, blue}, {w8(c[17:12]), w8(c[11:6]), w8(c[5:0])});
        end
        if (!xd[4][0] && !yd[4][0]) img[sy * 320 + sx] = {red, green, blue};
      end
    end
  end

  task automatic check_frame(input int v, input bit rc);   // checks the next whole frame
    view = v;  rc_expect = rc;  frame_fails = 0;  checked = 0;
    wait (y == 10'd0 && x == 10'd0);
    @(negedge clk);
    checking = 1'b1;
    wait (y == 10'd441);
    @(negedge clk);
    checking = 1'b0;
    if (checked != 640 * 400) begin
      $display("  FAIL: view %0d: checked %0d pixels, expected %0d", v, checked, 640 * 400);
      fails++;
    end
    if (frame_fails) begin
      $display("  FAIL: view %0d: %0d pixel mismatches", v, frame_fails);
      fails += frame_fails;
    end else
      $display("  view %0d (rc %0d): all %0d pixels match", v, rc, checked);
  endtask

  task automatic write_ppm(input string name);
    int f;
    f = $fopen(name, "w");
    $fwrite(f, "P3\n320 200\n255\n");
    for (int i = 0; i < 64000; i++)
      $fwrite(f, "%0d %0d %0d\n", img[i][23:16], img[i][15:8], img[i][7:0]);
    $fclose(f);
    $display("  wrote %s", name);
  endtask

  // ---------------------------------------------------------------- the test
  string dir;
  logic [7:0] st, st2;

  initial begin
    if (!$value$plusargs("RC3D_DIR=%s", dir)) dir = "/home/user/ECE385/final_project2/pcxt/tb/";
    $readmemh($sformatf("%src3d_cols.hex", dir),   g_cols);   // $sformatf: xsim garbles {string, "literal"} here
    $readmemh($sformatf("%src3d_frames.hex", dir), g_frames);
    $readmemh($sformatf("%src3d_pal.hex", dir),    m_pal);
    if (g_frames[NV * 64000 - 1] === 8'hxx || m_pal[255] === 18'hxxxxx) begin
      $display("FAIL: golden files not found in %s (run tools/rc3d/gen_golden.py, set +RC3D_DIR=)", dir);
      $finish;
    end
    for (int sy = 0; sy < 200; sy++)
      for (int sx = 0; sx < 320; sx++)
        m_fb[sy * 320 + sx] = overlay(sx, sy);

    fails = 0;  checking = 1'b0;
    io_sel = 0; rd_done = 0; wr_done = 0; port = 0; wdata = 0;
    rst = 1'b1;
    repeat (10) @(posedge clk);
    @(negedge clk) rst = 1'b0;

    $display("tb_rc3d: ports");
    io_chk(4'h4, 8'd128, "angle low after reset");
    io_chk(4'h6, 8'd0,   "3D view off after reset");
    io_chk(4'h7, 8'd145, "ceiling colour after reset");
    io_chk(4'h8, 8'd74,  "floor colour after reset");
    io_wr(4'h9, 8'd0);  io_wr(4'hA, 8'd0);
    io_chk(4'hB, 8'd3,   "map cell (0,0)");                // the outer wall
    io_wr(4'h9, 8'(9 * 32 + 18));  io_wr(4'hA, 8'((9 * 32 + 18) >> 8));
    io_chk(4'hB, 8'd0,   "map cell (18,9) before the write");
    io_wr(4'hB, 8'd5);                                    // a pillar in the east corridor
    io_chk(4'h9, 8'(9 * 32 + 18 + 1), "map address after the write (+1)");
    io_wr(4'h9, 8'(9 * 32 + 18));
    io_chk(4'hB, 8'd5,   "map cell (18,9) after the write");

    for (int v = 0; v < NV; v++) begin
      $display("tb_rc3d: view %0d: x %04h y %04h angle %0d", v, v_px[v], v_py[v], v_ang[v]);
      io_wr(4'h0, v_px[v][7:0]);   io_wr(4'h1, v_px[v][15:8]);
      io_wr(4'h2, v_py[v][7:0]);   io_wr(4'h3, v_py[v][15:8]);
      io_wr(4'h4, v_ang[v][7:0]);  io_wr(4'h5, v_ang[v][15:8]);
      io_wr(4'h6, 8'd1);
      io_wr(4'hD, 8'd0);                                  // commit
      vs_fall;                                            // the engine starts on this view
      io_rd(4'hC, st);
      if (!st[1]) begin $display("  FAIL: status not busy right after the frame start (%02h)", st); fails++; end
      do io_rd(4'hC, st2); while (st2[1]);
      $display("  engine finished about %0d clocks after the frame start (a frame is 420000)", int'(($realtime - t_frame) / 40.0));
      for (int c = 0; c < 320; c++) begin
        if (dut.colmem[{!dut.front, 9'(c)}] !== g_cols[v * 320 + c][45:0]) begin
          if (fails < 20)
            $display("  FAIL: column %0d: %012h, expected %012h", c, dut.colmem[{!dut.front, 9'(c)}], g_cols[v * 320 + c][45:0]);
          fails++;
        end
      end
      vs_fall;                                            // buffer swap: this view goes on screen
      io_rd(4'hC, st2);
      if (st2[0] == st[0]) begin $display("  FAIL: status frame bit did not flip"); fails++; end
      check_frame(v, 1'b1);
      write_ppm($sformatf("rc3d_view%0d.ppm", v));
    end

    $display("tb_rc3d: 3D view off");
    io_wr(4'h6, 8'd0);
    check_frame(0, 1'b0);

    if (fails == 0) $display("tb_rc3d: ALL PASSED");
    else            $display("tb_rc3d: %0d FAILURES", fails);
    $finish;
  end

endmodule
