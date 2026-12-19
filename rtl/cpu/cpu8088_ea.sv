module cpu8088_ea (
  input  logic [7:0]  modrm,
  input  logic [15:0] disp,
  input  logic [15:0] bx,
  input  logic [15:0] bp,
  input  logic [15:0] si,
  input  logic [15:0] di,
  output logic [1:0]  disp_len,
  output logic [15:0] ea,
  output logic use_ss
);
  // the eight effective address formulas

  logic [1:0]  mode;
  logic [2:0]  rm;
  logic        direct;
  logic [15:0] base, index, d;

  always_comb begin
    mode   = modrm[7:6];
    rm     = modrm[2:0];
    direct = (mode == 2'b00) && (rm == 3'b110);

    if (mode == 2'b01)                 disp_len = 2'd1;
    else if (mode == 2'b10 || direct)  disp_len = 2'd2;
    else                               disp_len = 2'd0;

    case (rm)
      3'b000:  begin base = bx;                      index = si;       end
      3'b001:  begin base = bx;                      index = di;       end
      3'b010:  begin base = bp;                      index = si;       end
      3'b011:  begin base = bp;                      index = di;       end
      3'b100:  begin base = 16'h0000;                index = si;       end
      3'b101:  begin base = 16'h0000;                index = di;       end
      3'b110:  begin base = direct ? 16'h0000 : bp;  index = 16'h0000; end
      default: begin base = bx;                      index = 16'h0000; end
    endcase

    d = (disp_len == 2'd0) ? 16'h0000 : disp;

    ea     = base + index + d;
    use_ss = (rm == 3'b010) || (rm == 3'b011) || ((rm == 3'b110) && !direct);
  end

endmodule
