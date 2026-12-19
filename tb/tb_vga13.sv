`timescale 1ns / 1ps

module tb_vga13;                                   // VGA mode 13h card + scan-out, checked pixel by pixel against a model
  // 1. 3C3h mode switch reads back
  // 2. palette written through 3C8h/3C9h reads back through 3C7h/3C9h (auto-increment, read-mode flag, 3C8h read)
  // 3. framebuffer writes read back with the one-clock memory latency
  // 4. a whole 640x480 frame: every pixel inside the 640x400 picture is palette[framebuffer[(y-40)/2*320 + x/2]],
  //    6-bit colour widened to 8 bits; the border is black; syncs come out delayed like the colour

  logic clk = 1'b0;
  always #20 clk = ~clk;                           // 25 MHz

  logic        rst;
  logic [15:0] fb_addr;
  logic        fb_we;
  logic [7:0]  wdata, fb_rdata;
  logic        io_sel;
  logic [3:0]  port;
  logic        rd_done, wr_done;
  logic [7:0]  io_rdata;
  logic        mode13;
  logic [15:0] scan_addr;
  logic [7:0]  scan_pix, pal_idx;
  logic [17:0] pal_rgb;

  vga13 dut (
    .clk (clk), .rst (rst), .fb_addr (fb_addr), .fb_we (fb_we), .wdata (wdata), .fb_rdata (fb_rdata),
    .io_sel (io_sel), .port (port), .rd_done (rd_done), .wr_done (wr_done), .io_rdata (io_rdata),
    .mode13 (mode13), .scan_addr (scan_addr), .scan_pix (scan_pix), .pal_idx (pal_idx), .pal_rgb (pal_rgb),
    .cpu_fb (1'b1), .gpu_we (1'b0), .gpu_addr (16'd0), .gpu_data (8'h00)   // no GPU: the port always follows fb_addr, as before
  );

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

  logic [7:0] red, green, blue;
  logic       hs_o, vs_o, de_o;

  vga13_scanout scan (
    .clk (clk), .rst (rst), .draw_x (x), .draw_y (y), .hs_in (hs), .vs_in (vs), .de_in (de),
    .scan_addr (scan_addr), .scan_pix (scan_pix), .pal_idx (pal_idx), .pal_rgb (pal_rgb),
    .rc_on (1'b0), .ceil_c (8'd0), .floor_c (8'd0), .col_x (), .col_data (46'd0), .tex_addr (), .tex_data (6'd0),
    .red (red), .green (green), .blue (blue), .hs_out (hs_o), .vs_out (vs_o), .de_out (de_o)
  );

  // ---------------------------------------------------------------- CPU side
  int fails;

  task automatic io_wr(input logic [3:0] p, input logic [7:0] d);
    @(negedge clk);
    io_sel = 1'b1; port = p; wdata = d; wr_done = 1'b1;
    @(negedge clk);
    io_sel = 1'b0; wr_done = 1'b0;
  endtask

  task automatic io_rd(input logic [3:0] p, input logic [7:0] want, input string what);
    @(negedge clk);
    io_sel = 1'b1; port = p; rd_done = 1'b1;
    #1;
    if (io_rdata !== want) begin
      $display("  FAIL: %s: port 3C%h read %02h, expected %02h", what, p, io_rdata, want);
      fails++;
    end
    @(negedge clk);
    io_sel = 1'b0; rd_done = 1'b0;
  endtask

  task automatic fb_wr(input int a, input logic [7:0] d);
    @(negedge clk);
    fb_addr = 16'(a); wdata = d; fb_we = 1'b1;
    @(negedge clk);
    fb_we = 1'b0;
  endtask

  task automatic fb_rd(input int a, input logic [7:0] want);
    @(negedge clk);
    fb_addr = 16'(a);
    @(negedge clk);                                // data one clock later
    if (fb_rdata !== want) begin
      $display("  FAIL: framebuffer %04h read %02h, expected %02h", a, fb_rdata, want);
      fails++;
    end
  endtask

  // ---------------------------------------------------------------- model
  logic [7:0]  m_fb  [0:65535];
  logic [17:0] m_pal [0:255];

  function automatic logic [7:0] w8(input logic [5:0] c);
    w8 = {c, c[5:4]};
  endfunction

  // ---------------------------------------------------------------- frame check: delay the position 3 clocks like the colour
  logic [9:0] xd [3], yd [3];
  bit         checking;
  int         checked, border_checked;
  always @(posedge clk) begin
    xd[2] <= xd[1];  xd[1] <= xd[0];  xd[0] <= x;
    yd[2] <= yd[1];  yd[1] <= yd[0];  yd[0] <= y;
  end
  always @(negedge clk) begin
    if (checking && de_o) begin
      logic [9:0] px, py;
      logic [7:0] er, eg, eb;
      px = xd[2];  py = yd[2];
      if (py >= 40 && py < 440) begin
        logic [17:0] c;
        c  = m_pal[m_fb[((py - 40) >> 1) * 320 + (px >> 1)]];
        er = w8(c[17:12]);  eg = w8(c[11:6]);  eb = w8(c[5:0]);
        checked++;
      end else begin
        er = 0;  eg = 0;  eb = 0;
        border_checked++;
      end
      if ({red, green, blue} !== {er, eg, eb}) begin
        if (fails < 10) $display("  FAIL: pixel (%0d,%0d) is %02h%02h%02h, expected %02h%02h%02h", px, py, red, green, blue, er, eg, eb);
        fails++;
      end
    end
  end

  initial begin
    fails = 0;  checked = 0;  border_checked = 0;  checking = 0;
    rst = 1'b1;  fb_addr = 0;  fb_we = 0;  wdata = 0;  io_sel = 0;  port = 0;  rd_done = 0;  wr_done = 0;
    for (int i = 0; i < 256; i++) m_pal[i] = dut.pal[i];   // power-up palette
    repeat (5) @(posedge clk);
    rst = 1'b0;

    // 1. mode switch
    io_rd(4'h3, 8'h00, "mode after reset");
    io_wr(4'h3, 8'h13);
    if (!mode13) begin $display("  FAIL: 3C3h=13h did not switch to mode 13h"); fails++; end
    io_rd(4'h3, 8'h13, "mode after 13h");
    io_wr(4'h3, 8'h01);
    if (mode13) begin $display("  FAIL: 3C3h=01h did not switch back"); fails++; end
    io_wr(4'h3, 8'h13);

    // 2. palette: three random entries in a row from 250 (wraps past 255 to 0), then read back
    io_wr(4'h8, 8'd250);
    for (int k = 0; k < 8; k++) begin
      logic [5:0] r, g, b;
      r = 6'($urandom);  g = 6'($urandom);  b = 6'($urandom);
      io_wr(4'h9, {2'b00, r});  io_wr(4'h9, {2'b00, g});  io_wr(4'h9, {2'b00, b});
      m_pal[8'(250 + k)] = {r, g, b};
    end
    io_rd(4'h8, 8'd2, "write index after 8 entries from 250");
    io_rd(4'h7, 8'h00, "DAC state after a write index");
    io_wr(4'h7, 8'd252);
    io_rd(4'h7, 8'h03, "DAC state after a read index");
    for (int k = 0; k < 6; k++) begin
      logic [17:0] e;
      e = m_pal[8'(252 + k)];
      io_rd(4'h9, {2'b00, e[17:12]}, "palette read R");
      io_rd(4'h9, {2'b00, e[11:6]},  "palette read G");
      io_rd(4'h9, {2'b00, e[5:0]},   "palette read B");
    end
    // a full random palette, the way a game loads one
    io_wr(4'h8, 8'd0);
    for (int i = 0; i < 256; i++) begin
      logic [5:0] r, g, b;
      r = 6'($urandom);  g = 6'($urandom);  b = 6'($urandom);
      io_wr(4'h9, {2'b00, r});  io_wr(4'h9, {2'b00, g});  io_wr(4'h9, {2'b00, b});
      m_pal[i] = {r, g, b};
    end
    io_rd(4'h1, 8'hFF, "unused port");
    if (fails == 0) $display("  ports and palette: ok");

    // 3. framebuffer: fill the picture with a pattern plus random pixels, read some back
    for (int a = 0; a < 65536; a++) begin
      logic [7:0] d;
      d = (a < 64000) ? 8'((a % 320) ^ (a / 320) ^ $urandom_range(0, 3)) : 8'h00;
      m_fb[a] = d;
      dut.fb[a] = d;                               // bulk fill straight into the array
    end
    fb_wr(0, 8'hA5);          m_fb[0] = 8'hA5;
    fb_wr(63999, 8'h5A);      m_fb[63999] = 8'h5A;
    fb_wr(12345, 8'h3C);      m_fb[12345] = 8'h3C;
    fb_rd(0, 8'hA5);
    fb_rd(63999, 8'h5A);
    fb_rd(12345, 8'h3C);
    fb_rd(200, m_fb[200]);
    if (fails == 0) $display("  framebuffer read/write: ok");

    // 4. one whole frame
    wait (x == 0 && y == 0);
    @(negedge clk);
    checking = 1;
    wait (y == 480);
    checking = 0;
    $display("  frame: %0d picture pixels and %0d border pixels checked", checked, border_checked);
    if (checked != 640 * 400) begin $display("  FAIL: expected 256000 picture pixels"); fails++; end

    if (fails == 0) $display("ALL PASSED");
    else            $display("%0d FAILED", fails);
    $finish;
  end

endmodule
