module cga_scanout (
  input  logic        clk,
  input  logic        rst,
  input  logic [9:0]  draw_x,
  input  logic [9:0]  draw_y,
  input  logic        hs_in,
  input  logic        vs_in,
  input  logic        de_in,
  input  logic [7:0]  mode,
  input  logic [7:0]  color,
  input  logic [13:0] start_addr,
  input  logic [13:0] cursor_addr,
  input  logic [6:0]  cursor_start,
  input  logic [4:0]  cursor_end,
  output logic [12:0] vram_addr,
  input  logic [15:0] vram_data,
  output logic [11:0] font_addr,
  input  logic [7:0]  font_data,
  output logic [3:0]  red,
  output logic [3:0]  green,
  output logic [3:0]  blue,
  output logic        hs_out,
  output logic        vs_out,
  output logic        de_out
);
  // draws cga text and graphics into a 640x480 frame

  logic        in_area0;
  logic [8:0]  line0;
  logic        text, wide;
  logic [6:0]  col0;
  logic [4:0]  row0;
  logic [13:0] cidx0;
  logic [13:0] gbyte0;
  logic [5:0]  fcnt;
  logic        vs_q;

  assign text     = !mode[1];
  assign wide     = !mode[0];
  assign in_area0 = (draw_y >= 10'd40) && (draw_y < 10'd440) && (draw_x < 10'd640);
  assign line0    = 9'(draw_y - 10'd40);

  always_comb begin
    row0   = 5'(line0 >> 4);
    col0   = wide ? 7'(draw_x >> 4) : 7'(draw_x >> 3);
    cidx0  = start_addr + (wide ? 14'({row0, 5'b0} + {row0, 3'b0})
                                : 14'({row0, 6'b0} + {row0, 4'b0}))
                        + 14'(col0);
    gbyte0 = (line0[1] ? 14'h2000 : 14'h0000)
           + 14'({line0[8:2], 6'b0} + {line0[8:2], 4'b0})
           + 14'(draw_x >> 3);
    vram_addr = text ? cidx0[12:0] : gbyte0[13:1];
  end

  logic        in1, in2;
  logic [2:0]  px1, px2;
  logic [3:0]  fy1;
  logic        odd1;
  logic        cur1, cur2;
  logic [7:0]  attr2, gbyte2;
  logic [2:0]  hsd, vsd, ded;

  logic        cur_line;
  assign cur_line = ({1'b0, line0[3:1]} >= cursor_start[3:0]) && ({1'b0, line0[3:1]} <= cursor_end[3:0]);

  always_ff @(posedge clk) begin
    in1  <= in_area0;
    px1  <= (text && wide) ? draw_x[3:1] : draw_x[2:0];
    fy1  <= line0[3:0];
    odd1 <= gbyte0[0];
    cur1 <= text && (cidx0 == cursor_addr) && (cursor_start[6:5] != 2'b01) && fcnt[4] && cur_line;

    in2    <= in1;
    px2    <= px1;
    cur2   <= cur1;
    attr2  <= vram_data[15:8];
    gbyte2 <= odd1 ? vram_data[15:8] : vram_data[7:0];

    hsd <= {hsd[1:0], hs_in};
    vsd <= {vsd[1:0], vs_in};
    ded <= {ded[1:0], de_in};

    vs_q <= vs_in;
    if (rst) fcnt <= '0;
    else if (vs_in && !vs_q) fcnt <= fcnt + 1'b1;
  end

  assign font_addr = {vram_data[7:0], fy1};

  logic [3:0] idx;
  logic       fg_on;
  logic [1:0] pix2;

  always_comb begin
    fg_on = font_data[3'd7 - px2] || cur2;
    pix2  = gbyte2[{~px2[2:1], 1'b1} -: 2];
    if (!mode[3]) begin
      idx = 4'd0;
    end else if (!in2) begin
      idx = mode[4] ? 4'd0 : color[3:0];
    end else if (text) begin
      if (fg_on && !(mode[5] && attr2[7] && fcnt[5] && !cur2))
        idx = attr2[3:0];
      else
        idx = mode[5] ? {1'b0, attr2[6:4]} : attr2[7:4];
    end else if (mode[4]) begin
      idx = gbyte2[3'd7 - px2] ? color[3:0] : 4'd0;
    end else begin
      case (pix2)
        2'd0:    idx = color[3:0];
        2'd1:    idx = {color[4], mode[2] ? 3'd3 : (color[5] ? 3'd3 : 3'd2)};
        2'd2:    idx = {color[4], mode[2] ? 3'd4 : (color[5] ? 3'd5 : 3'd4)};
        default: idx = {color[4], mode[2] ? 3'd7 : (color[5] ? 3'd7 : 3'd6)};
      endcase
    end
  end

  always_ff @(posedge clk) begin
    case (idx)
      4'd0:  {red, green, blue} <= 12'h000;
      4'd1:  {red, green, blue} <= 12'h00A;
      4'd2:  {red, green, blue} <= 12'h0A0;
      4'd3:  {red, green, blue} <= 12'h0AA;
      4'd4:  {red, green, blue} <= 12'hA00;
      4'd5:  {red, green, blue} <= 12'hA0A;
      4'd6:  {red, green, blue} <= 12'hA50;
      4'd7:  {red, green, blue} <= 12'hAAA;
      4'd8:  {red, green, blue} <= 12'h555;
      4'd9:  {red, green, blue} <= 12'h55F;
      4'd10: {red, green, blue} <= 12'h5F5;
      4'd11: {red, green, blue} <= 12'h5FF;
      4'd12: {red, green, blue} <= 12'hF55;
      4'd13: {red, green, blue} <= 12'hF5F;
      4'd14: {red, green, blue} <= 12'hFF5;
      default: {red, green, blue} <= 12'hFFF;
    endcase
    hs_out <= hsd[1];
    vs_out <= vsd[1];
    de_out <= ded[1];
  end

endmodule
