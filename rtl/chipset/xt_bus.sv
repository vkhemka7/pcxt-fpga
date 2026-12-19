module xt_bus #(
  parameter int RAM_KB = 64,
  parameter bit RAM_STALL = 1'b0,
  parameter bit VGA = 1'b0,
  parameter bit EXT = 1'b0,
  parameter bit GPU = 1'b0,
  parameter bit OPL = 1'b0,
  parameter int UMB_KB = 0
)(
  input  logic        clk,
  input  logic        rst,
  input  logic [19:0] addr,
  input  logic        rd,
  input  logic        wr,
  input  logic        io,
  input  logic        inta,
  output logic [7:0]  rdata,
  output logic        ready,
  output logic        rd_done,
  output logic        wr_done,
  output logic        inta_done,
  output logic        ram_sel,
  output logic        vram_sel,
  output logic        rom_sel,
  output logic        dskrom_sel,
  output logic        dbuf_sel,
  output logic        dma_sel,
  output logic        pic_sel,
  output logic        pit_sel,
  output logic        ppi_sel,
  output logic        page_sel,
  output logic        nmi_sel,
  output logic        cga_sel,
  output logic        disk_sel,
  output logic        vga_sel,
  output logic        dac_sel,
  output logic        gpu_sel,
  output logic        ext_sel,
  output logic        opl_sel,
  input  logic [7:0]  ram_rdata,
  input  logic [7:0]  vram_rdata,
  input  logic [7:0]  rom_rdata,
  input  logic [7:0]  dskrom_rdata,
  input  logic [7:0]  dbuf_rdata,
  input  logic [7:0]  chipset_rdata,
  input  logic [7:0]  cga_rdata,
  input  logic [7:0]  disk_rdata,
  input  logic [7:0]  vga_rdata,
  input  logic [7:0]  dac_rdata,
  input  logic [7:0]  gpu_rdata,
  input  logic [7:0]  ext_rdata,
  input  logic [7:0]  opl_rdata,
  input  logic [7:0]  vector,
  input  logic        ram_ready
);
  // address decode and read mux for the cpu bus

  logic [9:0] port;
  logic       mem_rd;
  logic       rd_wait;

  assign port = addr[9:0];

  always_comb begin
    ram_sel  = !io && ((addr < 20'(RAM_KB * 1024))
                    || (UMB_KB > 0 && addr >= 20'hD0000 && addr < 20'(32'hD0000 + UMB_KB * 1024)));
    vram_sel = !io && (addr[19:15] == 5'b10111);
    rom_sel  = !io && (addr[19:13] == 7'b1111111);
    dbuf_sel   = !io && (addr[19:9] == {8'hC8, 3'b111});
    dskrom_sel = !io && (addr[19:12] == 8'hC8) && !dbuf_sel;
    dma_sel  = io && (port[9:4] == 6'h00);
    pic_sel  = io && (port[9:1] == 9'h010);
    pit_sel  = io && (port[9:2] == 8'h10);
    ppi_sel  = io && (port[9:2] == 8'h18);
    page_sel = io && (port[9:2] == 8'h20);
    nmi_sel  = io && (port == 10'h0A0);
    cga_sel  = io && (port[9:4] == 6'h3D);
    disk_sel = io && (port[9:3] == 7'h60);
    vga_sel  = VGA && !io && (addr[19:16] == 4'hA);
    dac_sel  = VGA && io && (port[9:4] == 6'h3C);
    gpu_sel  = GPU && io && (port[9:4] == 6'h2C);
    ext_sel  = EXT && io && (port[9:4] == 6'h2A);
    opl_sel  = OPL && io && (port[9:1] == 9'h1C4);
  end

  always_comb begin
    if (inta)                                              rdata = vector;
    else if (dma_sel || pic_sel || pit_sel || ppi_sel ||
             page_sel || nmi_sel)                          rdata = chipset_rdata;
    else if (cga_sel)                                      rdata = cga_rdata;
    else if (disk_sel)                                     rdata = disk_rdata;
    else if (dac_sel)                                      rdata = dac_rdata;
    else if (gpu_sel)                                      rdata = gpu_rdata;
    else if (ext_sel)                                      rdata = ext_rdata;
    else if (opl_sel)                                      rdata = opl_rdata;
    else if (vga_sel)                                      rdata = vga_rdata;
    else if (ram_sel)                                      rdata = ram_rdata;
    else if (vram_sel)                                     rdata = vram_rdata;
    else if (rom_sel)                                      rdata = rom_rdata;
    else if (dskrom_sel)                                   rdata = dskrom_rdata;
    else if (dbuf_sel)                                     rdata = dbuf_rdata;
    else                                                   rdata = 8'hFF;
  end

  assign mem_rd    = rd && !io;
  assign ready     = (RAM_STALL && ram_sel && (rd || wr)) ? ram_ready
                   : (!mem_rd || rd_wait);
  assign rd_done   = rd && ready;
  assign wr_done   = wr && ready;
  assign inta_done = inta && ready;

  always_ff @(posedge clk) begin
    if (rst) rd_wait <= 1'b0;
    else     rd_wait <= mem_rd && !rd_wait;
  end

endmodule
