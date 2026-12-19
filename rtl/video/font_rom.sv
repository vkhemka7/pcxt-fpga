module font_rom #(
  parameter string FILE = "font_cp437.mem"
)(
  input  logic        clk,
  input  logic [11:0] addr,
  output logic [7:0]  data
);
  // 8x16 cp437 font

  logic [7:0] rom [0:4095];

  initial $readmemh(FILE, rom);

  always_ff @(posedge clk) begin
    data <= rom[addr];
  end

endmodule
