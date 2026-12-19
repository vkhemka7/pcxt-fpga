module vga13 (
  input  logic        clk,
  input  logic        rst,
  input  logic [15:0] fb_addr,
  input  logic        fb_we,
  input  logic [7:0]  wdata,
  output logic [7:0]  fb_rdata,
  input  logic        io_sel,
  input  logic [3:0]  port,
  input  logic        rd_done,
  input  logic        wr_done,
  output logic [7:0]  io_rdata,
  output logic        mode13,
  input  logic [15:0] scan_addr,
  output logic [7:0]  scan_pix,
  input  logic [7:0]  pal_idx,
  output logic [17:0] pal_rgb,
  input  logic        cpu_fb,
  input  logic        gpu_we,
  input  logic [15:0] gpu_addr,
  input  logic [7:0]  gpu_data
);
  // vga mode 13h card with 64 kb framebuffer and palette

  logic [7:0] fb [0:65535];

  logic [15:0] p_addr;
  logic        p_we;
  logic [7:0]  p_data;
  assign p_addr = cpu_fb ? fb_addr : gpu_addr;
  assign p_we   = cpu_fb ? fb_we   : gpu_we;
  assign p_data = cpu_fb ? wdata   : gpu_data;

  always_ff @(posedge clk) begin
    if (p_we) fb[p_addr] <= p_data;
    fb_rdata <= fb[p_addr];
  end

  always_ff @(posedge clk) begin
    scan_pix <= fb[scan_addr];
  end

  logic [17:0] pal [0:255];

  initial begin
    pal[  0] = {6'd0, 6'd0, 6'd0};
    pal[  1] = {6'd0, 6'd0, 6'd42};
    pal[  2] = {6'd0, 6'd42, 6'd0};
    pal[  3] = {6'd0, 6'd42, 6'd42};
    pal[  4] = {6'd42, 6'd0, 6'd0};
    pal[  5] = {6'd42, 6'd0, 6'd42};
    pal[  6] = {6'd42, 6'd21, 6'd0};
    pal[  7] = {6'd42, 6'd42, 6'd42};
    pal[  8] = {6'd21, 6'd21, 6'd21};
    pal[  9] = {6'd21, 6'd21, 6'd63};
    pal[ 10] = {6'd21, 6'd63, 6'd21};
    pal[ 11] = {6'd21, 6'd63, 6'd63};
    pal[ 12] = {6'd63, 6'd21, 6'd21};
    pal[ 13] = {6'd63, 6'd21, 6'd63};
    pal[ 14] = {6'd63, 6'd63, 6'd21};
    pal[ 15] = {6'd63, 6'd63, 6'd63};
    pal[ 16] = {6'd0, 6'd0, 6'd0};
    pal[ 17] = {6'd0, 6'd0, 6'd0};
    pal[ 18] = {6'd0, 6'd0, 6'd0};
    pal[ 19] = {6'd0, 6'd0, 6'd0};
    pal[ 20] = {6'd1, 6'd1, 6'd1};
    pal[ 21] = {6'd1, 6'd1, 6'd1};
    pal[ 22] = {6'd1, 6'd1, 6'd1};
    pal[ 23] = {6'd1, 6'd1, 6'd1};
    pal[ 24] = {6'd2, 6'd2, 6'd2};
    pal[ 25] = {6'd2, 6'd2, 6'd2};
    pal[ 26] = {6'd2, 6'd2, 6'd2};
    pal[ 27] = {6'd2, 6'd2, 6'd2};
    pal[ 28] = {6'd3, 6'd3, 6'd3};
    pal[ 29] = {6'd3, 6'd3, 6'd3};
    pal[ 30] = {6'd3, 6'd3, 6'd3};
    pal[ 31] = {6'd3, 6'd3, 6'd3};
    pal[ 32] = {6'd4, 6'd4, 6'd4};
    pal[ 33] = {6'd4, 6'd4, 6'd4};
    pal[ 34] = {6'd4, 6'd4, 6'd4};
    pal[ 35] = {6'd5, 6'd5, 6'd5};
    pal[ 36] = {6'd5, 6'd5, 6'd5};
    pal[ 37] = {6'd5, 6'd5, 6'd5};
    pal[ 38] = {6'd5, 6'd5, 6'd5};
    pal[ 39] = {6'd6, 6'd6, 6'd6};
    pal[ 40] = {6'd6, 6'd6, 6'd6};
    pal[ 41] = {6'd6, 6'd6, 6'd6};
    pal[ 42] = {6'd6, 6'd6, 6'd6};
    pal[ 43] = {6'd7, 6'd7, 6'd7};
    pal[ 44] = {6'd7, 6'd7, 6'd7};
    pal[ 45] = {6'd7, 6'd7, 6'd7};
    pal[ 46] = {6'd7, 6'd7, 6'd7};
    pal[ 47] = {6'd8, 6'd8, 6'd8};
    pal[ 48] = {6'd8, 6'd8, 6'd8};
    pal[ 49] = {6'd8, 6'd8, 6'd8};
    pal[ 50] = {6'd8, 6'd8, 6'd8};
    pal[ 51] = {6'd9, 6'd9, 6'd9};
    pal[ 52] = {6'd9, 6'd9, 6'd9};
    pal[ 53] = {6'd9, 6'd9, 6'd9};
    pal[ 54] = {6'd10, 6'd10, 6'd10};
    pal[ 55] = {6'd10, 6'd10, 6'd10};
    pal[ 56] = {6'd10, 6'd10, 6'd10};
    pal[ 57] = {6'd10, 6'd10, 6'd10};
    pal[ 58] = {6'd11, 6'd11, 6'd11};
    pal[ 59] = {6'd11, 6'd11, 6'd11};
    pal[ 60] = {6'd11, 6'd11, 6'd11};
    pal[ 61] = {6'd11, 6'd11, 6'd11};
    pal[ 62] = {6'd12, 6'd12, 6'd12};
    pal[ 63] = {6'd12, 6'd12, 6'd12};
    pal[ 64] = {6'd12, 6'd12, 6'd12};
    pal[ 65] = {6'd12, 6'd12, 6'd12};
    pal[ 66] = {6'd13, 6'd13, 6'd13};
    pal[ 67] = {6'd13, 6'd13, 6'd13};
    pal[ 68] = {6'd13, 6'd13, 6'd13};
    pal[ 69] = {6'd13, 6'd13, 6'd13};
    pal[ 70] = {6'd14, 6'd14, 6'd14};
    pal[ 71] = {6'd14, 6'd14, 6'd14};
    pal[ 72] = {6'd14, 6'd14, 6'd14};
    pal[ 73] = {6'd15, 6'd15, 6'd15};
    pal[ 74] = {6'd15, 6'd15, 6'd15};
    pal[ 75] = {6'd15, 6'd15, 6'd15};
    pal[ 76] = {6'd15, 6'd15, 6'd15};
    pal[ 77] = {6'd16, 6'd16, 6'd16};
    pal[ 78] = {6'd16, 6'd16, 6'd16};
    pal[ 79] = {6'd16, 6'd16, 6'd16};
    pal[ 80] = {6'd16, 6'd16, 6'd16};
    pal[ 81] = {6'd17, 6'd17, 6'd17};
    pal[ 82] = {6'd17, 6'd17, 6'd17};
    pal[ 83] = {6'd17, 6'd17, 6'd17};
    pal[ 84] = {6'd17, 6'd17, 6'd17};
    pal[ 85] = {6'd18, 6'd18, 6'd18};
    pal[ 86] = {6'd18, 6'd18, 6'd18};
    pal[ 87] = {6'd18, 6'd18, 6'd18};
    pal[ 88] = {6'd18, 6'd18, 6'd18};
    pal[ 89] = {6'd19, 6'd19, 6'd19};
    pal[ 90] = {6'd19, 6'd19, 6'd19};
    pal[ 91] = {6'd19, 6'd19, 6'd19};
    pal[ 92] = {6'd20, 6'd20, 6'd20};
    pal[ 93] = {6'd20, 6'd20, 6'd20};
    pal[ 94] = {6'd20, 6'd20, 6'd20};
    pal[ 95] = {6'd20, 6'd20, 6'd20};
    pal[ 96] = {6'd21, 6'd21, 6'd21};
    pal[ 97] = {6'd21, 6'd21, 6'd21};
    pal[ 98] = {6'd21, 6'd21, 6'd21};
    pal[ 99] = {6'd21, 6'd21, 6'd21};
    pal[100] = {6'd22, 6'd22, 6'd22};
    pal[101] = {6'd22, 6'd22, 6'd22};
    pal[102] = {6'd22, 6'd22, 6'd22};
    pal[103] = {6'd22, 6'd22, 6'd22};
    pal[104] = {6'd23, 6'd23, 6'd23};
    pal[105] = {6'd23, 6'd23, 6'd23};
    pal[106] = {6'd23, 6'd23, 6'd23};
    pal[107] = {6'd23, 6'd23, 6'd23};
    pal[108] = {6'd24, 6'd24, 6'd24};
    pal[109] = {6'd24, 6'd24, 6'd24};
    pal[110] = {6'd24, 6'd24, 6'd24};
    pal[111] = {6'd25, 6'd25, 6'd25};
    pal[112] = {6'd25, 6'd25, 6'd25};
    pal[113] = {6'd25, 6'd25, 6'd25};
    pal[114] = {6'd25, 6'd25, 6'd25};
    pal[115] = {6'd26, 6'd26, 6'd26};
    pal[116] = {6'd26, 6'd26, 6'd26};
    pal[117] = {6'd26, 6'd26, 6'd26};
    pal[118] = {6'd26, 6'd26, 6'd26};
    pal[119] = {6'd27, 6'd27, 6'd27};
    pal[120] = {6'd27, 6'd27, 6'd27};
    pal[121] = {6'd27, 6'd27, 6'd27};
    pal[122] = {6'd27, 6'd27, 6'd27};
    pal[123] = {6'd28, 6'd28, 6'd28};
    pal[124] = {6'd28, 6'd28, 6'd28};
    pal[125] = {6'd28, 6'd28, 6'd28};
    pal[126] = {6'd28, 6'd28, 6'd28};
    pal[127] = {6'd29, 6'd29, 6'd29};
    pal[128] = {6'd29, 6'd29, 6'd29};
    pal[129] = {6'd29, 6'd29, 6'd29};
    pal[130] = {6'd30, 6'd30, 6'd30};
    pal[131] = {6'd30, 6'd30, 6'd30};
    pal[132] = {6'd30, 6'd30, 6'd30};
    pal[133] = {6'd30, 6'd30, 6'd30};
    pal[134] = {6'd31, 6'd31, 6'd31};
    pal[135] = {6'd31, 6'd31, 6'd31};
    pal[136] = {6'd31, 6'd31, 6'd31};
    pal[137] = {6'd31, 6'd31, 6'd31};
    pal[138] = {6'd32, 6'd32, 6'd32};
    pal[139] = {6'd32, 6'd32, 6'd32};
    pal[140] = {6'd32, 6'd32, 6'd32};
    pal[141] = {6'd32, 6'd32, 6'd32};
    pal[142] = {6'd33, 6'd33, 6'd33};
    pal[143] = {6'd33, 6'd33, 6'd33};
    pal[144] = {6'd33, 6'd33, 6'd33};
    pal[145] = {6'd34, 6'd34, 6'd34};
    pal[146] = {6'd34, 6'd34, 6'd34};
    pal[147] = {6'd34, 6'd34, 6'd34};
    pal[148] = {6'd34, 6'd34, 6'd34};
    pal[149] = {6'd35, 6'd35, 6'd35};
    pal[150] = {6'd35, 6'd35, 6'd35};
    pal[151] = {6'd35, 6'd35, 6'd35};
    pal[152] = {6'd35, 6'd35, 6'd35};
    pal[153] = {6'd36, 6'd36, 6'd36};
    pal[154] = {6'd36, 6'd36, 6'd36};
    pal[155] = {6'd36, 6'd36, 6'd36};
    pal[156] = {6'd36, 6'd36, 6'd36};
    pal[157] = {6'd37, 6'd37, 6'd37};
    pal[158] = {6'd37, 6'd37, 6'd37};
    pal[159] = {6'd37, 6'd37, 6'd37};
    pal[160] = {6'd37, 6'd37, 6'd37};
    pal[161] = {6'd38, 6'd38, 6'd38};
    pal[162] = {6'd38, 6'd38, 6'd38};
    pal[163] = {6'd38, 6'd38, 6'd38};
    pal[164] = {6'd39, 6'd39, 6'd39};
    pal[165] = {6'd39, 6'd39, 6'd39};
    pal[166] = {6'd39, 6'd39, 6'd39};
    pal[167] = {6'd39, 6'd39, 6'd39};
    pal[168] = {6'd40, 6'd40, 6'd40};
    pal[169] = {6'd40, 6'd40, 6'd40};
    pal[170] = {6'd40, 6'd40, 6'd40};
    pal[171] = {6'd40, 6'd40, 6'd40};
    pal[172] = {6'd41, 6'd41, 6'd41};
    pal[173] = {6'd41, 6'd41, 6'd41};
    pal[174] = {6'd41, 6'd41, 6'd41};
    pal[175] = {6'd41, 6'd41, 6'd41};
    pal[176] = {6'd42, 6'd42, 6'd42};
    pal[177] = {6'd42, 6'd42, 6'd42};
    pal[178] = {6'd42, 6'd42, 6'd42};
    pal[179] = {6'd42, 6'd42, 6'd42};
    pal[180] = {6'd43, 6'd43, 6'd43};
    pal[181] = {6'd43, 6'd43, 6'd43};
    pal[182] = {6'd43, 6'd43, 6'd43};
    pal[183] = {6'd44, 6'd44, 6'd44};
    pal[184] = {6'd44, 6'd44, 6'd44};
    pal[185] = {6'd44, 6'd44, 6'd44};
    pal[186] = {6'd44, 6'd44, 6'd44};
    pal[187] = {6'd45, 6'd45, 6'd45};
    pal[188] = {6'd45, 6'd45, 6'd45};
    pal[189] = {6'd45, 6'd45, 6'd45};
    pal[190] = {6'd45, 6'd45, 6'd45};
    pal[191] = {6'd46, 6'd46, 6'd46};
    pal[192] = {6'd46, 6'd46, 6'd46};
    pal[193] = {6'd46, 6'd46, 6'd46};
    pal[194] = {6'd46, 6'd46, 6'd46};
    pal[195] = {6'd47, 6'd47, 6'd47};
    pal[196] = {6'd47, 6'd47, 6'd47};
    pal[197] = {6'd47, 6'd47, 6'd47};
    pal[198] = {6'd47, 6'd47, 6'd47};
    pal[199] = {6'd48, 6'd48, 6'd48};
    pal[200] = {6'd48, 6'd48, 6'd48};
    pal[201] = {6'd48, 6'd48, 6'd48};
    pal[202] = {6'd49, 6'd49, 6'd49};
    pal[203] = {6'd49, 6'd49, 6'd49};
    pal[204] = {6'd49, 6'd49, 6'd49};
    pal[205] = {6'd49, 6'd49, 6'd49};
    pal[206] = {6'd50, 6'd50, 6'd50};
    pal[207] = {6'd50, 6'd50, 6'd50};
    pal[208] = {6'd50, 6'd50, 6'd50};
    pal[209] = {6'd50, 6'd50, 6'd50};
    pal[210] = {6'd51, 6'd51, 6'd51};
    pal[211] = {6'd51, 6'd51, 6'd51};
    pal[212] = {6'd51, 6'd51, 6'd51};
    pal[213] = {6'd51, 6'd51, 6'd51};
    pal[214] = {6'd52, 6'd52, 6'd52};
    pal[215] = {6'd52, 6'd52, 6'd52};
    pal[216] = {6'd52, 6'd52, 6'd52};
    pal[217] = {6'd52, 6'd52, 6'd52};
    pal[218] = {6'd53, 6'd53, 6'd53};
    pal[219] = {6'd53, 6'd53, 6'd53};
    pal[220] = {6'd53, 6'd53, 6'd53};
    pal[221] = {6'd54, 6'd54, 6'd54};
    pal[222] = {6'd54, 6'd54, 6'd54};
    pal[223] = {6'd54, 6'd54, 6'd54};
    pal[224] = {6'd54, 6'd54, 6'd54};
    pal[225] = {6'd55, 6'd55, 6'd55};
    pal[226] = {6'd55, 6'd55, 6'd55};
    pal[227] = {6'd55, 6'd55, 6'd55};
    pal[228] = {6'd55, 6'd55, 6'd55};
    pal[229] = {6'd56, 6'd56, 6'd56};
    pal[230] = {6'd56, 6'd56, 6'd56};
    pal[231] = {6'd56, 6'd56, 6'd56};
    pal[232] = {6'd56, 6'd56, 6'd56};
    pal[233] = {6'd57, 6'd57, 6'd57};
    pal[234] = {6'd57, 6'd57, 6'd57};
    pal[235] = {6'd57, 6'd57, 6'd57};
    pal[236] = {6'd57, 6'd57, 6'd57};
    pal[237] = {6'd58, 6'd58, 6'd58};
    pal[238] = {6'd58, 6'd58, 6'd58};
    pal[239] = {6'd58, 6'd58, 6'd58};
    pal[240] = {6'd59, 6'd59, 6'd59};
    pal[241] = {6'd59, 6'd59, 6'd59};
    pal[242] = {6'd59, 6'd59, 6'd59};
    pal[243] = {6'd59, 6'd59, 6'd59};
    pal[244] = {6'd60, 6'd60, 6'd60};
    pal[245] = {6'd60, 6'd60, 6'd60};
    pal[246] = {6'd60, 6'd60, 6'd60};
    pal[247] = {6'd60, 6'd60, 6'd60};
    pal[248] = {6'd61, 6'd61, 6'd61};
    pal[249] = {6'd61, 6'd61, 6'd61};
    pal[250] = {6'd61, 6'd61, 6'd61};
    pal[251] = {6'd61, 6'd61, 6'd61};
    pal[252] = {6'd62, 6'd62, 6'd62};
    pal[253] = {6'd62, 6'd62, 6'd62};
    pal[254] = {6'd62, 6'd62, 6'd62};
    pal[255] = {6'd63, 6'd63, 6'd63};
  end

  logic [7:0] w_idx, r_idx;
  logic [1:0] w_cmp, r_cmp;
  logic [5:0] w_r, w_g;
  logic       r_mode;
  logic [7:0] mask;
  logic [17:0] r_ent;

  assign r_ent = pal[r_idx];

  always_comb begin
    io_rdata = 8'hFF;
    if (io_sel) begin
      case (port)
        4'h3: io_rdata = mode13 ? 8'h13 : 8'h00;
        4'h6: io_rdata = mask;
        4'h7: io_rdata = r_mode ? 8'h03 : 8'h00;
        4'h8: io_rdata = w_idx;
        4'h9: case (r_cmp)
                2'd0:    io_rdata = {2'b00, r_ent[17:12]};
                2'd1:    io_rdata = {2'b00, r_ent[11:6]};
                default: io_rdata = {2'b00, r_ent[5:0]};
              endcase
        default: io_rdata = 8'hFF;
      endcase
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      mode13 <= 1'b0;
      w_idx  <= 8'd0;
      r_idx  <= 8'd0;
      w_cmp  <= 2'd0;
      r_cmp  <= 2'd0;
      r_mode <= 1'b0;
      mask   <= 8'hFF;
    end else if (io_sel && wr_done) begin
      case (port)
        4'h3: mode13 <= (wdata == 8'h13);
        4'h6: mask <= wdata;
        4'h7: begin r_idx <= wdata; r_cmp <= 2'd0; r_mode <= 1'b1; end
        4'h8: begin w_idx <= wdata; w_cmp <= 2'd0; r_mode <= 1'b0; end
        4'h9: begin
          case (w_cmp)
            2'd0: begin w_r <= wdata[5:0]; w_cmp <= 2'd1; end
            2'd1: begin w_g <= wdata[5:0]; w_cmp <= 2'd2; end
            default: begin
              w_idx <= w_idx + 8'd1;
              w_cmp <= 2'd0;
            end
          endcase
        end
        default: ;
      endcase
    end else if (io_sel && rd_done && port == 4'h9) begin
      if (r_cmp == 2'd2) begin
        r_cmp <= 2'd0;
        r_idx <= r_idx + 8'd1;
      end else begin
        r_cmp <= r_cmp + 2'd1;
      end
    end
  end

  logic pal_we;
  assign pal_we = !rst && io_sel && wr_done && (port == 4'h9) && (w_cmp == 2'd2);

  always_ff @(posedge clk) begin
    if (pal_we) pal[w_idx] <= {w_r, w_g, wdata[5:0]};
    pal_rgb <= pal[pal_idx];
  end

endmodule
