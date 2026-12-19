module xt_ppi (
  input  logic       clk,
  input  logic       rst,
  input  logic       sel,
  input  logic [1:0] addr,
  input  logic       wr,
  input  logic [7:0] wdata,
  output logic [7:0] rdata,
  input  logic [7:0] pa_in,
  input  logic [7:0] pb_in,
  input  logic [7:0] pc_in,
  output logic [7:0] pa_out,
  output logic [7:0] pb_out,
  output logic [7:0] pc_out,
  output logic       pa_is_out,
  output logic       pb_is_out,
  output logic [7:0] pc_is_out
);
  // 8255 for keyboard speaker and switches

  logic [7:0] ctrl;

  assign pa_is_out = !ctrl[4];
  assign pb_is_out = !ctrl[1];
  assign pc_is_out = {{4{!ctrl[3]}}, {4{!ctrl[0]}}};

  always_comb begin
    case (addr)
      2'd0:    rdata = pa_is_out ? pa_out : pa_in;
      2'd1:    rdata = pb_is_out ? pb_out : pb_in;
      2'd2:    rdata = (pc_out & pc_is_out) | (pc_in & ~pc_is_out);
      default: rdata = 8'hFF;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      ctrl   <= 8'h9B;
      pa_out <= 8'h00;
      pb_out <= 8'h00;
      pc_out <= 8'h00;
    end else if (sel && wr) begin
      case (addr)
        2'd0: pa_out <= wdata;
        2'd1: pb_out <= wdata;
        2'd2: pc_out <= wdata;
        default: begin
          if (wdata[7]) begin
            ctrl   <= wdata;
            pa_out <= 8'h00;
            pb_out <= 8'h00;
            pc_out <= 8'h00;
          end else begin
            pc_out[wdata[3:1]] <= wdata[0];
          end
        end
      endcase
    end
  end

endmodule
