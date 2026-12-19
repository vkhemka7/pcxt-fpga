module opl2
  import opl2_rom_pkg::*;
#(
  parameter int SAMPLE_CLKS = 503,
  parameter int TIMER_CLKS  = 2000
) (
  input  logic               clk,
  input  logic               rst,
  input  logic               io_sel,
  input  logic               port0,
  input  logic               rd_done,
  input  logic               wr_done,
  input  logic [7:0]         wdata,
  output logic [7:0]         io_rdata,
  output logic signed [15:0] sample,
  output logic               sample_stb,
  output logic               busy
);
  // adlib fm synth at 388h

  localparam logic [1:0] ATT = 2'd0, DEC = 2'd1, SUS = 2'd2, REL = 2'd3;

  logic [7:0]  regs [0:255];
  logic [7:0]  ra, rq;
  logic        rwe;
  logic [7:0]  rwa, rwd;
  logic [7:0]  addr_r;
  logic        wse, nts;
  logic [7:0]  rbd;
  logic [7:0]  r2, r3;
  logic        st1, st2, mk1, mk2;
  logic        t1f, t2f;
  logic [$clog2(TIMER_CLKS)-1:0] pre;
  logic [1:0]  pre2;
  logic [7:0]  cnt1, cnt2;

  always_ff @(posedge clk) if (rwe) regs[rwa] <= rwd;
  assign rq = regs[ra];

  logic cpu_wr;
  assign cpu_wr   = io_sel && wr_done && port0;
  assign io_rdata = {t1f | t2f, t1f, t2f, 5'b00110};

  logic [19:0]        ph_m [0:17];
  logic [8:0]         en_m [0:17];
  logic [1:0]         sg_m [0:17];
  logic [14:0]        ea_m [0:17];
  logic               ko_m [0:17];
  logic signed [13:0] fb0_m [0:8];
  logic signed [13:0] fb1_m [0:8];

  typedef enum logic [1:0] {S_CLR, S_IDLE, S_SLOT, S_MIX} state_t;
  state_t      state;
  logic [7:0]  clr;
  logic [4:0]  s;
  logic [3:0]  ch;
  logic        op;
  logic [3:0]  st;
  logic [4:0]  off;
  logic [$clog2(SAMPLE_CLKS)-1:0] sclk;
  logic [15:0] scnt;
  logic [7:0]  am_pos;
  logic [22:0] noise;
  logic signed [19:0] mix;

  assign ch = 4'(s >> 1);
  assign op = s[0];
  always_comb begin
    case (ch)
      4'd0: off = 5'd0;   4'd1: off = 5'd1;   4'd2: off = 5'd2;
      4'd3: off = 5'd8;   4'd4: off = 5'd9;   4'd5: off = 5'd10;
      4'd6: off = 5'd16;  4'd7: off = 5'd17;  default: off = 5'd18;
    endcase
    if (op) off = off + 5'd3;
  end

  always_comb begin
    case (st)
      4'd0:    ra = 8'h20 + 8'(off);
      4'd1:    ra = 8'h40 + 8'(off);
      4'd2:    ra = 8'h60 + 8'(off);
      4'd3:    ra = 8'h80 + 8'(off);
      4'd4:    ra = 8'hE0 + 8'(off);
      4'd5:    ra = 8'hA0 + 8'(ch);
      4'd6:    ra = 8'hB0 + 8'(ch);
      default: ra = 8'hC0 + 8'(ch);
    endcase
  end

  logic [7:0]  r20, r40, r60, r80, re0, ra0, rb0, rc0;
  logic [19:0] ph;
  logic [8:0]  en;
  logic [1:0]  sg;
  logic [14:0] ea;
  logic        ko;
  logic signed [13:0] f0, f1, mod_out, out;
  logic [7:0]  kslatt;
  logic [8:0]  att;
  logic [9:0]  idx;
  logic [1:0]  ws;
  logic [17:0] fsh;
  logic [4:0]  mtv;
  logic [5:0]  rate;
  logic [17:0] einc;
  logic [12:0] lg;
  logic        zero, neg;
  logic [21:0] inc;
  logic [18:0] tot;
  logic [3:0]  n;
  logic        hhbit;

  logic [9:0]  fnum;
  logic [2:0]  blk, fbv;
  logic        cnt, rhy, dam, dvb, drum, rh, kdrum, k;
  logic [7:0]  amv, am_t;
  logic [6:0]  kdiff;
  logic [5:0]  ksl_base, kv;
  logic [9:0]  att_sum;
  logic signed [14:0] fbsum;
  logic signed [14:0] pm;
  logic [9:0]  p;
  logic [9:0]  idx_c;
  logic [2:0]  vd_d;
  logic signed [11:0] vd;
  logic [10:0] f;
  logic [3:0]  ksrn, rof, rr4;
  logic [6:0]  rate_sum;
  logic [5:0]  rate_c;
  logic [7:0]  i8;
  logic [11:0] mant;
  logic [11:0] mag;
  logic [11:0] dec;
  logic [8:0]  e_new, sl;
  logic [1:0]  sg_new;
  logic signed [19:0] contrib, a20, b20;

  assign fnum  = {rb0[1:0], ra0};
  assign blk   = rb0[4:2];
  assign fbv   = rc0[3:1];
  assign cnt   = rc0[0];
  assign dam   = rbd[7];
  assign dvb   = rbd[6];
  assign rhy   = rbd[5];
  assign drum  = rhy && (ch >= 4'd6);
  assign rh    = rhy && (ch >= 4'd7);

  always_comb begin
    case (s)
      5'd12, 5'd13: kdrum = rbd[4];
      5'd14:        kdrum = rbd[0];
      5'd15:        kdrum = rbd[3];
      5'd16:        kdrum = rbd[2];
      default:      kdrum = rbd[1];
    endcase
    k = rb0[5] || (drum && kdrum);

    am_t = (am_pos < 8'd105) ? am_pos : 8'd209 - am_pos;
    amv  = dam ? (am_t >> 2) : (am_t >> 4);

    ksl_base = kslt(fnum[9:6]);
    kdiff    = {1'b0, ksl_base} - {1'b0, ~blk, 3'b000};
    kv       = kdiff[6] ? 6'd0 : kdiff[5:0];

    att_sum = 10'(en) + 10'({r40[5:0], 2'b00}) + 10'(kslatt) + (r20[7] ? 10'(amv) : 10'd0);

    p     = ph[19:10];
    fbsum = {f0[13], f0} + {f1[13], f1};
    pm    = (fbv == 3'd0) ? 15'sd0 : (fbsum >>> (4'd9 - {1'b0, fbv}));
    if (rh && s == 5'd14)      idx_c = {noise[0], 9'h0C0};
    else if (rh && s == 5'd15) idx_c = p ^ {noise[0], 9'd0};
    else if (rh && s == 5'd16) idx_c = p;
    else if (rh && s == 5'd17) idx_c = {p[9] ^ hhbit, 9'h100};
    else if (!op)              idx_c = p + pm[9:0];
    else                       idx_c = p + (cnt ? 10'd0 : mod_out[9:0]);

    vd_d = dvb ? fnum[9:7] : {1'b0, fnum[9:8]};
    case (scnt[12:10])
      3'd1, 3'd3: vd = 12'(vd_d >> 1);
      3'd2:       vd = 12'(vd_d);
      3'd5, 3'd7: vd = -12'(vd_d >> 1);
      3'd6:       vd = -12'(vd_d);
      default:    vd = 12'sd0;
    endcase
    if (!r20[6]) vd = 12'sd0;
    f = 11'({2'b00, fnum} + vd);

    ksrn = {blk, nts ? fnum[8] : fnum[9]};
    rof  = r20[4] ? ksrn : (ksrn >> 2);
    case (sg)
      ATT:     rr4 = r60[7:4];
      DEC:     rr4 = r60[3:0];
      SUS:     rr4 = r20[5] ? 4'd0 : r80[3:0];
      default: rr4 = r80[3:0];
    endcase
    rate_sum = {1'b0, rr4, 2'b00} + 7'(rof);
    rate_c   = (rr4 == 4'd0) ? 6'd0 : (rate_sum > 7'd63) ? 6'd63 : rate_sum[5:0];

    i8   = idx[8] ? ~idx[7:0] : idx[7:0];
    mant = {1'b0, (11'(expo(~lg[7:0])) + 11'd1024)} << 1;
    mag  = mant >> lg[12:8];

    dec = ((12'(en) * 12'(n)) >> 3) + 12'(n);
    sl  = (r80[7:4] == 4'd15) ? 9'd496 : {1'b0, r80[7:4], 4'b0000};
    if (sg == ATT) begin
      if (rate >= 6'd60)       e_new = 9'd0;
      else if (n != 4'd0)      e_new = (dec >= 12'(en)) ? 9'd0 : en - dec[8:0];
      else                     e_new = en;
      sg_new = (e_new == 9'd0) ? DEC : ATT;
    end else begin
      e_new  = (10'(en) + 10'(n) > 10'd511) ? 9'd511 : en + 9'(n);
      sg_new = (sg == DEC && e_new >= sl) ? SUS : sg;
    end

    a20 = {{6{mod_out[13]}}, mod_out};
    b20 = {{6{out[13]}}, out};
    if (rh)                 contrib = (a20 + b20) <<< 1;
    else if (drum)          contrib = cnt ? (a20 + b20) <<< 1 : b20 <<< 1;
    else                    contrib = cnt ? a20 + b20 : b20;
  end

  always_ff @(posedge clk) begin
    sample_stb <= 1'b0;
    rwe        <= 1'b0;

    if (io_sel && wr_done && !port0) addr_r <= wdata;
    if (cpu_wr && state != S_CLR) begin
      if (!(addr_r == 8'h04 && wdata[7])) begin
        rwe <= 1'b1;
        rwa <= addr_r;
        rwd <= wdata;
      end
      case (addr_r)
        8'h01: wse <= wdata[5];
        8'h02: r2  <= wdata;
        8'h03: r3  <= wdata;
        8'h08: nts <= wdata[6];
        8'hBD: rbd <= wdata;
        default: ;
      endcase
    end
    if (pre == TIMER_CLKS - 1) begin
      pre  <= '0;
      pre2 <= pre2 + 2'd1;
      if (st1) begin
        if (cnt1 == 8'hFF) begin
          cnt1 <= r2;
          if (!mk1) t1f <= 1'b1;
        end else cnt1 <= cnt1 + 8'd1;
      end
      if (pre2 == 2'd3 && st2) begin
        if (cnt2 == 8'hFF) begin
          cnt2 <= r3;
          if (!mk2) t2f <= 1'b1;
        end else cnt2 <= cnt2 + 8'd1;
      end
    end else begin
      pre <= pre + 1'b1;
    end
    if (cpu_wr && addr_r == 8'h04) begin
      if (wdata[7]) begin
        t1f <= 1'b0;
        t2f <= 1'b0;
      end else begin
        st1 <= wdata[0];
        st2 <= wdata[1];
        mk2 <= wdata[5];
        mk1 <= wdata[6];
        if (wdata[0]) cnt1 <= r2;
        if (wdata[1]) cnt2 <= r3;
      end
    end

    sclk <= (sclk == SAMPLE_CLKS - 1) ? '0 : sclk + 1'b1;

    case (state)
      S_CLR: begin
        rwe <= 1'b1;
        rwa <= clr;
        rwd <= 8'h00;
        if (clr < 8'd18) begin
          ph_m[clr[4:0]] <= '0;
          en_m[clr[4:0]] <= 9'd511;
          sg_m[clr[4:0]] <= REL;
          ea_m[clr[4:0]] <= '0;
          ko_m[clr[4:0]] <= 1'b0;
        end
        if (clr < 8'd9) begin
          fb0_m[clr[3:0]] <= '0;
          fb1_m[clr[3:0]] <= '0;
        end
        clr  <= clr + 8'd1;
        sclk <= '0;
        if (clr == 8'hFF) state <= S_IDLE;
      end

      S_IDLE: begin
        if (sclk == SAMPLE_CLKS - 1) begin
          state <= S_SLOT;
          s     <= 5'd0;
          st    <= 4'd0;
          mix   <= '0;
          hhbit <= 1'b0;
        end
      end

      S_SLOT: begin
        st <= st + 4'd1;
        case (st)
          4'd0: begin
            r20 <= rq;
            ph  <= ph_m[s];
            en  <= en_m[s];
            sg  <= sg_m[s];
            ea  <= ea_m[s];
            ko  <= ko_m[s];
            f0  <= fb0_m[ch];
            f1  <= fb1_m[ch];
          end
          4'd1: r40 <= rq;
          4'd2: r60 <= rq;
          4'd3: r80 <= rq;
          4'd4: re0 <= rq;
          4'd5: ra0 <= rq;
          4'd6: rb0 <= rq;
          4'd7: rc0 <= rq;
          4'd8: begin
            if (k && !ko) begin
              sg <= ATT;
              ph <= '0;
            end else if (!k && ko) begin
              sg <= REL;
            end
            ko <= k;
            case (r40[7:6])
              2'd0: kslatt <= 8'd0;
              2'd1: kslatt <= {1'b0, kv, 1'b0};
              2'd2: kslatt <= {2'b00, kv};
              default: kslatt <= {kv, 2'b00};
            endcase
          end
          4'd9: begin
            att  <= (att_sum > 10'd511) ? 9'd511 : att_sum[8:0];
            idx  <= idx_c;
            if (rhy && s == 5'd14) hhbit <= p[9];
            ws   <= wse ? re0[1:0] : 2'd0;
            fsh  <= 18'(f) << blk;
            mtv  <= mt(r20[3:0]);
            rate <= rate_c;
            einc <= (rr4 == 4'd0) ? 18'd0 : (18'(3'd4 + {1'b0, rate_c[1:0]}) << rate_c[5:2]);
          end
          4'd10: begin
            lg   <= 13'(logsin(i8)) + {1'b0, att, 3'b000};
            zero <= (ws == 2'd1 && idx[9]) || (ws == 2'd3 && idx[8]);
            neg  <= idx[9] && ws == 2'd0;
            inc  <= 22'((23'(fsh) * 23'(mtv)) >> 1);
            tot  <= 19'(ea) + 19'(einc);
          end
          4'd11: begin
            out <= zero ? 14'sd0 : neg ? -$signed({2'b00, mag}) : $signed({2'b00, mag});
            ph  <= ph + inc[19:0];
            n   <= 4'(tot[18:15]);
            ea  <= tot[14:0];
          end
          default: begin
            if (!op) begin
              if (!rh) begin
                fb1_m[ch] <= f0;
                fb0_m[ch] <= out;
              end
              mod_out <= out;
            end else begin
              mix <= mix + contrib;
            end
            ph_m[s] <= ph;
            en_m[s] <= e_new;
            sg_m[s] <= sg_new;
            ea_m[s] <= ea;
            ko_m[s] <= ko;
            st      <= 4'd0;
            if (s == 5'd17) state <= S_MIX;
            else            s     <= s + 5'd1;
          end
        endcase
      end

      default: begin
        sample     <= (mix > 20'sd32767) ? 16'sd32767 : (mix < -20'sd32768) ? -16'sd32768 : mix[15:0];
        sample_stb <= 1'b1;
        scnt       <= scnt + 16'd1;
        if (scnt[5:0] == 6'd63) am_pos <= (am_pos == 8'd209) ? 8'd0 : am_pos + 8'd1;
        noise      <= {noise[21:0], noise[22] ^ noise[17]};
        state      <= S_IDLE;
      end
    endcase

    if (rst) begin
      state  <= S_CLR;
      clr    <= 8'd0;
      addr_r <= 8'd0;
      wse    <= 1'b0;
      nts    <= 1'b0;
      rbd    <= 8'd0;
      r2     <= 8'd0;
      r3     <= 8'd0;
      st1    <= 1'b0;
      st2    <= 1'b0;
      mk1    <= 1'b0;
      mk2    <= 1'b0;
      t1f    <= 1'b0;
      t2f    <= 1'b0;
      pre    <= '0;
      pre2   <= 2'd0;
      cnt1   <= 8'd0;
      cnt2   <= 8'd0;
      scnt   <= 16'd0;
      am_pos <= 8'd0;
      noise  <= 23'd1;
      sample <= 16'sd0;
      s      <= 5'd0;
      st     <= 4'd0;
    end
  end

  assign busy = (state != S_IDLE);

endmodule
