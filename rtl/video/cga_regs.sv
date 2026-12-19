module cga_regs #(
  parameter int LINE_CLKS    = 3185,
  parameter int ACTIVE_CLKS  = 2235,
  parameter int FRAME_LINES  = 262,
  parameter int ACTIVE_LINES = 200
)(
  input  logic        clk,
  input  logic        rst,
  input  logic        sel,
  input  logic [3:0]  port,
  input  logic        rd_done,
  input  logic        wr_done,
  input  logic [7:0]  wdata,
  output logic [7:0]  rdata,
  output logic [7:0]  mode,
  output logic [7:0]  color,
  output logic [13:0] start_addr,
  output logic [13:0] cursor_addr,
  output logic [6:0]  cursor_start,
  output logic [4:0]  cursor_end
);
  // cga registers at 3d0h

  localparam int HW = $clog2(LINE_CLKS);
  localparam int VW = $clog2(FRAME_LINES);

  logic [4:0]  index;
  logic [17:0][7:0] crtc;
  logic [HW-1:0] hcnt;
  logic [VW-1:0] vcnt;
  logic        de;
  logic        vblank;

  assign start_addr   = {crtc[12][5:0], crtc[13]};
  assign cursor_addr  = {crtc[14][5:0], crtc[15]};
  assign cursor_start = crtc[10][6:0];
  assign cursor_end   = crtc[11][4:0];

  always_ff @(posedge clk) begin
    if (rst) begin
      hcnt <= '0;
      vcnt <= '0;
    end else if (hcnt == HW'(LINE_CLKS - 1)) begin
      hcnt <= '0;
      vcnt <= (vcnt == VW'(FRAME_LINES - 1)) ? '0 : vcnt + 1'b1;
    end else begin
      hcnt <= hcnt + 1'b1;
    end
  end

  assign vblank = (vcnt >= VW'(ACTIVE_LINES));
  assign de     = (hcnt < HW'(ACTIVE_CLKS)) && !vblank;

  always_comb begin
    case (port)
      4'h1, 4'h3, 4'h5, 4'h7: begin
        case (index)
          5'd14:   rdata = {2'b00, crtc[14][5:0]};
          5'd15:   rdata = crtc[15];
          default: rdata = 8'h00;
        endcase
      end
      4'hA:    rdata = {4'hF, vblank, 1'b1, 1'b0, !de};
      default: rdata = 8'hFF;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      index <= 5'd0;
      crtc  <= '0;
      mode  <= 8'h00;
      color <= 8'h00;
    end else if (sel && wr_done) begin
      case (port)
        4'h0, 4'h2, 4'h4, 4'h6: index <= wdata[4:0];
        4'h1, 4'h3, 4'h5, 4'h7: if (index < 5'd16) crtc[index] <= wdata;
        4'h8:    mode  <= wdata;
        4'h9:    color <= wdata;
        default: ;
      endcase
    end
  end

endmodule
