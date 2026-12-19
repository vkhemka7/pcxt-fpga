module ram_bram #(
  parameter int KB = 64
)(
  input  logic                        clk,
  input  logic [$clog2(KB*1024)-1:0]  addr,
  input  logic                        we,
  input  logic [7:0]                  wdata,
  output logic [7:0]                  rdata
);
  // pc ram in block ram for bring up

  logic [7:0] mem [0:KB*1024-1];

  initial begin
    for (int i = 0; i < KB*1024; i++) mem[i] = 8'h00;
  end

  always_ff @(posedge clk) begin
    if (we) mem[addr] <= wdata;
    rdata <= mem[addr];
  end

endmodule
