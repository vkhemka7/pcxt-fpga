module xt_chipset #(
  parameter logic [3:0] SW_LO = 4'b1100,
  parameter logic [3:0] SW_HI = 4'b0010,
  parameter bit         DMA0_FROM_TICK = 1'b1
)(
  input  logic       clk,
  input  logic       rst,
  input  logic [3:0] port,
  input  logic       rd_done,
  input  logic       wr_done,
  input  logic [7:0] wdata,
  input  logic       dma_sel,
  input  logic       pic_sel,
  input  logic       pit_sel,
  input  logic       ppi_sel,
  input  logic       page_sel,
  input  logic       nmi_sel,
  output logic [7:0] rdata,
  input  logic       inta_done,
  output logic [7:0] vector,
  output logic       intr,
  output logic       nmi,
  input  logic       tick,
  input  logic [7:0] kb_data,
  input  logic       kb_irq,
  output logic [7:0] port_b,
  output logic       speaker,
  output logic [7:0] post_code,
  output logic       pic_busy
);
  // pic pit ppi and dma wired like the real xt

  logic [7:0] pic_rdata, pit_rdata, ppi_rdata, dma_rdata;
  logic [2:0] pit_out;
  logic [7:0] pb_out, pa_out, pc_out, pc_is_out;
  logic       pa_is_out, pb_is_out;
  logic [7:0] pc_in;
  logic [3:0][7:0] page;
  logic       nmi_en;

  xt_pic u_pic (
    .clk    (clk),
    .rst    (rst),
    .sel    (pic_sel),
    .a0     (port[0]),
    .rd     (rd_done),
    .wr     (wr_done),
    .wdata  (wdata),
    .rdata  (pic_rdata),
    .inta   (inta_done),
    .vector (vector),
    .ir     ({6'b000000, kb_irq, pit_out[0]}),
    .intr   (intr),
    .in_service (pic_busy)
  );

  xt_pit u_pit (
    .clk   (clk),
    .rst   (rst),
    .sel   (pit_sel),
    .addr  (port[1:0]),
    .rd    (rd_done),
    .wr    (wr_done),
    .wdata (wdata),
    .rdata (pit_rdata),
    .tick  (tick),
    .gate  ({port_b[0], 1'b1, 1'b1}),
    .out   (pit_out)
  );

  xt_ppi u_ppi (
    .clk       (clk),
    .rst       (rst),
    .sel       (ppi_sel),
    .addr      (port[1:0]),
    .wr        (wr_done),
    .wdata     (wdata),
    .rdata     (ppi_rdata),
    .pa_in     (kb_data),
    .pb_in     (8'hFF),
    .pc_in     (pc_in),
    .pa_out    (pa_out),
    .pb_out    (pb_out),
    .pc_out    (pc_out),
    .pa_is_out (pa_is_out),
    .pb_is_out (pb_is_out),
    .pc_is_out (pc_is_out)
  );

  xt_dma u_dma (
    .clk   (clk),
    .rst   (rst),
    .sel   (dma_sel),
    .addr  (port),
    .rd    (rd_done),
    .wr    (wr_done),
    .wdata (wdata),
    .rdata (dma_rdata),
    .dreq  ({3'b000, DMA0_FROM_TICK ? tick : pit_out[1]})
  );

  assign port_b  = pb_is_out ? pb_out : 8'hFF;
  assign pc_in   = {1'b0, 1'b0, pit_out[2], 1'b0, port_b[3] ? SW_HI : SW_LO};
  assign speaker = pit_out[2] & port_b[1];
  assign nmi     = 1'b0;
  assign post_code = page[0];

  always_comb begin
    if (dma_sel)      rdata = dma_rdata;
    else if (pic_sel) rdata = pic_rdata;
    else if (pit_sel) rdata = pit_rdata;
    else if (ppi_sel) rdata = ppi_rdata;
    else              rdata = 8'hFF;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      page   <= '0;
      nmi_en <= 1'b0;
    end else if (wr_done) begin
      if (page_sel) page[port[1:0]] <= wdata;
      if (nmi_sel)  nmi_en <= wdata[7];
    end
  end

endmodule
