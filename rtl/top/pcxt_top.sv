module pcxt_top (
  input  logic        clk_ref_i,
  input  logic        sys_rst,
  input  logic        sys_clk_p,
  input  logic        sys_clk_n,
  output logic [12:0] ddr3_addr,
  output logic [2:0]  ddr3_ba,
  output logic        ddr3_cas_n,
  output logic        ddr3_ck_n,
  output logic        ddr3_ck_p,
  output logic        ddr3_cke,
  output logic [1:0]  ddr3_dm,
  inout  wire  [15:0] ddr3_dq,
  inout  wire  [1:0]  ddr3_dqs_n,
  inout  wire  [1:0]  ddr3_dqs_p,
  output logic        ddr3_odt,
  output logic        ddr3_ras_n,
  output logic        ddr3_reset_n,
  output logic        ddr3_we_n,
  output logic        sd_sclk,
  output logic        sd_mosi,
  output logic        sd_cs,
  input  logic        sd_miso,
  output logic        hdmi_tmds_clk_n,
  output logic        hdmi_tmds_clk_p,
  output logic [2:0]  hdmi_tmds_data_n,
  output logic [2:0]  hdmi_tmds_data_p,
  input  logic [0:0]  gpio_usb_int_tri_i,
  output logic        gpio_usb_rst_tri_o,
  input  logic        usb_spi_miso,
  output logic        usb_spi_mosi,
  output logic        usb_spi_sclk,
  output logic        usb_spi_ss,
  input  logic        uart_rtl_0_rxd,
  output logic        uart_rtl_0_txd,
  output logic [7:0]  hex_segA,
  output logic [3:0]  hex_gridA,
  output logic [7:0]  hex_segB,
  output logic [3:0]  hex_gridB,
  input  logic [15:0] SW,
  output logic [15:0] LED,
  output logic        ram_init_done,
  output logic        ram_init_error
);
  // pc xt on the urbana board without ddr3

  localparam int SECTORS = 2880;

  logic clk_25, clk_125, clk_200, locked;
  logic clk_100_ibuf, clk_100;

  IBUF u_clk_ibuf (.I(clk_ref_i), .O(clk_100_ibuf));
  BUFG u_clk_bufg (.I(clk_100_ibuf), .O(clk_100));

  clk_wiz_0 u_clk (
    .clk_in1  (clk_100),
    .reset    (sys_rst),
    .clk_out1 (clk_25),
    .clk_out2 (clk_125),
    .clk_out3 (clk_200),
    .locked   (locked)
  );

  logic         ui_clk, ui_sync_rst, init_calib_complete;
  logic [26:0]  app_addr, sd_addr, dk_addr;
  logic [2:0]   app_cmd, sd_cmd, dk_cmd;
  logic         app_en, sd_en, dk_en, app_rdy;
  logic [63:0]  app_wdf_data, sd_wdf_data, dk_wdf_data, app_rd_data;
  logic         app_wdf_wren, sd_wdf_wren, dk_wdf_wren;
  logic         app_wdf_end, sd_wdf_end, dk_wdf_end, app_wdf_rdy;
  logic         app_rd_data_valid, app_rd_data_end;
  logic         app_sr_active, app_ref_ack, app_zq_ack;

  mig_7series_0 u_mig (
    .ddr3_addr           (ddr3_addr),
    .ddr3_ba             (ddr3_ba),
    .ddr3_cas_n          (ddr3_cas_n),
    .ddr3_ck_n           (ddr3_ck_n),
    .ddr3_ck_p           (ddr3_ck_p),
    .ddr3_cke            (ddr3_cke),
    .ddr3_ras_n          (ddr3_ras_n),
    .ddr3_we_n           (ddr3_we_n),
    .ddr3_dq             (ddr3_dq),
    .ddr3_dqs_n          (ddr3_dqs_n),
    .ddr3_dqs_p          (ddr3_dqs_p),
    .ddr3_reset_n        (ddr3_reset_n),
    .init_calib_complete (init_calib_complete),
    .ddr3_dm             (ddr3_dm),
    .ddr3_odt            (ddr3_odt),
    .app_addr            (app_addr),
    .app_cmd             (app_cmd),
    .app_en              (app_en),
    .app_wdf_data        (app_wdf_data),
    .app_wdf_end         (app_wdf_end),
    .app_wdf_wren        (app_wdf_wren),
    .app_rd_data         (app_rd_data),
    .app_rd_data_end     (app_rd_data_end),
    .app_rd_data_valid   (app_rd_data_valid),
    .app_rdy             (app_rdy),
    .app_wdf_rdy         (app_wdf_rdy),
    .app_sr_req          (1'b0),
    .app_ref_req         (1'b0),
    .app_zq_req          (1'b0),
    .app_sr_active       (app_sr_active),
    .app_ref_ack         (app_ref_ack),
    .app_zq_ack          (app_zq_ack),
    .ui_clk              (ui_clk),
    .ui_clk_sync_rst     (ui_sync_rst),
    .app_wdf_mask        (8'h00),
    .sys_clk_p           (sys_clk_p),
    .sys_clk_n           (sys_clk_n),
    .clk_ref_i           (clk_200),
    .device_temp         (),
    .sys_rst             (sys_rst)
  );

  sdcard_init #(
    .MAX_RAM_ADDRESS (27'(SECTORS * 256)),
    .SDHC            (1'b1)
  ) u_sdload (
    .clk            (ui_clk),
    .reset          (~init_calib_complete),
    .ram_address    (sd_addr),
    .ram_cmd        (sd_cmd),
    .ram_en         (sd_en),
    .ram_rdy        (app_rdy),
    .ram_wdf_data   (sd_wdf_data),
    .ram_wdf_wren   (sd_wdf_wren),
    .ram_wdf_rdy    (app_wdf_rdy),
    .ram_wdf_end    (sd_wdf_end),
    .ram_init_error (ram_init_error),
    .ram_init_done  (ram_init_done),
    .cs_bo          (sd_cs),
    .sclk_o         (sd_sclk),
    .mosi_o         (sd_mosi),
    .miso_i         (sd_miso)
  );

  assign app_addr     = ram_init_done ? dk_addr     : sd_addr;
  assign app_cmd      = ram_init_done ? dk_cmd      : sd_cmd;
  assign app_en       = ram_init_done ? dk_en       : sd_en;
  assign app_wdf_data = ram_init_done ? dk_wdf_data : sd_wdf_data;
  assign app_wdf_wren = ram_init_done ? dk_wdf_wren : sd_wdf_wren;
  assign app_wdf_end  = ram_init_done ? dk_wdf_end  : sd_wdf_end;

  logic [2:0] rst_sync;
  logic       pc_rst;

  always_ff @(posedge clk_25 or posedge sys_rst) begin
    if (sys_rst) rst_sync <= 3'b111;
    else         rst_sync <= {rst_sync[1:0], !(locked && ram_init_done)};
  end
  assign pc_rst = rst_sync[2];

  logic        disk_req, disk_done;
  logic [1:0]  disk_cmd;
  logic [23:0] disk_lba;
  logic [8:0]  dbuf_addr;
  logic        dbuf_we;
  logic [7:0]  dbuf_wdata, dbuf_rdata;
  logic [7:0]  kb_data;
  logic        kb_valid, kb_ready;
  logic        speaker, dbg_halted;
  logic [7:0]  post_code;
  logic [15:0] dbg_cs, dbg_ip;
  logic [12:0] vram_addr;
  logic [15:0] vram_data;
  logic [7:0]  cga_mode, cga_color;
  logic [13:0] cga_start, cga_cursor;
  logic [6:0]  cga_cursor_start;
  logic [4:0]  cga_cursor_end;

  xt_system #(
    .RAM_KB        (192),
    .BIOS_FILE     ("glabios.mem"),
    .DISK_ROM_FILE ("disk_rom.mem"),
    .DISK_SECTORS  (SECTORS),
    .SYS_HZ        (25_000_000)
  ) u_pc (
    .clk              (clk_25),
    .rst              (pc_rst),
    .turbo            (1'b1),
    .kb_host_data     (kb_data),
    .kb_host_valid    (kb_valid),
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
    .disk_done        (disk_done),
    .disk_ready       (ram_init_done),
    .dbuf_clk         (ui_clk),
    .dbuf_addr        (dbuf_addr),
    .dbuf_we          (dbuf_we),
    .dbuf_wdata       (dbuf_wdata),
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

  disk_ddr3 u_diskmem (
    .clk               (ui_clk),
    .rst               (ui_sync_rst || !ram_init_done),
    .req_async         (disk_req),
    .cmd               (disk_cmd),
    .lba               (disk_lba),
    .done              (disk_done),
    .app_addr          (dk_addr),
    .app_cmd           (dk_cmd),
    .app_en            (dk_en),
    .app_rdy           (app_rdy),
    .app_wdf_data      (dk_wdf_data),
    .app_wdf_wren      (dk_wdf_wren),
    .app_wdf_end       (dk_wdf_end),
    .app_wdf_rdy       (app_wdf_rdy),
    .app_rd_data       (app_rd_data),
    .app_rd_data_valid (app_rd_data_valid),
    .app_rd_data_end   (app_rd_data_end),
    .buf_addr          (dbuf_addr),
    .buf_we            (dbuf_we),
    .buf_wdata         (dbuf_wdata),
    .buf_rdata         (dbuf_rdata)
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

  hdmi_tx_0 u_hdmi (
    .pix_clk        (clk_25),
    .pix_clkx5      (clk_125),
    .pix_clk_locked (locked),
    .rst            (pc_rst),
    .red            (red),
    .green          (green),
    .blue           (blue),
    .hsync          (hs_o),
    .vsync          (vs_o),
    .vde            (de_o),
    .aux0_din       (4'b0),
    .aux1_din       (4'b0),
    .aux2_din       (4'b0),
    .ade            (1'b0),
    .TMDS_CLK_P     (hdmi_tmds_clk_p),
    .TMDS_CLK_N     (hdmi_tmds_clk_n),
    .TMDS_DATA_P    (hdmi_tmds_data_p),
    .TMDS_DATA_N    (hdmi_tmds_data_n)
  );

  logic [31:0] keycode0_gpio, keycode1_gpio;

  mb_block_wrapper mb_block_i (
    .clk_100MHz               (clk_100),
    .gpio_usb_int_tri_i       (gpio_usb_int_tri_i),
    .gpio_usb_keycode_0_tri_o (keycode0_gpio),
    .gpio_usb_keycode_1_tri_o (keycode1_gpio),
    .gpio_usb_rst_tri_o       (gpio_usb_rst_tri_o),
    .reset_rtl_0              (~sys_rst),
    .uart_rtl_0_rxd           (uart_rtl_0_rxd),
    .uart_rtl_0_txd           (uart_rtl_0_txd),
    .usb_spi_miso             (usb_spi_miso),
    .usb_spi_mosi             (usb_spi_mosi),
    .usb_spi_sclk             (usb_spi_sclk),
    .usb_spi_ss               (usb_spi_ss)
  );

  hid_to_xt u_keys (
    .clk      (clk_25),
    .rst      (pc_rst),
    .gpio_a   (keycode0_gpio),
    .gpio_b   (keycode1_gpio),
    .xt_data  (kb_data),
    .xt_valid (kb_valid),
    .xt_ready (kb_ready)
  );

  logic [15:0] hex_a, hex_b;

  always_comb begin
    if (!SW[0]) begin
      hex_a = dbg_cs;
      hex_b = dbg_ip;
    end else begin
      hex_a = {post_code, disk_lba[7:0]};
      hex_b = {kb_data, 7'd0, kb_valid};
    end
  end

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

  assign LED = {8'd0, speaker, dbg_halted, disk_req ^ disk_done, ram_init_error, ram_init_done,
                init_calib_complete, locked, !pc_rst};

endmodule
