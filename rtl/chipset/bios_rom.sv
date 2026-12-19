module bios_rom #(
  parameter string FILE = "glabios.mem"
)(
  input  logic        clk,
  input  logic [12:0] addr,
  output logic [7:0]  rdata
);
  // glabios in block ram

  logic [7:0] rom [0:8191];

  initial $readmemh(FILE, rom);

  always_ff @(posedge clk) begin
    rdata <= rom[addr];
  end

endmodule
