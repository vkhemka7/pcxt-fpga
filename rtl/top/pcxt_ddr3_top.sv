module pcxt_ddr3_top #(
  parameter bit USB_PAD = 1'b1,
  parameter bit CPU186  = 1'b1
) (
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
  output logic        hdmi_tmds_clk_n,
  output logic        hdmi_tmds_clk_p,
  output logic [2:0]  hdmi_tmds_data_n,
  output logic [2:0]  hdmi_tmds_data_p,
  output logic [7:0]  hex_segA,
  output logic [3:0]  hex_gridA,
  output logic [7:0]  hex_segB,
  output logic [3:0]  hex_gridB,
  input  logic [15:0] SW,
  output logic [15:0] LED,
  output logic        spkl,
  output logic        spkr,
  input  logic        uart_rxd,
  output logic        uart_txd,
  input  logic [0:0]  gpio_usb_int_tri_i,
  output logic        gpio_usb_rst_tri_o,
  input  logic        usb_spi_miso,
  output logic        usb_spi_mosi,
  output logic        usb_spi_sclk,
  output logic        usb_spi_ss
);
  // main build with ddr3 ram disks gpu sound usb and save states

  localparam logic [26:0] DISK_BASE = 27'h0000000;
  localparam int DISK_SECTORS = 36352;
  localparam logic [26:0] RAM_BASE  = 27'h2000000;

  logic pc_rst;

  logic clk_25, clk_125, locked;

  clk_wiz_0 u_clk (
    .clk_in1  (clk_ref_i),
    .reset    (sys_rst),
    .clk_out1 (clk_25),
    .clk_out2 (clk_125),
    .locked   (locked)
  );

  logic         ui_clk, ui_rst, calib_done;
  logic [26:0]  app_addr;
  logic [2:0]   app_cmd;
  logic         app_en, app_rdy;
  logic [63:0]  app_wdf_data, app_rd_data;
  logic         app_wdf_wren, app_wdf_end, app_wdf_rdy;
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
    .init_calib_complete (calib_done),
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
    .ui_clk_sync_rst     (ui_rst),
    .app_wdf_mask        (8'h00),
    .sys_clk_p           (sys_clk_p),
    .sys_clk_n           (sys_clk_n),
    .clk_ref_i           (clk_ref_i),
    .device_temp         (),
    .sys_rst             (sys_rst)
  );

  logic [2:0][26:0] m_addr;
  logic [2:0][2:0]  m_cmd;
  logic [2:0]       m_en, m_rdy;
  logic [2:0][63:0] m_wdf_data;
  logic [2:0]       m_wdf_wren, m_wdf_end, m_wdf_rdy, m_rd_valid;

  mig_arbiter u_arb (
    .clk               (ui_clk),
    .rst               (ui_rst),
    .m_addr            (m_addr),
    .m_cmd             (m_cmd),
    .m_en              (m_en),
    .m_rdy             (m_rdy),
    .m_wdf_data        (m_wdf_data),
    .m_wdf_wren        (m_wdf_wren),
    .m_wdf_end         (m_wdf_end),
    .m_wdf_rdy         (m_wdf_rdy),
    .m_rd_valid        (m_rd_valid),
    .app_addr          (app_addr),
    .app_cmd           (app_cmd),
    .app_en            (app_en),
    .app_rdy           (app_rdy),
    .app_wdf_data      (app_wdf_data),
    .app_wdf_wren      (app_wdf_wren),
    .app_wdf_end       (app_wdf_end),
    .app_wdf_rdy       (app_wdf_rdy),
    .app_rd_data_valid (app_rd_data_valid),
    .app_rd_data_end   (app_rd_data_end)
  );

  logic         ram_req, ram_wb, ram_done;
  logic [15:0]  ram_wb_line, ram_rd_line;
  logic         ram_wb_hi, ram_rd_hi;
  logic         snap_save, snap_load;
  logic         snap_msg_stb;
  logic [1:0]   snap_msg;
  logic [127:0] ram_wline, ram_rline;

  ram_ddr3_port #(.BASE(RAM_BASE)) u_ramport (
    .clk               (ui_clk),
    .rst               (ui_rst),
    .req_async         (ram_req),
    .wb                (ram_wb),
    .wb_line           (ram_wb_line),
    .wb_hi             (ram_wb_hi),
    .rd_line           (ram_rd_line),
    .rd_hi             (ram_rd_hi),
    .wline             (ram_wline),
    .done              (ram_done),
    .rline             (ram_rline),
    .app_addr          (m_addr[0]),
    .app_cmd           (m_cmd[0]),
    .app_en            (m_en[0]),
    .app_rdy           (m_rdy[0]),
    .app_wdf_data      (m_wdf_data[0]),
    .app_wdf_wren      (m_wdf_wren[0]),
    .app_wdf_end       (m_wdf_end[0]),
    .app_wdf_rdy       (m_wdf_rdy[0]),
    .app_rd_data       (app_rd_data),
    .app_rd_data_valid (m_rd_valid[0]),
    .app_rd_data_end   (app_rd_data_end)
  );

  logic        disk_req, disk_done;
  logic [1:0]  disk_cmd;
  logic [23:0] disk_lba;
  logic [8:0]  dbuf_addr;
  logic        dbuf_we;
  logic [7:0]  dbuf_wdata, dbuf_rdata;
  logic [2:0]  pcrst_ui;

  always_ff @(posedge ui_clk) pcrst_ui <= {pcrst_ui[1:0], pc_rst};

  disk_ddr3 #(.BASE(DISK_BASE)) u_diskmem (
    .clk               (ui_clk),
    .rst               (ui_rst || pcrst_ui[2]),
    .req_async         (disk_req),
    .cmd               (disk_cmd),
    .lba               (disk_lba),
    .done              (disk_done),
    .app_addr          (m_addr[1]),
    .app_cmd           (m_cmd[1]),
    .app_en            (m_en[1]),
    .app_rdy           (m_rdy[1]),
    .app_wdf_data      (m_wdf_data[1]),
    .app_wdf_wren      (m_wdf_wren[1]),
    .app_wdf_end       (m_wdf_end[1]),
    .app_wdf_rdy       (m_wdf_rdy[1]),
    .app_rd_data       (app_rd_data),
    .app_rd_data_valid (m_rd_valid[1]),
    .app_rd_data_end   (app_rd_data_end),
    .buf_addr          (dbuf_addr),
    .buf_we            (dbuf_we),
    .buf_wdata         (dbuf_wdata),
    .buf_rdata         (dbuf_rdata)
  );

  logic         ln_req, ln_done;
  logic [21:0]  ln_idx;
  logic [127:0] ln_data;

  disk_line_writer #(.BASE(DISK_BASE)) u_loadwr (
    .clk          (ui_clk),
    .rst          (ui_rst),
    .req_async    (ln_req),
    .idx          (ln_idx),
    .data         (ln_data),
    .done         (ln_done),
    .app_addr     (m_addr[2]),
    .app_cmd      (m_cmd[2]),
    .app_en       (m_en[2]),
    .app_rdy      (m_rdy[2]),
    .app_wdf_data (m_wdf_data[2]),
    .app_wdf_wren (m_wdf_wren[2]),
    .app_wdf_end  (m_wdf_end[2]),
    .app_wdf_rdy  (m_wdf_rdy[2])
  );

  logic [2:0] mem_sync;
  logic       mem_rst;
  always_ff @(posedge clk_25 or posedge sys_rst) begin
    if (sys_rst) mem_sync <= 3'b111;
    else         mem_sync <= {mem_sync[1:0], !(locked && calib_done)};
  end
  assign mem_rst = mem_sync[2];

  logic [7:0] kb_data;
  logic       kb_valid, kb_ready;
  logic [7:0] host_kb_data;
  logic       host_kb_valid, host_kb_ready;
  logic       pc_hold, disk_ready, loading, load_error;
  logic [15:0] dbg_rx_lines, dbg_wr_lines;
  logic [7:0]  dbg_frame_errs;

  uart_host #(.CLKS_PER_BIT(54)) u_host (
    .clk           (clk_25),
    .rst           (mem_rst),
    .rxd           (uart_rxd),
    .txd           (uart_txd),
    .kb_data       (host_kb_data),
    .kb_valid      (host_kb_valid),
    .kb_ready      (host_kb_ready),
    .pc_hold       (pc_hold),
    .disk_ready    (disk_ready),
    .loading       (loading),
    .load_error    (load_error),
    .ln_req        (ln_req),
    .ln_idx        (ln_idx),
    .ln_data       (ln_data),
    .ln_done_async (ln_done),
    .dbg_rx_lines  (dbg_rx_lines),
    .dbg_wr_lines  (dbg_wr_lines),
    .dbg_frame_errs(dbg_frame_errs),
    .snap_save     (snap_save),
    .snap_load     (snap_load)
  );

  logic [2:0] rst_sync;
  always_ff @(posedge clk_25 or posedge sys_rst) begin
    if (sys_rst) rst_sync <= 3'b111;
    else         rst_sync <= {rst_sync[1:0], mem_rst || pc_hold};
  end
  assign pc_rst = rst_sync[2];

  logic [31:0] usb_gpio_a, usb_gpio_b;
  logic [7:0]  usb_kb_data;
  logic        usb_kb_valid, usb_kb_ready;

  generate
    if (USB_PAD) begin : g_usb
      logic clk_mb;
      BUFG u_mb_bufg (.I(clk_ref_i), .O(clk_mb));

      mb_block_wrapper mb_block_i (
        .clk_100MHz               (clk_mb),
        .gpio_usb_int_tri_i       (gpio_usb_int_tri_i),
        .gpio_usb_keycode_0_tri_o (usb_gpio_a),
        .gpio_usb_keycode_1_tri_o (usb_gpio_b),
        .gpio_usb_rst_tri_o       (gpio_usb_rst_tri_o),
        .reset_rtl_0              (!(sys_rst || SW[15])),
        .uart_rtl_0_rxd           (1'b1),
        .uart_rtl_0_txd           (),
        .usb_spi_miso             (usb_spi_miso),
        .usb_spi_mosi             (usb_spi_mosi),
        .usb_spi_sclk             (usb_spi_sclk),
        .usb_spi_ss               (usb_spi_ss)
      );
    end else begin : g_no_usb
      assign usb_gpio_a         = 32'd0;
      assign usb_gpio_b         = 32'd0;
      assign gpio_usb_rst_tri_o = 1'b0;
      assign usb_spi_mosi       = 1'b0;
      assign usb_spi_sclk       = 1'b0;
      assign usb_spi_ss         = 1'b1;
    end
  endgenerate

  hid_to_xt u_usb_keys (
    .clk      (clk_25),
    .rst      (pc_rst),
    .gpio_a   (usb_gpio_a),
    .gpio_b   (usb_gpio_b),
    .xt_data  (usb_kb_data),
    .xt_valid (usb_kb_valid),
    .xt_ready (usb_kb_ready)
  );

  assign kb_valid      = host_kb_valid || usb_kb_valid;
  assign kb_data       = host_kb_valid ? host_kb_data : usb_kb_data;
  assign host_kb_ready = kb_ready && host_kb_valid;
  assign usb_kb_ready  = kb_ready && !host_kb_valid;

  logic [7:0] usb_stat_s1, usb_stat_s2;
  always_ff @(posedge clk_25) begin
    usb_stat_s1 <= usb_gpio_b[31:24];
    usb_stat_s2 <= usb_stat_s1;
  end

  logic        speaker, dbg_halted;
  logic signed [15:0] fm_sample;
  logic        ext_sel, ext_rd_done, ext_wr_done;
  logic [3:0]  ext_port;
  logic [7:0]  ext_wdata, ext_rdata;
  logic [7:0]  post_code;
  logic [15:0] dbg_cs, dbg_ip;
  logic [12:0] vram_addr;
  logic [15:0] vram_data;
  logic [7:0]  cga_mode, cga_color;
  logic [13:0] cga_start, cga_cursor;
  logic [6:0]  cga_cursor_start;
  logic [4:0]  cga_cursor_end;
  logic        vga_mode13;
  logic [15:0] vga_scan_addr;
  logic [7:0]  vga_scan_pix, vga_pal_idx;
  logic [17:0] vga_pal_rgb;

  logic [9:0]  draw_x, draw_y;

  xt_system #(
    .RAM_KB        (640),
    .RAM_DDR3      (1'b1),
    .BIOS_FILE     ("glabios.mem"),
    .DISK_ROM_FILE ("disk_rom.mem"),
    .DISK_SECTORS  (DISK_SECTORS),
    .SYS_HZ        (25_000_000),
    .VGA           (1'b1),
    .EXT_IO        (1'b1),
    .BUS_GAP       (1'b0),
    .GPU           (1'b1),
    .OPL           (1'b1),
    .CPU186        (CPU186),
    .UMB_KB        (128)
  ) u_pc (
    .clk              (clk_25),
    .rst              (pc_rst),
    .turbo            (!SW[1]),
    .kb_host_data     (kb_data),
    .kb_host_valid    (kb_valid),
    .kb_host_ready    (kb_ready),
    .speaker          (speaker),
    .fm_sample        (fm_sample),
    .ext_sel          (ext_sel),
    .ext_port         (ext_port),
    .ext_wdata        (ext_wdata),
    .ext_rd_done      (ext_rd_done),
    .ext_wr_done      (ext_wr_done),
    .ext_rdata        (ext_rdata),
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
    .disk_ready       (disk_ready),
    .dbuf_clk         (ui_clk),
    .dbuf_addr        (dbuf_addr),
    .dbuf_we          (dbuf_we),
    .dbuf_wdata       (dbuf_wdata),
    .dbuf_rdata       (dbuf_rdata),
    .ram_rst          (mem_rst),
    .ram_req          (ram_req),
    .ram_wb           (ram_wb),
    .ram_wb_line      (ram_wb_line),
    .ram_wb_hi        (ram_wb_hi),
    .ram_rd_line      (ram_rd_line),
    .ram_rd_hi        (ram_rd_hi),
    .snap_save_req    (snap_save),
    .snap_load_req    (snap_load),
    .snap_msg_stb     (snap_msg_stb),
    .snap_msg         (snap_msg),
    .ram_wline        (ram_wline),
    .ram_done         (ram_done),
    .ram_rline        (ram_rline),
    .vga_mode13       (vga_mode13),
    .vga_scan_addr    (vga_scan_addr),
    .vga_scan_pix     (vga_scan_pix),
    .vga_pal_idx      (vga_pal_idx),
    .vga_pal_rgb      (vga_pal_rgb),
    .scan_vblank      (draw_y >= 10'd440)
  );

  logic        hs, vs, de, hs_o, vs_o, de_o, vga_sync;
  logic [11:0] font_addr;
  logic [7:0]  font_data;
  logic [3:0]  c_red, c_green, c_blue;
  logic        c_hs, c_vs, c_de;
  logic [7:0]  v_red, v_green, v_blue;
  logic        v_hs, v_vs, v_de;
  logic [7:0]  red, green, blue;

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
    .red          (c_red),
    .green        (c_green),
    .blue         (c_blue),
    .hs_out       (c_hs),
    .vs_out       (c_vs),
    .de_out       (c_de)
  );

  logic        rc_on;
  logic [7:0]  rc_ceil, rc_floor;
  logic [8:0]  rc_col_x;
  logic [45:0] rc_col_data;
  logic [14:0] rc_tex_addr;
  logic [5:0]  rc_tex_data;

  rc3d u_rc3d (
    .clk      (clk_25),
    .rst      (pc_rst),
    .io_sel   (ext_sel),
    .port     (ext_port),
    .rd_done  (ext_rd_done),
    .wr_done  (ext_wr_done),
    .wdata    (ext_wdata),
    .io_rdata (ext_rdata),
    .vs       (vs),
    .rc_on    (rc_on),
    .ceil_c   (rc_ceil),
    .floor_c  (rc_floor),
    .col_x    (rc_col_x),
    .col_data (rc_col_data),
    .tex_addr (rc_tex_addr),
    .tex_data (rc_tex_data)
  );

  vga13_scanout #(.RC3D(1'b1)) u_vscan (
    .clk       (clk_25),
    .rst       (pc_rst),
    .draw_x    (draw_x),
    .draw_y    (draw_y),
    .hs_in     (hs),
    .vs_in     (vs),
    .de_in     (de),
    .scan_addr (vga_scan_addr),
    .scan_pix  (vga_scan_pix),
    .pal_idx   (vga_pal_idx),
    .pal_rgb   (vga_pal_rgb),
    .rc_on     (rc_on && vga_mode13),
    .ceil_c    (rc_ceil),
    .floor_c   (rc_floor),
    .col_x     (rc_col_x),
    .col_data  (rc_col_data),
    .tex_addr  (rc_tex_addr),
    .tex_data  (rc_tex_data),
    .red       (v_red),
    .green     (v_green),
    .blue      (v_blue),
    .hs_out    (v_hs),
    .vs_out    (v_vs),
    .de_out    (v_de)
  );

  logic [25:0] ban_cnt;
  logic [1:0]  ban_msg;
  always_ff @(posedge clk_25) begin
    if (snap_msg_stb) begin
      ban_msg <= snap_msg;
      ban_cnt <= 26'd50_000_000;
    end else if (ban_cnt != 26'd0) ban_cnt <= ban_cnt - 26'd1;
  end

  function automatic logic [3:0] ban_char(input logic [1:0] m, input logic [3:0] i);
    logic [55:0] s;
    case (m)
      2'd1:    s = 56'h0_1_2_3_2_4_0_1_3_5_4_6_0_0;
      2'd2:    s = 56'h0_1_2_3_2_4_0_7_8_3_6_4_6_0;
      default: s = 56'h0_0_9_8_0_1_3_5_4_0_A_4_2_0;
    endcase
    return s[55 - 4*i -: 4];
  endfunction

  function automatic logic [7:0] ban_glyph(input logic [3:0] c, input logic [2:0] r);
    logic [63:0] g;
    case (c)
      4'd1:    g = 64'h3C66603C06663C00;
      4'd2:    g = 64'h7E18181818181800;
      4'd3:    g = 64'h183C66667E666600;
      4'd4:    g = 64'h7E60607C60607E00;
      4'd5:    g = 64'h66666666663C1800;
      4'd6:    g = 64'h786C6666666C7800;
      4'd7:    g = 64'h6060606060607E00;
      4'd8:    g = 64'h3C66666666663C00;
      4'd9:    g = 64'h66767E7E6E666600;
      4'd10:   g = 64'h6666663C18181800;
      default: g = 64'h0;
    endcase
    return g[63 - 8*r -: 8];
  endfunction

  logic        ban_box, ban_ink;
  logic [9:0]  ban_tx, ban_ty;
  logic [7:0]  ban_row;
  always_comb begin
    ban_box = (ban_cnt != 26'd0) && (draw_x >= 10'd88) && (draw_x < 10'd552) && (draw_y >= 10'd52) && (draw_y < 10'd100);
    ban_tx  = draw_x - 10'd96;
    ban_ty  = draw_y - 10'd60;
    ban_row = ban_glyph(ban_char(ban_msg, ban_tx[8:5]), ban_ty[4:2]);
    ban_ink = ban_box && (draw_x >= 10'd96) && (draw_x < 10'd544) && (draw_y >= 10'd60) && (draw_y < 10'd92)
              && ban_row[3'd7 - ban_tx[4:2]];
  end

  logic show13;
  always_ff @(posedge clk_25) if (!vs) show13 <= vga_mode13;
  always_ff @(posedge clk_25) begin
    if (show13) begin
      red <= v_red;  green <= v_green;  blue <= v_blue;  hs_o <= v_hs;  vs_o <= v_vs;  de_o <= v_de;
    end else begin
      red <= {c_red, c_red};  green <= {c_green, c_green};  blue <= {c_blue, c_blue};
      hs_o <= c_hs;  vs_o <= c_vs;  de_o <= c_de;
    end
    if (ban_ink) begin
      red <= 8'hFF;  green <= 8'hD8;  blue <= 8'h00;
    end else if (ban_box) begin
      red <= 8'h10;  green <= 8'h10;  blue <= 8'h50;
    end
  end

  hdmi_out u_hdmi (
    .pix_clk     (clk_25),
    .pix_clkx5   (clk_125),
    .rst         (!locked),
    .red         (red),
    .green       (green),
    .blue        (blue),
    .hsync       (hs_o),
    .vsync       (vs_o),
    .vde         (de_o),
    .tmds_clk_p  (hdmi_tmds_clk_p),
    .tmds_clk_n  (hdmi_tmds_clk_n),
    .tmds_data_p (hdmi_tmds_data_p),
    .tmds_data_n (hdmi_tmds_data_n)
  );

  logic [15:0] hex_a, hex_b;
  assign hex_a = SW[3] ? dbg_rx_lines : SW[0] ? {post_code, kb_data} : dbg_cs;
  assign hex_b = SW[3] ? dbg_wr_lines : SW[0] ? disk_lba[15:0]       : dbg_ip;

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

  logic [15:0] tone_cnt;
  logic        tone, snd, dac_out;
  always_ff @(posedge clk_25) begin
    if (tone_cnt == 16'd28408) begin
      tone_cnt <= 16'd0;
      tone     <= !tone;
    end else begin
      tone_cnt <= tone_cnt + 16'd1;
    end
  end
  assign snd = SW[4] ? tone : speaker;

  audio_dac u_dac (
    .clk  (clk_25),
    .rst  (pc_rst),
    .spk  (snd),
    .fm   (fm_sample),
    .full (SW[5]),
    .mute (SW[2]),
    .out  (dac_out)
  );
  assign spkl = dac_out;
  assign spkr = dac_out;

  assign LED = {1'b0,
                usb_stat_s2[7],
                usb_stat_s2[2:0] == 3'd7,
                usb_stat_s2[2:0] == 3'd2 || usb_stat_s2[2:0] == 3'd3,
                usb_stat_s2[2:0] == 3'd1,
                dbg_frame_errs != 8'd0, disk_req ^ disk_done, load_error, loading, disk_ready,
                SW[1], snd, dbg_halted, calib_done, locked, !pc_rst};

endmodule
