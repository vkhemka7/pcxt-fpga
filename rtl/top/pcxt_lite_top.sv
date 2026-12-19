module pcxt_lite_top (
  input  logic        clk_ref_i,
  input  logic        sys_rst,
  output logic        hdmi_tmds_clk_n,
  output logic        hdmi_tmds_clk_p,
  output logic [2:0]  hdmi_tmds_data_n,
  output logic [2:0]  hdmi_tmds_data_p,
  output logic [7:0]  hex_segA,
  output logic [3:0]  hex_gridA,
  output logic [7:0]  hex_segB,
  output logic [3:0]  hex_gridB,
  input  logic [15:0] SW,
  output logic [15:0] LED
);
  // first bring up build with bios on hdmi

  logic clk_25, clk_125, locked;

  clk_wiz_0 u_clk (
    .clk_in1  (clk_ref_i),
    .reset    (sys_rst),
    .clk_out1 (clk_25),
    .clk_out2 (clk_125),
    .locked   (locked)
  );

  logic [2:0] rst_sync;
  logic       pc_rst;
  always_ff @(posedge clk_25 or posedge sys_rst) begin
    if (sys_rst) rst_sync <= 3'b111;
    else         rst_sync <= {rst_sync[1:0], !locked};
  end
  assign pc_rst = rst_sync[2];

  logic        speaker, dbg_halted, kb_ready;
  logic [7:0]  post_code;
  logic [15:0] dbg_cs, dbg_ip;
  logic [12:0] vram_addr;
  logic [15:0] vram_data;
  logic [7:0]  cga_mode, cga_color;
  logic [13:0] cga_start, cga_cursor;
  logic [6:0]  cga_cursor_start;
  logic [4:0]  cga_cursor_end;
  logic        disk_req;
  logic [1:0]  disk_cmd;
  logic [23:0] disk_lba;
  logic [7:0]  dbuf_rdata;

  xt_system #(
    .RAM_KB        (192),
    .BIOS_FILE     ("glabios.mem"),
    .DISK_ROM_FILE ("disk_rom.mem"),
    .SYS_HZ        (25_000_000)
  ) u_pc (
    .clk              (clk_25),
    .rst              (pc_rst),
    .turbo            (1'b1),
    .kb_host_data     (8'h00),
    .kb_host_valid    (1'b0),
    .kb_host_ready    (kb_ready),
    .speaker          (speaker),
    .ext_sel          (),
    .ext_port         (),
    .ext_wdata        (),
    .ext_rd_done      (),
    .ext_wr_done      (),
    .ext_rdata        (8'hFF),
    .fm_sample            (),
    .post_code        (post_code),
    .dbg_cs           (dbg_cs),
    .dbg_ip           (dbg_ip),
    .dbg_halted       (dbg_halted),
    .vram_clk         (clk_25),
    .vram_addr        (vram_addr),
    .vram_data        (vram_data),
    .cga_mode         (cga_mode),
    .cga_color        (cga_color),
    .cga_start        (cga_start),
    .cga_cursor       (cga_cursor),
    .cga_cursor_start (cga_cursor_start),
    .cga_cursor_end   (cga_cursor_end),
    .disk_req         (disk_req),
    .disk_cmd         (disk_cmd),
    .disk_lba         (disk_lba),
    .disk_done        (1'b0),
    .disk_ready       (1'b0),
    .dbuf_clk         (clk_25),
    .dbuf_addr        (9'd0),
    .dbuf_we          (1'b0),
    .dbuf_wdata       (8'h00),
    .dbuf_rdata       (dbuf_rdata),
    .ram_rst          (1'b0),
    .ram_req          (),
    .ram_wb           (),
    .ram_wb_line      (),
    .ram_wb_hi        (),
    .ram_rd_line      (),
    .ram_rd_hi        (),
    .snap_save_req    (1'b0),
    .snap_load_req    (1'b0),
    .snap_msg_stb     (),
    .snap_msg         (),
    .ram_wline        (),
    .ram_done         (1'b0),
    .ram_rline        (128'd0),
    .vga_mode13       (),
    .vga_scan_addr    (16'd0),
    .vga_scan_pix     (),
    .vga_pal_idx      (8'd0),
    .vga_pal_rgb      (),
    .scan_vblank      (1'b0)
  );

  logic [9:0]  draw_x, draw_y;
  logic        hs, vs, de, hs_o, vs_o, de_o, vga_sync;
  logic [11:0] font_addr;
  logic [7:0]  font_data;
  logic [3:0]  red, green, blue;

  vga_controller u_vga (
    .pixel_clk     (clk_25),
    .reset         (pc_rst),
    .hs            (hs),
    .vs            (vs),
    .active_nblank (de),
    .sync          (vga_sync),
    .drawX         (draw_x),
    .drawY         (draw_y)
  );

  font_rom #(.FILE("font_cp437.mem")) u_font (
    .clk  (clk_25),
    .addr (font_addr),
    .data (font_data)
  );

  cga_scanout u_scan (
    .clk          (clk_25),
    .rst          (pc_rst),
    .draw_x       (draw_x),
    .draw_y       (draw_y),
    .hs_in        (hs),
    .vs_in        (vs),
    .de_in        (de),
    .mode         (cga_mode),
    .color        (cga_color),
    .start_addr   (cga_start),
    .cursor_addr  (cga_cursor),
    .cursor_start (cga_cursor_start),
    .cursor_end   (cga_cursor_end),
    .vram_addr    (vram_addr),
    .vram_data    (vram_data),
    .font_addr    (font_addr),
    .font_data    (font_data),
    .red          (red),
    .green        (green),
    .blue         (blue),
    .hs_out       (hs_o),
    .vs_out       (vs_o),
    .de_out       (de_o)
  );

  hdmi_out u_hdmi (
    .pix_clk     (clk_25),
    .pix_clkx5   (clk_125),
    .rst         (!locked),
    .red         ({red, red}),
    .green       ({green, green}),
    .blue        ({blue, blue}),
    .hsync       (hs_o),
    .vsync       (vs_o),
    .vde         (de_o),
    .tmds_clk_p  (hdmi_tmds_clk_p),
    .tmds_clk_n  (hdmi_tmds_clk_n),
    .tmds_data_p (hdmi_tmds_data_p),
    .tmds_data_n (hdmi_tmds_data_n)
  );

  logic [15:0] hex_a, hex_b;
  assign hex_a = SW[0] ? {post_code, 8'h00} : dbg_cs;
  assign hex_b = SW[0] ? 16'h0000           : dbg_ip;

  hex_driver u_hexa (
    .clk      (clk_25),
    .reset    (pc_rst),
    .in       ('{hex_a[15:12], hex_a[11:8], hex_a[7:4], hex_a[3:0]}),
    .hex_seg  (hex_segA),
    .hex_grid (hex_gridA)
  );

  hex_driver u_hexb (
    .clk      (clk_25),
    .reset    (pc_rst),
    .in       ('{hex_b[15:12], hex_b[11:8], hex_b[7:4], hex_b[3:0]}),
    .hex_seg  (hex_segB),
    .hex_grid (hex_gridB)
  );

  assign LED = {12'd0, speaker, dbg_halted, locked, !pc_rst};

endmodule
