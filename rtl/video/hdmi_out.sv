module hdmi_out (
  input  logic       pix_clk,
  input  logic       pix_clkx5,
  input  logic       rst,
  input  logic [7:0] red,
  input  logic [7:0] green,
  input  logic [7:0] blue,
  input  logic       hsync,
  input  logic       vsync,
  input  logic       vde,
  output logic       tmds_clk_p,
  output logic       tmds_clk_n,
  output logic [2:0] tmds_data_p,
  output logic [2:0] tmds_data_n
);
  // hdmi output from rgb

  logic [2:0] rst_sync;
  always_ff @(posedge pix_clk or posedge rst) begin
    if (rst) rst_sync <= 3'b111;
    else     rst_sync <= {rst_sync[1:0], 1'b0};
  end
  logic srst;
  assign srst = rst_sync[2];

  logic [9:0] sym_b, sym_g, sym_r;

  tmds_encoder u_enc_b (.clk(pix_clk), .rst(srst), .d(blue),           .c({vsync, hsync}), .de(vde), .q(sym_b));
  tmds_encoder u_enc_g (.clk(pix_clk), .rst(srst), .d(green),         .c(2'b00),          .de(vde), .q(sym_g));
  tmds_encoder u_enc_r (.clk(pix_clk), .rst(srst), .d(red),             .c(2'b00),          .de(vde), .q(sym_r));

  tmds_serializer u_ser_b (.clk_x5(pix_clkx5), .clk(pix_clk), .rst(srst), .d(sym_b),         .p(tmds_data_p[0]), .n(tmds_data_n[0]));
  tmds_serializer u_ser_g (.clk_x5(pix_clkx5), .clk(pix_clk), .rst(srst), .d(sym_g),         .p(tmds_data_p[1]), .n(tmds_data_n[1]));
  tmds_serializer u_ser_r (.clk_x5(pix_clkx5), .clk(pix_clk), .rst(srst), .d(sym_r),         .p(tmds_data_p[2]), .n(tmds_data_n[2]));
  tmds_serializer u_ser_c (.clk_x5(pix_clkx5), .clk(pix_clk), .rst(srst), .d(10'b0000011111), .p(tmds_clk_p),     .n(tmds_clk_n));

endmodule

module tmds_encoder (
  input  logic       clk,
  input  logic       rst,
  input  logic [7:0] d,
  input  logic [1:0] c,
  input  logic       de,
  output logic [9:0] q
);
  // tmds 8b10b encoder

  function automatic logic [3:0] ones(input logic [7:0] v);
    ones = 4'd0;
    for (int i = 0; i < 8; i++) ones = ones + v[i];
  endfunction

  logic [3:0]        n1d, n1q;
  logic              use_xnor;
  logic [8:0]        qm;
  logic signed [5:0] diff;
  logic signed [5:0] cnt, cnt_n;
  logic [9:0]        q_n;

  always_comb begin
    n1d      = ones(d);
    use_xnor = (n1d > 4'd4) || (n1d == 4'd4 && !d[0]);
    qm[0]    = d[0];
    for (int i = 1; i < 8; i++) qm[i] = use_xnor ? ~(qm[i-1] ^ d[i]) : (qm[i-1] ^ d[i]);
    qm[8]    = !use_xnor;
    n1q      = ones(qm[7:0]);
    diff     = $signed({1'b0, n1q, 1'b0}) - 6'sd8;

    if (!de) begin
      cnt_n = 6'sd0;
      case (c)
        2'b00:   q_n = 10'b1101010100;
        2'b01:   q_n = 10'b0010101011;
        2'b10:   q_n = 10'b0101010100;
        default: q_n = 10'b1010101011;
      endcase
    end else if (cnt == 6'sd0 || diff == 6'sd0) begin
      q_n   = {~qm[8], qm[8], (qm[8] ? qm[7:0] : ~qm[7:0])};
      cnt_n = qm[8] ? (cnt + diff) : (cnt - diff);
    end else if ((cnt > 6'sd0 && diff > 6'sd0) || (cnt < 6'sd0 && diff < 6'sd0)) begin
      q_n   = {1'b1, qm[8], ~qm[7:0]};
      cnt_n = cnt + (qm[8] ? 6'sd2 : 6'sd0) - diff;
    end else begin
      q_n   = {1'b0, qm[8], qm[7:0]};
      cnt_n = cnt - (qm[8] ? 6'sd0 : 6'sd2) + diff;
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      q   <= 10'b1101010100;
      cnt <= 6'sd0;
    end else begin
      q   <= q_n;
      cnt <= cnt_n;
    end
  end

endmodule

module tmds_serializer (
  input  logic       clk_x5,
  input  logic       clk,
  input  logic       rst,
  input  logic [9:0] d,
  output logic       p,
  output logic       n
);
  // 10 to 1 serializer for one tmds lane

  logic oq, shift1, shift2;

  OSERDESE2 #(
    .DATA_RATE_OQ   ("DDR"),
    .DATA_RATE_TQ   ("SDR"),
    .DATA_WIDTH     (10),
    .SERDES_MODE    ("MASTER"),
    .TRISTATE_WIDTH (1),
    .TBYTE_CTL      ("FALSE"),
    .TBYTE_SRC      ("FALSE")
  ) u_master (
    .OQ (oq), .OFB (), .TQ (), .TFB (), .SHIFTOUT1 (), .SHIFTOUT2 (), .TBYTEOUT (),
    .CLK (clk_x5), .CLKDIV (clk), .RST (rst), .OCE (1'b1),
    .D1 (d[0]), .D2 (d[1]), .D3 (d[2]), .D4 (d[3]), .D5 (d[4]), .D6 (d[5]), .D7 (d[6]), .D8 (d[7]),
    .SHIFTIN1 (shift1), .SHIFTIN2 (shift2),
    .T1 (1'b0), .T2 (1'b0), .T3 (1'b0), .T4 (1'b0), .TBYTEIN (1'b0), .TCE (1'b0)
  );

  OSERDESE2 #(
    .DATA_RATE_OQ   ("DDR"),
    .DATA_RATE_TQ   ("SDR"),
    .DATA_WIDTH     (10),
    .SERDES_MODE    ("SLAVE"),
    .TRISTATE_WIDTH (1),
    .TBYTE_CTL      ("FALSE"),
    .TBYTE_SRC      ("FALSE")
  ) u_slave (
    .OQ (), .OFB (), .TQ (), .TFB (), .SHIFTOUT1 (shift1), .SHIFTOUT2 (shift2), .TBYTEOUT (),
    .CLK (clk_x5), .CLKDIV (clk), .RST (rst), .OCE (1'b1),
    .D1 (1'b0), .D2 (1'b0), .D3 (d[8]), .D4 (d[9]), .D5 (1'b0), .D6 (1'b0), .D7 (1'b0), .D8 (1'b0),
    .SHIFTIN1 (1'b0), .SHIFTIN2 (1'b0),
    .T1 (1'b0), .T2 (1'b0), .T3 (1'b0), .T4 (1'b0), .TBYTEIN (1'b0), .TCE (1'b0)
  );

  OBUFDS u_obuf (.I (oq), .O (p), .OB (n));

endmodule
