module uart_tx #(
  parameter int CLKS_PER_BIT = 27
)(
  input  logic       clk,
  input  logic       rst,
  input  logic [7:0] data,
  input  logic       start,
  output logic       busy,
  output logic       txd
);
  // serial transmitter

  localparam int CW = $clog2(CLKS_PER_BIT + 1);

  logic [9:0]    shift;
  logic [3:0]    bits;
  logic [CW-1:0] cnt;

  assign txd = busy ? shift[0] : 1'b1;

  always_ff @(posedge clk) begin
    if (rst) begin
      busy <= 1'b0;
      bits <= 4'd0;
      cnt  <= '0;
    end else if (!busy) begin
      if (start) begin
        shift <= {1'b1, data, 1'b0};
        bits  <= 4'd10;
        cnt   <= CW'(CLKS_PER_BIT - 1);
        busy  <= 1'b1;
      end
    end else if (cnt != '0) begin
      cnt <= cnt - 1'b1;
    end else begin
      cnt   <= CW'(CLKS_PER_BIT - 1);
      shift <= {1'b1, shift[9:1]};
      bits  <= bits - 4'd1;
      if (bits == 4'd1) busy <= 1'b0;
    end
  end

endmodule
