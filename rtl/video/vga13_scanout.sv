module vga13_scanout #(
  parameter bit RC3D = 1'b0
)(
  input  logic        clk,
  input  logic        rst,
  input  logic [9:0]  draw_x,
  input  logic [9:0]  draw_y,
  input  logic        hs_in,
  input  logic        vs_in,
  input  logic        de_in,
  output logic [15:0] scan_addr,
  input  logic [7:0]  scan_pix,
  output logic [7:0]  pal_idx,
  input  logic [17:0] pal_rgb,
  input  logic        rc_on,
  input  logic [7:0]  ceil_c,
  input  logic [7:0]  floor_c,
  output logic [8:0]  col_x,
  input  logic [45:0] col_data,
  output logic [14:0] tex_addr,
  input  logic [5:0]  tex_data,
  output logic [7:0]  red,
  output logic [7:0]  green,
  output logic [7:0]  blue,
  output logic        hs_out,
  output logic        vs_out,
  output logic        de_out
);
  // draws mode 13h doubled and centered in 640x480

  localparam int D = RC3D ? 5 : 3;

  logic       in0;
  logic [9:0] line0;
  logic [7:0] sy0;
  logic [8:0] sx0;

  assign in0   = (draw_y >= 10'd40) && (draw_y < 10'd440) && (draw_x < 10'd640);
  assign line0 = draw_y - 10'd40;
  assign sy0   = line0[8:1];
  assign sx0   = draw_x[9:1];
  assign scan_addr = {sy0, 8'd0} + {2'd0, sy0, 6'd0} + {7'd0, sx0};
  assign col_x     = sx0;

  logic [D-1:0] in_d, hs_d, vs_d, de_d;

  generate
    if (RC3D) begin : g_rc
      logic signed [9:0]  d1;
      logic               top1;
      logic [11:0]        h;
      logic [22:0]        tsc;
      logic [9:0]         absd;
      logic [7:0]         fb2, bg2;
      logic               wall2;
      logic signed [33:0] prod2;
      logic [5:0]         texx2;
      logic [2:0]         tid2;
      logic [1:0]         shade2;
      logic signed [33:0] ty_raw;
      logic [5:0]         ty;
      logic [7:0]         fb3, bg3;
      logic               wall3;
      logic [1:0]         shade3;

      assign h    = col_data[45:34];
      assign tsc  = col_data[33:11];
      assign absd = d1[9] ? 10'(-d1) : 10'(d1);

      always_ff @(posedge clk) begin
        d1    <= $signed({1'b0, sy0, 1'b0}) - 10'sd199;
        top1  <= (sy0 < 8'd100);

        fb2    <= scan_pix;
        bg2    <= top1 ? ceil_c : floor_c;
        wall2  <= (h != 12'd0) && ({2'd0, absd} < h);
        prod2  <= 34'(d1) * $signed({11'd0, tsc});
        texx2  <= col_data[10:5];
        tid2   <= col_data[4:2];
        shade2 <= col_data[1:0];

        fb3    <= fb2;
        bg3    <= bg2;
        wall3  <= wall2;
        shade3 <= shade2;
      end

      assign ty_raw   = 34'sd32 + (prod2 >>> 17);
      assign ty       = ty_raw[33] ? 6'd0 : (ty_raw > 34'sd63) ? 6'd63 : ty_raw[5:0];
      assign tex_addr = {tid2, ty, texx2};

      assign pal_idx = (rc_on && fb3 == 8'd0) ? (wall3 ? {shade3, tex_data} : bg3) : fb3;
    end else begin : g_plain
      assign tex_addr = 15'd0;
      assign pal_idx  = scan_pix;
    end
  endgenerate

  always_ff @(posedge clk) begin
    in_d <= {in_d[D-2:0], in0};
    hs_d <= {hs_d[D-2:0], hs_in};
    vs_d <= {vs_d[D-2:0], vs_in};
    de_d <= {de_d[D-2:0], de_in};
    if (rst) begin
      red   <= 8'd0;
      green <= 8'd0;
      blue  <= 8'd0;
    end else if (in_d[D-2]) begin
      red   <= {pal_rgb[17:12], pal_rgb[17:16]};
      green <= {pal_rgb[11:6],  pal_rgb[11:10]};
      blue  <= {pal_rgb[5:0],   pal_rgb[5:4]};
    end else begin
      red   <= 8'd0;
      green <= 8'd0;
      blue  <= 8'd0;
    end
  end

  assign hs_out = hs_d[D-1];
  assign vs_out = vs_d[D-1];
  assign de_out = de_d[D-1];

endmodule
