module clocks #(
  parameter int SYS_HZ    = 50_000_000,
  parameter longint STEP  = (64'd1193182 << 32) / SYS_HZ
)(
  input  logic clk,
  input  logic rst,
  output logic tick
);
  // makes the 1 19 mhz timer tick

  logic [32:0] acc;

  always_ff @(posedge clk) begin
    if (rst) acc <= 33'd0;
    else     acc <= {1'b0, acc[31:0]} + {1'b0, STEP[31:0]};
  end

  assign tick = acc[32];

endmodule
