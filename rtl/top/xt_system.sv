module xt_system #(
  parameter int          RAM_KB         = 64,
  parameter string       BIOS_FILE      = "glabios.mem",
  parameter string       DISK_ROM_FILE  = "disk_rom.mem",
  parameter int          DISK_SECTORS   = 2880,
  parameter int          SYS_HZ         = 50_000_000,
  parameter longint      TICK_STEP      = (64'd1193182 << 32) / SYS_HZ,
  parameter int          KB_RESET_CLKS  = SYS_HZ / 100,
  parameter int          LINE_CLKS      = SYS_HZ / 15700,
  parameter int          ACTIVE_CLKS    = LINE_CLKS * 7 / 10,
  parameter int          FRAME_LINES    = 262,
  parameter int          ACTIVE_LINES   = 200,
  parameter logic [3:0]  SW_LO          = 4'b1100,
  parameter logic [3:0]  SW_HI          = 4'b0010,
  parameter bit          DMA0_FROM_TICK = 1'b1,
  parameter bit          RAM_DDR3       = 1'b0,
  parameter int          SLOW_CLKS      = SYS_HZ / 1_193_182 * 4 / 5,
  parameter bit          VGA            = 1'b0,
  parameter bit          EXT_IO         = 1'b0,
  parameter bit          BUS_GAP        = 1'b1,
  parameter bit          GPU            = 1'b0,
  parameter bit          OPL            = 1'b0,
  parameter bit          CPU186         = 1'b0,
  parameter int          UMB_KB         = 0
)(
  input  logic        clk,
  input  logic        rst,
  input  logic        turbo,
  input  logic [7:0]  kb_host_data,
  input  logic        kb_host_valid,
  output logic        kb_host_ready,
  output logic        speaker,
  output logic        ext_sel,
  output logic [3:0]  ext_port,
  output logic [7:0]  ext_wdata,
  output logic        ext_rd_done,
  output logic        ext_wr_done,
  input  logic [7:0]  ext_rdata,
  output logic signed [15:0] fm_sample,
  output logic [7:0]  post_code,
  output logic [15:0] dbg_cs,
  output logic [15:0] dbg_ip,
  output logic        dbg_halted,
  input  logic        vram_clk,
  input  logic [12:0] vram_addr,
  output logic [15:0] vram_data,
  output logic [7:0]  cga_mode,
  output logic [7:0]  cga_color,
  output logic [13:0] cga_start,
  output logic [13:0] cga_cursor,
  output logic [6:0]  cga_cursor_start,
  output logic [4:0]  cga_cursor_end,
  output logic        disk_req,
  output logic [1:0]  disk_cmd,
  output logic [23:0] disk_lba,
  input  logic        disk_done,
  input  logic        disk_ready,
  input  logic        dbuf_clk,
  input  logic [8:0]  dbuf_addr,
  input  logic        dbuf_we,
  input  logic [7:0]  dbuf_wdata,
  output logic [7:0]  dbuf_rdata,
  input  logic        ram_rst,
  output logic         ram_req,
  output logic         ram_wb,
  output logic [15:0]  ram_wb_line,
  output logic         ram_wb_hi,
  output logic [15:0]  ram_rd_line,
  output logic         ram_rd_hi,
  output logic [127:0] ram_wline,
  input  logic         ram_done,
  input  logic [127:0] ram_rline,
  input  logic        snap_save_req,
  input  logic        snap_load_req,
  output logic        snap_msg_stb,
  output logic [1:0]  snap_msg,
  output logic        vga_mode13,
  input  logic [15:0] vga_scan_addr,
  output logic [7:0]  vga_scan_pix,
  input  logic [7:0]  vga_pal_idx,
  output logic [17:0] vga_pal_rgb,
  input  logic        scan_vblank
);
  // the xt motherboard with cpu bus ram rom chipset and video

  logic [19:0] addr;
  logic [7:0]  wdata, rdata;
  logic        rd, wr, io, inta, ready;
  logic        cpu_rd, cpu_wr, cpu_inta, cpu_ready;
  logic [7:0]  slow_cnt;
  logic        go;
  logic        intr, nmi;
  logic        rd_done, wr_done, inta_done;
  logic        ram_sel, vram_sel, rom_sel, dskrom_sel, dbuf_sel;
  logic        dma_sel, pic_sel, pit_sel, ppi_sel, page_sel, nmi_sel, cga_sel, disk_sel;
  logic [7:0]  ram_rdata, vram_rdata, rom_rdata, chipset_rdata, cga_rdata, vector;
  logic [7:0]  dskrom_rdata, cpu_dbuf_rdata, disk_rdata;
  logic        tick;
  logic [7:0]  kb_data;
  logic        kb_irq;
  logic [7:0]  port_b;
  logic        ram_ready;
  logic [19:0] gm_addr;
  logic        gm_rd, gm_wr, gm_ready;
  logic [7:0]  gm_wdata, gm_rdata;

  typedef enum logic [2:0] {SN_IDLE, SN_PARK, SN_CACHE, SN_COPY, SN_REGS, SN_DONE} snst_t;
  snst_t       sn;
  logic        sn_load, sn_valid;
  logic        cpu_hold, cpu_load, cpu_boundary, cpu_inhibit, pic_busy, c_snap_busy;
  logic [13:0][15:0] cpu_regs, saved_regs;
  logic        parked;

  cpu8088 #(.BUS_GAP(BUS_GAP), .CPU186(CPU186)) u_cpu (
    .clk        (clk),
    .rst        (rst),
    .addr       (addr),
    .wdata      (wdata),
    .rdata      (rdata),
    .rd         (cpu_rd),
    .wr         (cpu_wr),
    .io         (io),
    .ready      (cpu_ready),
    .intr       (intr),
    .inta       (cpu_inta),
    .nmi        (nmi),
    .dbg_cs     (dbg_cs),
    .dbg_ip     (dbg_ip),
    .dbg_halted (dbg_halted),
    .snap_hold     (cpu_hold),
    .snap_load     (cpu_load),
    .snap_state_in (saved_regs),
    .snap_state    (cpu_regs),
    .snap_boundary (cpu_boundary),
    .snap_inhibit  (cpu_inhibit)
  );

  assign parked   = cpu_boundary && !cpu_inhibit && !pic_busy;
  assign cpu_hold = (sn == SN_PARK) ? (!pic_busy && !(cpu_boundary && cpu_inhibit)) : (sn != SN_IDLE);
  assign cpu_load = (sn == SN_REGS);

  always_ff @(posedge clk) begin
    snap_msg_stb <= 1'b0;
    if (rst) begin
      sn <= SN_IDLE;
    end else begin
      case (sn)
        SN_IDLE: if (RAM_DDR3 && (snap_save_req || snap_load_req)) begin
          if (snap_load_req && !sn_valid) begin
            snap_msg     <= 2'd3;
            snap_msg_stb <= 1'b1;
          end else begin
            sn_load <= snap_load_req;
            sn      <= SN_PARK;
          end
        end
        SN_PARK: if (parked) begin
          if (!sn_load) saved_regs <= cpu_regs;
          sn <= SN_CACHE;
        end
        SN_CACHE: if (c_snap_busy) sn <= SN_COPY;
        SN_COPY:  if (!c_snap_busy) sn <= sn_load ? SN_REGS : SN_DONE;
        SN_REGS:  sn <= SN_DONE;
        SN_DONE: begin
          if (!sn_load) sn_valid <= 1'b1;
          snap_msg     <= sn_load ? 2'd2 : 2'd1;
          snap_msg_stb <= 1'b1;
          sn           <= SN_IDLE;
        end
        default: sn <= SN_IDLE;
      endcase
    end
  end
  initial sn_valid = 1'b0;

  always_ff @(posedge clk) begin
    if (rst || !(cpu_rd || cpu_wr || cpu_inta) || (!BUS_GAP && cpu_ready)) slow_cnt <= 8'd0;
    else if (!go)                                slow_cnt <= slow_cnt + 8'd1;
  end
  assign go        = turbo || (slow_cnt >= 8'(SLOW_CLKS));
  assign rd        = cpu_rd   && go;
  assign wr        = cpu_wr   && go;
  assign inta      = cpu_inta && go;
  assign cpu_ready = ready    && go;

  logic        vga_sel, dac_sel, gpu_sel;
  logic [7:0]  vga_rdata, dac_rdata, gpu_rdata;
  logic        opl_sel;
  logic [7:0]  opl_rdata;

  logic [7:0]  ext_rdata_m;
  assign ext_port    = addr[3:0];
  assign ext_wdata   = wdata;
  assign ext_rd_done = rd_done;
  assign ext_wr_done = wr_done;
  assign ext_rdata_m = EXT_IO ? ext_rdata : 8'hFF;

  xt_bus #(.RAM_KB(RAM_KB), .RAM_STALL(RAM_DDR3), .VGA(VGA), .EXT(EXT_IO), .GPU(GPU && VGA), .OPL(OPL),
           .UMB_KB(RAM_DDR3 ? UMB_KB : 0)) u_bus (
    .clk           (clk),
    .rst           (rst),
    .addr          (addr),
    .rd            (rd),
    .wr            (wr),
    .io            (io),
    .inta          (inta),
    .rdata         (rdata),
    .ready         (ready),
    .rd_done       (rd_done),
    .wr_done       (wr_done),
    .inta_done     (inta_done),
    .ram_sel       (ram_sel),
    .vram_sel      (vram_sel),
    .rom_sel       (rom_sel),
    .dskrom_sel    (dskrom_sel),
    .dbuf_sel      (dbuf_sel),
    .dma_sel       (dma_sel),
    .pic_sel       (pic_sel),
    .pit_sel       (pit_sel),
    .ppi_sel       (ppi_sel),
    .page_sel      (page_sel),
    .nmi_sel       (nmi_sel),
    .cga_sel       (cga_sel),
    .disk_sel      (disk_sel),
    .vga_sel       (vga_sel),
    .dac_sel       (dac_sel),
    .gpu_sel       (gpu_sel),
    .ext_sel       (ext_sel),
    .opl_sel       (opl_sel),
    .ram_rdata     (ram_rdata),
    .vram_rdata    (vram_rdata),
    .rom_rdata     (rom_rdata),
    .dskrom_rdata  (dskrom_rdata),
    .dbuf_rdata    (cpu_dbuf_rdata),
    .chipset_rdata (chipset_rdata),
    .cga_rdata     (cga_rdata),
    .disk_rdata    (disk_rdata),
    .vga_rdata     (vga_rdata),
    .dac_rdata     (dac_rdata),
    .gpu_rdata     (gpu_rdata),
    .ext_rdata     (ext_rdata_m),
    .opl_rdata     (opl_rdata),
    .vector        (vector),
    .ram_ready     (ram_ready)
  );

  generate
    if (RAM_DDR3) begin : g_ddr3_ram
      logic        c_act, c_own, c_last;
      logic        cpu_req, eng_req, own, c_ready;
      logic [19:0] c_addr;
      logic        c_sel, c_rd, c_wr;
      logic [7:0]  c_wdata, c_rdata;
      assign cpu_req = ram_sel && (rd || wr);
      assign eng_req = gm_rd || gm_wr;
      assign own     = c_act ? c_own : (eng_req && (!cpu_req || !c_last));
      assign c_addr  = own ? gm_addr  : addr;
      assign c_sel   = own ? eng_req  : ram_sel;
      assign c_rd    = own ? gm_rd    : rd;
      assign c_wr    = own ? gm_wr    : wr;
      assign c_wdata = own ? gm_wdata : wdata;
      assign ram_ready = c_ready && !own;
      assign gm_ready  = c_ready && own;
      assign gm_rdata  = c_rdata;
      assign ram_rdata = c_rdata;
      always_ff @(posedge clk) begin
        if (ram_rst) begin
          c_act  <= 1'b0;
          c_own  <= 1'b0;
          c_last <= 1'b0;
        end else if (!c_act) begin
          if (cpu_req || eng_req) begin
            c_act  <= !c_ready;
            c_own  <= own;
            c_last <= own;
          end
        end else if (c_ready) begin
          c_act <= 1'b0;
        end
      end

      ram_cache u_ram (
        .clk        (clk),
        .rst        (ram_rst),
        .addr       (c_addr),
        .sel        (c_sel),
        .rd         (c_rd),
        .wr         (c_wr),
        .wdata      (c_wdata),
        .rdata      (c_rdata),
        .ready      (c_ready),
        .req        (ram_req),
        .wb         (ram_wb),
        .wb_line    (ram_wb_line),
        .wb_hi      (ram_wb_hi),
        .rd_line    (ram_rd_line),
        .rd_hi      (ram_rd_hi),
        .wline      (ram_wline),
        .done_async (ram_done),
        .rline      (ram_rline),
        .snap_save  (sn == SN_CACHE && !sn_load),
        .snap_load  (sn == SN_CACHE &&  sn_load),
        .snap_busy  (c_snap_busy)
      );
    end else begin : g_bram_ram
      ram_bram #(.KB(RAM_KB)) u_ram (
        .clk   (clk),
        .addr  (addr[$clog2(RAM_KB*1024)-1:0]),
        .we    (wr_done && ram_sel),
        .wdata (wdata),
        .rdata (ram_rdata)
      );
      assign ram_ready   = 1'b1;
      assign gm_ready    = 1'b1;
      assign gm_rdata    = 8'h00;
      assign ram_req     = 1'b0;
      assign ram_wb      = 1'b0;
      assign ram_wb_line = '0;
      assign ram_rd_line = '0;
      assign ram_wline   = '0;
      assign ram_wb_hi   = 1'b0;
      assign ram_rd_hi   = 1'b0;
      assign c_snap_busy = 1'b0;
    end
  endgenerate

  bios_rom #(.FILE(BIOS_FILE)) u_rom (
    .clk   (clk),
    .addr  (addr[12:0]),
    .rdata (rom_rdata)
  );

  cga_vram u_vram (
    .clk_a   (clk),
    .addr_a  (addr[13:0]),
    .we_a    (wr_done && vram_sel),
    .wdata_a (wdata),
    .rdata_a (vram_rdata),
    .clk_b   (vram_clk),
    .addr_b  (vram_addr),
    .rdata_b (vram_data)
  );

  disk_rom #(.FILE(DISK_ROM_FILE)) u_dskrom (
    .clk   (clk),
    .addr  (addr[11:0]),
    .rdata (dskrom_rdata)
  );

  sector_buf u_dbuf (
    .clk_a   (clk),
    .addr_a  (addr[8:0]),
    .we_a    (wr_done && dbuf_sel),
    .wdata_a (wdata),
    .rdata_a (cpu_dbuf_rdata),
    .clk_b   (dbuf_clk),
    .addr_b  (dbuf_addr),
    .we_b    (dbuf_we),
    .wdata_b (dbuf_wdata),
    .rdata_b (dbuf_rdata)
  );

  xt_disk #(.SECTORS(DISK_SECTORS)) u_disk (
    .clk         (clk),
    .rst         (rst),
    .sel         (disk_sel),
    .port        (addr[2:0]),
    .rd_done     (rd_done),
    .wr_done     (wr_done),
    .wdata       (wdata),
    .rdata       (disk_rdata),
    .req         (disk_req),
    .cmd         (disk_cmd),
    .lba         (disk_lba),
    .done_async  (disk_done),
    .ready_async (disk_ready)
  );

  clocks #(.SYS_HZ(SYS_HZ), .STEP(TICK_STEP)) u_clocks (
    .clk  (clk),
    .rst  (rst),
    .tick (tick)
  );

  xt_chipset #(.SW_LO(SW_LO), .SW_HI(SW_HI), .DMA0_FROM_TICK(DMA0_FROM_TICK)) u_chipset (
    .clk       (clk),
    .rst       (rst),
    .port      (addr[3:0]),
    .rd_done   (rd_done),
    .wr_done   (wr_done),
    .wdata     (wdata),
    .dma_sel   (dma_sel),
    .pic_sel   (pic_sel),
    .pit_sel   (pit_sel),
    .ppi_sel   (ppi_sel),
    .page_sel  (page_sel),
    .nmi_sel   (nmi_sel),
    .rdata     (chipset_rdata),
    .inta_done (inta_done),
    .vector    (vector),
    .intr      (intr),
    .nmi       (nmi),
    .tick      (tick),
    .kb_data   (kb_data),
    .kb_irq    (kb_irq),
    .port_b    (port_b),
    .speaker   (speaker),
    .post_code (post_code),
    .pic_busy  (pic_busy)
  );

  xt_keyboard #(.RESET_CLKS(KB_RESET_CLKS)) u_kbd (
    .clk        (clk),
    .rst        (rst),
    .kbd_clk_en (port_b[6]),
    .kbd_clear  (port_b[7]),
    .host_data  (kb_host_data),
    .host_valid (kb_host_valid),
    .host_ready (kb_host_ready),
    .data       (kb_data),
    .irq        (kb_irq)
  );

  logic        cpu_fb;
  logic        gpu_on, gpu_front_b, gpu_a_we, vga13_mode;
  logic [15:0] gpu_a_addr;
  logic [7:0]  gpu_a_data, vga13_pix, gpu_b_pix;
  assign cpu_fb = vga_sel && (rd || wr);

  generate
    if (VGA) begin : g_vga
      vga13 u_vga (
        .clk       (clk),
        .rst       (rst),
        .fb_addr   (addr[15:0]),
        .fb_we     (wr_done && vga_sel),
        .wdata     (wdata),
        .fb_rdata  (vga_rdata),
        .io_sel    (dac_sel),
        .port      (addr[3:0]),
        .rd_done   (rd_done),
        .wr_done   (wr_done),
        .io_rdata  (dac_rdata),
        .mode13    (vga13_mode),
        .scan_addr (vga_scan_addr),
        .scan_pix  (vga13_pix),
        .pal_idx   (vga_pal_idx),
        .pal_rgb   (vga_pal_rgb),
        .cpu_fb    (cpu_fb),
        .gpu_we    (gpu_a_we),
        .gpu_addr  (gpu_a_addr),
        .gpu_data  (gpu_a_data)
      );
      assign vga_mode13   = vga13_mode || gpu_on;
      assign vga_scan_pix = (gpu_on && gpu_front_b) ? gpu_b_pix : vga13_pix;
    end else begin : g_no_vga
      assign vga_rdata    = 8'hFF;
      assign dac_rdata    = 8'hFF;
      assign vga_mode13   = 1'b0;
      assign vga_scan_pix = 8'h00;
      assign vga_pal_rgb  = 18'd0;
      assign vga13_mode   = 1'b0;
      assign vga13_pix    = 8'h00;
    end

    if (GPU && VGA) begin : g_gpu
      gpu u_gpu (
        .clk         (clk),
        .rst         (rst),
        .io_sel      (gpu_sel),
        .port        (addr[3:0]),
        .rd_done     (rd_done),
        .wr_done     (wr_done),
        .wdata       (wdata),
        .io_rdata    (gpu_rdata),
        .scan_vblank (scan_vblank),
        .gpu_on      (gpu_on),
        .front_b     (gpu_front_b),
        .a_stall     (cpu_fb),
        .a_we        (gpu_a_we),
        .a_addr      (gpu_a_addr),
        .a_data      (gpu_a_data),
        .scan_addr   (vga_scan_addr),
        .b_scan_pix  (gpu_b_pix),
        .m_addr      (gm_addr),
        .m_rd        (gm_rd),
        .m_wr        (gm_wr),
        .m_wdata     (gm_wdata),
        .m_rdata     (gm_rdata),
        .m_ready     (gm_ready)
      );
    end else begin : g_no_gpu
      assign gpu_rdata   = 8'hFF;
      assign gpu_on      = 1'b0;
      assign gpu_front_b = 1'b0;
      assign gpu_a_we    = 1'b0;
      assign gpu_a_addr  = 16'd0;
      assign gpu_a_data  = 8'h00;
      assign gpu_b_pix   = 8'h00;
      assign gm_addr     = 20'd0;
      assign gm_rd       = 1'b0;
      assign gm_wr       = 1'b0;
      assign gm_wdata    = 8'h00;
    end

    if (OPL) begin : g_opl
      logic opl_stb, opl_busy;
      opl2 #(.SAMPLE_CLKS((SYS_HZ + 24_858) / 49_716), .TIMER_CLKS(SYS_HZ / 12_500)) u_opl (
        .clk        (clk),
        .rst        (rst),
        .io_sel     (opl_sel),
        .port0      (addr[0]),
        .rd_done    (rd_done),
        .wr_done    (wr_done),
        .wdata      (wdata),
        .io_rdata   (opl_rdata),
        .sample     (fm_sample),
        .sample_stb (opl_stb),
        .busy       (opl_busy)
      );
    end else begin : g_no_opl
      assign opl_rdata = 8'hFF;
      assign fm_sample = 16'sd0;
    end
  endgenerate

  cga_regs #(
    .LINE_CLKS    (LINE_CLKS),
    .ACTIVE_CLKS  (ACTIVE_CLKS),
    .FRAME_LINES  (FRAME_LINES),
    .ACTIVE_LINES (ACTIVE_LINES)
  ) u_cga (
    .clk          (clk),
    .rst          (rst),
    .sel          (cga_sel),
    .port         (addr[3:0]),
    .rd_done      (rd_done),
    .wr_done      (wr_done),
    .wdata        (wdata),
    .rdata        (cga_rdata),
    .mode         (cga_mode),
    .color        (cga_color),
    .start_addr   (cga_start),
    .cursor_addr  (cga_cursor),
    .cursor_start (cga_cursor_start),
    .cursor_end   (cga_cursor_end)
  );

endmodule
