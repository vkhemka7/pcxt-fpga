module cpu8088_muldiv (
  input  logic        clk,
  input  logic        rst,
  input  logic        start,

  input  logic [1:0]  op,
  input  logic        w,

  input  logic [31:0] a,
  input  logic [15:0] b,
  input  logic        flip,

  output logic        done,
  output logic        err,
  output logic        ovf,

  output logic [15:0] res_lo,
  output logic [15:0] res_hi
);
  // multi clock multiply and divide

  typedef enum logic [1:0] {
    MD_IDLE = 2'd0,
    MD_RUN  = 2'd1,
    MD_FIX  = 2'd2,
    MD_DONE = 2'd3
  } md_state_t;

  md_state_t   state;
  logic [16:0] hi;
  logic [15:0] lo;
  logic [15:0] m;
  logic [4:0]  n;
  logic        is_div;
  logic        is_signed;
  logic        is_word;
  logic        neg_res;
  logic        neg_rem;

  logic        sgn;
  logic [15:0] mul_a, b_ext;
  logic        a_neg, b_neg;
  logic [15:0] mul_a_mag, b_mag;
  logic [31:0] dvd, dvd_mag;
  logic        dvd_neg;
  logic        start_err;

  always_comb begin
    sgn = op[0];

    if (w)        mul_a = a[15:0];
    else if (sgn) mul_a = {{8{a[7]}}, a[7:0]};
    else          mul_a = {8'h00, a[7:0]};

    if (w)        b_ext = b;
    else if (sgn) b_ext = {{8{b[7]}}, b[7:0]};
    else          b_ext = {8'h00, b[7:0]};

    a_neg     = sgn & mul_a[15];
    b_neg     = sgn & b_ext[15];
    mul_a_mag = a_neg ? (16'h0000 - mul_a) : mul_a;
    b_mag     = b_neg ? (16'h0000 - b_ext) : b_ext;

    if (w)        dvd = a;
    else if (sgn) dvd = {{16{a[15]}}, a[15:0]};
    else          dvd = {16'h0000, a[15:0]};

    dvd_neg = sgn & dvd[31];
    dvd_mag = dvd_neg ? (32'h0000_0000 - dvd) : dvd;

    start_err = (dvd_mag[31:16] >= b_mag);
  end

  logic [16:0] mul_sum;
  logic [16:0] div_sh;
  logic [17:0] div_dif;

  always_comb begin
    mul_sum = {1'b0, hi[15:0]} + (lo[0] ? {1'b0, m} : 17'h0);
    div_sh  = {hi[15:0], lo[15]};
    div_dif = {1'b0, div_sh} - {2'b00, m};
  end

  logic [31:0] prod, prod_fix;
  logic [15:0] quo, remn, quo_fix, rem_fix, quo_max;

  always_comb begin
    prod     = {hi[15:0], lo};
    prod_fix = neg_res ? (32'h0000_0000 - prod) : prod;

    quo      = lo;
    remn      = hi[15:0];
    quo_fix  = neg_res ? (16'h0000 - quo) : quo;
    rem_fix  = neg_rem ? (16'h0000 - remn) : remn;

    if (is_signed) quo_max = is_word ? 16'h7FFF : 16'h007F;
    else           quo_max = is_word ? 16'hFFFF : 16'h00FF;
  end

  assign done = (state == MD_DONE);

  always_ff @(posedge clk) begin
    if (rst) begin
      state     <= MD_IDLE;
      hi        <= 17'h0;
      lo        <= 16'h0;
      m         <= 16'h0;
      n         <= 5'd0;
      is_div    <= 1'b0;
      is_signed <= 1'b0;
      is_word   <= 1'b0;
      neg_res   <= 1'b0;
      neg_rem   <= 1'b0;
      err       <= 1'b0;
      ovf       <= 1'b0;
      res_lo    <= 16'h0;
      res_hi    <= 16'h0;
    end else begin
      case (state)
        MD_IDLE: begin
          if (start) begin
            is_div    <= op[1];
            is_signed <= op[0];
            is_word   <= w;
            n         <= 5'd16;
            err       <= 1'b0;
            ovf       <= 1'b0;
            m         <= b_mag;
            if (op[1]) begin
              hi      <= {1'b0, dvd_mag[31:16]};
              lo      <= dvd_mag[15:0];
              neg_res <= dvd_neg ^ b_neg ^ flip;
              neg_rem <= dvd_neg;

              if (start_err) begin
                err   <= 1'b1;
                state <= MD_DONE;
              end else begin
                state <= MD_RUN;
              end
            end else begin
              hi      <= 17'h0;
              lo      <= mul_a_mag;
              neg_res <= a_neg ^ b_neg;
              neg_rem <= 1'b0;
              state   <= MD_RUN;
            end
          end
        end

        MD_RUN: begin
          if (is_div) begin
            if (!div_dif[17]) begin
              hi <= div_dif[16:0];
              lo <= {lo[14:0], 1'b1};
            end else begin
              hi <= div_sh;
              lo <= {lo[14:0], 1'b0};
            end
          end else begin
            hi <= {1'b0, mul_sum[16:1]};
            lo <= {mul_sum[0], lo[15:1]};
          end
          n <= n - 5'd1;
          if (n == 5'd1) state <= MD_FIX;
        end

        MD_FIX: begin
          if (is_div) begin
            err <= (quo > quo_max);
            if (is_word) begin
              res_lo <= quo_fix;
              res_hi <= rem_fix;
            end else begin
              res_lo <= {rem_fix[7:0], quo_fix[7:0]};
              res_hi <= 16'h0000;
            end
          end else begin
            res_lo <= prod_fix[15:0];
            res_hi <= prod_fix[31:16];
            if (is_signed) begin
              ovf <= is_word ? (prod_fix[31:16] != {16{prod_fix[15]}})
                             : (prod_fix[15:8]  != {8{prod_fix[7]}});
            end else begin
              ovf <= is_word ? (prod_fix[31:16] != 16'h0000)
                             : (prod_fix[15:8]  != 8'h00);
            end
          end
          state <= MD_DONE;
        end

        default: begin
          state <= MD_IDLE;
        end
      endcase
    end
  end

endmodule
