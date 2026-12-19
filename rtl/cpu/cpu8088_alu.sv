module cpu8088_alu
  import cpu8088_pkg::*;
(
  input  alu_op_t     op,
  input  logic        w,
  input  logic [15:0] a,
  input  logic [15:0] b,
  input  logic [15:0] flags_in,
  output logic [15:0] res,
  output logic [15:0] flags_out
);
  // add sub logic shifts and decimal adjusts

  logic [15:0] am, bm;
  logic        a_msb;
  logic        cin, ain;
  logic [15:0] x, y;
  logic        ci;
  logic [16:0] sum, dif;
  logic [15:0] r;
  logic        r_msb;
  logic        cf, pf, af, zf, sf, ovf;
  logic        szp;
  logic        szp_byte;
  logic [7:0]  al, ah, al_n, ah_n;
  logic        lo_adj, hi_adj;

  always_comb begin
    cin   = flags_in[F_CF];
    ain   = flags_in[F_AF];
    cf    = flags_in[F_CF];
    pf    = flags_in[F_PF];
    af    = flags_in[F_AF];
    zf    = flags_in[F_ZF];
    sf    = flags_in[F_SF];
    ovf   = flags_in[F_OF];

    am    = w ? a : {8'h00, a[7:0]};
    bm    = w ? b : {8'h00, b[7:0]};
    a_msb = w ? a[15] : a[7];

    x        = am;
    y        = bm;
    ci       = 1'b0;
    sum      = 17'h0;
    dif      = 17'h0;
    r        = am;
    szp      = 1'b0;
    szp_byte = 1'b0;
    al       = a[7:0];
    ah       = a[15:8];
    al_n     = a[7:0];
    ah_n     = a[15:8];
    lo_adj   = 1'b0;
    hi_adj   = 1'b0;

    case (op)
      ALU_ADD, ALU_ADC, ALU_INC: begin
        y   = (op == ALU_INC) ? 16'h0001 : bm;
        ci  = (op == ALU_ADC) ? cin : 1'b0;
        sum = {1'b0, x} + {1'b0, y} + {16'h0000, ci};
        r   = w ? sum[15:0] : {8'h00, sum[7:0]};
        af  = x[4] ^ y[4] ^ sum[4];
        ovf = w ? ((x[15] == y[15]) & (sum[15] != x[15]))
                : ((x[7]  == y[7])  & (sum[7]  != x[7]));
        if (op != ALU_INC) cf = w ? sum[16] : sum[8];
        szp = 1'b1;
      end

      ALU_SUB, ALU_SBB, ALU_CMP, ALU_DEC, ALU_NEG: begin
        x   = (op == ALU_NEG) ? 16'h0000 : am;
        y   = (op == ALU_NEG) ? am : ((op == ALU_DEC) ? 16'h0001 : bm);
        ci  = (op == ALU_SBB) ? cin : 1'b0;
        dif = {1'b0, x} - {1'b0, y} - {16'h0000, ci};
        r   = w ? dif[15:0] : {8'h00, dif[7:0]};
        af  = x[4] ^ y[4] ^ dif[4];
        ovf = w ? ((x[15] != y[15]) & (dif[15] != x[15]))
                : ((x[7]  != y[7])  & (dif[7]  != x[7]));
        if (op != ALU_DEC) cf = w ? dif[16] : dif[8];
        szp = 1'b1;
      end

      ALU_AND, ALU_TEST: begin
        r = am & bm;  cf = 1'b0;  ovf = 1'b0;  af = 1'b0;  szp = 1'b1;
      end
      ALU_OR: begin
        r = am | bm;  cf = 1'b0;  ovf = 1'b0;  af = 1'b0;  szp = 1'b1;
      end
      ALU_XOR: begin
        r = am ^ bm;  cf = 1'b0;  ovf = 1'b0;  af = 1'b0;  szp = 1'b1;
      end
      ALU_NOT: begin
        r = w ? ~am : {8'h00, ~am[7:0]};
      end

      ALU_ROL: begin
        r   = w ? {am[14:0], am[15]} : {8'h00, am[6:0], am[7]};
        cf  = a_msb;
        ovf = (w ? r[15] : r[7]) ^ a_msb;
      end

      ALU_ROR: begin
        r   = w ? {am[0], am[15:1]} : {8'h00, am[0], am[7:1]};
        cf  = am[0];
        ovf = w ? (r[15] ^ r[14]) : (r[7] ^ r[6]);
      end

      ALU_RCL: begin
        r   = w ? {am[14:0], cin} : {8'h00, am[6:0], cin};
        cf  = a_msb;
        ovf = (w ? r[15] : r[7]) ^ a_msb;
      end

      ALU_RCR: begin
        r   = w ? {cin, am[15:1]} : {8'h00, cin, am[7:1]};
        cf  = am[0];
        ovf = w ? (r[15] ^ r[14]) : (r[7] ^ r[6]);
      end

      ALU_SHL: begin
        r   = w ? {am[14:0], 1'b0} : {8'h00, am[6:0], 1'b0};
        cf  = a_msb;
        ovf = (w ? r[15] : r[7]) ^ a_msb;
        af  = am[3];
        szp = 1'b1;
      end

      ALU_SHR: begin
        r   = w ? {1'b0, am[15:1]} : {8'h00, 1'b0, am[7:1]};
        cf  = am[0];
        ovf = a_msb;
        af  = 1'b0;
        szp = 1'b1;
      end

      ALU_SAR: begin
        r   = w ? {am[15], am[15:1]} : {8'h00, am[7], am[7:1]};
        cf  = am[0];
        ovf = 1'b0;
        af  = 1'b0;
        szp = 1'b1;
      end

      ALU_SETMO: begin
        r   = w ? 16'hFFFF : 16'h00FF;
        cf  = 1'b0;  ovf = 1'b0;  af = 1'b0;  szp = 1'b1;
      end

      ALU_DAA, ALU_DAS: begin
        lo_adj = (al[3:0] > 4'd9) | ain;
        hi_adj = (al > (ain ? 8'h9F : 8'h99)) | cin;
        if (op == ALU_DAA)
          al_n = al + (lo_adj ? 8'h06 : 8'h00) + (hi_adj ? 8'h60 : 8'h00);
        else
          al_n = al - (lo_adj ? 8'h06 : 8'h00) - (hi_adj ? 8'h60 : 8'h00);
        r   = {8'h00, al_n};
        af  = lo_adj;
        cf  = hi_adj;
        szp = 1'b1;
        szp_byte = 1'b1;
      end

      ALU_AAA, ALU_AAS: begin
        lo_adj = (al[3:0] > 4'd9) | ain;
        if (op == ALU_AAA) begin
          al_n = lo_adj ? (al + 8'h06) : al;
          ah_n = lo_adj ? (ah + 8'h01) : ah;
        end else begin
          al_n = lo_adj ? (al - 8'h06) : al;
          ah_n = lo_adj ? (ah - 8'h01) : ah;
        end
        r  = {ah_n, 4'h0, al_n[3:0]};
        af = lo_adj;
        cf = lo_adj;
      end

      default: begin
        r = am;
      end
    endcase

    r_msb  = (w & ~szp_byte) ? r[15] : r[7];
    if (szp) begin
      sf = r_msb;
      zf = (w & ~szp_byte) ? (r == 16'h0000) : (r[7:0] == 8'h00);
      pf = ~(^r[7:0]);
    end

    res = r;

    flags_out        = flags_in;
    flags_out[F_CF]  = cf;
    flags_out[F_PF]  = pf;
    flags_out[F_AF]  = af;
    flags_out[F_ZF]  = zf;
    flags_out[F_SF]  = sf;
    flags_out[F_OF]  = ovf;
  end

endmodule
