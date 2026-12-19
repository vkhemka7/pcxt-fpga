module cga_vram (
  input  logic        clk_a,
  input  logic [13:0] addr_a,
  input  logic        we_a,
  input  logic [7:0]  wdata_a,
  output logic [7:0]  rdata_a,
  input  logic        clk_b,
  input  logic [12:0] addr_b,
  output logic [15:0] rdata_b
);
  // 16 kb cga video ram

  logic [7:0] mem_e [0:8191];
  logic [7:0] mem_o [0:8191];
  logic [7:0] q_e, q_o;
  logic       odd_q;

  initial begin
    for (int i = 0; i < 8192; i++) begin
      mem_e[i] = 8'h00;
      mem_o[i] = 8'h00;
    end
  end

  always_ff @(posedge clk_a) begin
    if (we_a && !addr_a[0]) mem_e[addr_a[13:1]] <= wdata_a;
    if (we_a &&  addr_a[0]) mem_o[addr_a[13:1]] <= wdata_a;
    q_e   <= mem_e[addr_a[13:1]];
    q_o   <= mem_o[addr_a[13:1]];
    odd_q <= addr_a[0];
  end

  assign rdata_a = odd_q ? q_o : q_e;

  always_ff @(posedge clk_b) begin
    rdata_b <= {mem_o[addr_b], mem_e[addr_b]};
  end

endmodule
