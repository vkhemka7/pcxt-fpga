module gpu_raster (
  input  logic               clk,
  input  logic               rst,
  input  logic               start,
  input  logic               op_tri,
  input  logic signed [11:0] x0, y0,
  input  logic signed [11:0] x1, y1,
  input  logic signed [11:0] x2, y2,
  input  logic [7:0]         color,
  input  logic               cull,
  input  logic               gouraud,
  input  logic               dither,
  input  logic [7:0]         s0, s1, s2,
  input  logic               textured,
  input  logic               transp,
  input  logic [7:0]         u0, v0, u1, v1, u2, v2,
  output logic [14:0]        tex_addr,
  output logic               tex_re,
  input  logic [7:0]         tex_q,
  input  logic               stall,
  output logic               busy,
  output logic               fb_we,
  output logic [15:0]        fb_addr,
  output logic [7:0]         fb_data
);
  // draws flat gouraud and textured triangles

  localparam logic signed [12:0] XMAX = 13'sd319;
  localparam logic signed [12:0] YMAX = 13'sd199;
  localparam int                 FRAC = 12;

  typedef enum logic [3:0] {S_IDLE, S_AREA, S_ORIENT, S_BOX, S_EDGE, S_RUN, S_CLEAR, S_NUM, S_DIV, S_LOAD} state_t;
  state_t state;

  logic signed [12:0] ax, ay, bx, by, cx, cy;
  logic [7:0]         col, sa, sb, sc;
  logic [7:0]         ua, va, ub, vb, uc, vc;
  logic               cul, gour, dith, tex, trn;
  logic [1:0]         ai;
  logic signed [26:0] area;
  logic signed [12:0] minx, maxx, miny, maxy;
  logic signed [12:0] dx0, dy0, dx1, dy1, dx2, dy2;
  logic signed [27:0] w0, w1, w2;
  logic signed [27:0] r0, r1, r2;
  logic signed [12:0] x, y;
  logic [15:0]        addr, row_addr;
  logic signed [49:0] g, gr, gdx, gdy;
  logic signed [49:0] gu, gur, gudx, gudy;
  logic signed [49:0] gv, gvr, gvdx, gvdy;

  logic signed [26:0] area_n;
  logic signed [12:0] lox, hix, loy, hiy, cminx, cmaxx, cminy, cmaxy;
  logic signed [27:0] w0_n, w1_n, w2_n;
  logic               in_tri;
  logic [15:0]        start_addr;
  logic signed [8:0]  sa9, sb9, sc9;
  logic signed [49:0] ns_n, nx_n, ny_n;

  function automatic logic signed [12:0] min3(input logic signed [12:0] a, b, c);
    min3 = (a < b) ? ((a < c) ? a : c) : ((b < c) ? b : c);
  endfunction
  function automatic logic signed [12:0] max3(input logic signed [12:0] a, b, c);
    max3 = (a > b) ? ((a > c) ? a : c) : ((b > c) ? b : c);
  endfunction
  function automatic logic [47:0] mag48(input logic signed [49:0] v);
    logic signed [49:0] t;
    t = v[49] ? -v : v;
    mag48 = t[47:0];
  endfunction

  function automatic logic [7:0] clamp8(input logic signed [49:0] a);
    if (a[49])           clamp8 = 8'd0;
    else if (|a[48:20])  clamp8 = 8'd255;
    else                 clamp8 = a[19:12];
  endfunction

  always_comb begin
    case (ai)
      2'd0:    begin sa9 = {1'b0, sa}; sb9 = {1'b0, sb}; sc9 = {1'b0, sc}; end
      2'd1:    begin sa9 = {1'b0, ua}; sb9 = {1'b0, ub}; sc9 = {1'b0, uc}; end
      default: begin sa9 = {1'b0, va}; sb9 = {1'b0, vb}; sc9 = {1'b0, vc}; end
    endcase
  end

  always_comb begin
    area_n = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
    lox    = min3(ax, bx, cx);
    hix    = max3(ax, bx, cx);
    loy    = min3(ay, by, cy);
    hiy    = max3(ay, by, cy);
    cminx  = (lox < 13'sd0) ? 13'sd0 : lox;
    cmaxx  = (hix > XMAX)   ? XMAX   : hix;
    cminy  = (loy < 13'sd0) ? 13'sd0 : loy;
    cmaxy  = (hiy > YMAX)   ? YMAX   : hiy;
    w0_n   = dx0 * (miny - by) - dy0 * (minx - bx);
    w1_n   = dx1 * (miny - cy) - dy1 * (minx - cx);
    w2_n   = dx2 * (miny - ay) - dy2 * (minx - ax);
    start_addr = {miny[7:0], 8'd0} + {2'd0, miny[7:0], 6'd0} + {7'd0, minx[8:0]};
    in_tri = !w0[27] && !w1[27] && !w2[27];
    ns_n   = (sa9 * w0 + sb9 * w1 + sc9 * w2) * 50'sd4096;
    nx_n   = -((sa9 * dy0 + sb9 * dy1 + sc9 * dy2) * 50'sd4096);
    ny_n   = (sa9 * dx0 + sb9 * dx1 + sc9 * dx2) * 50'sd4096;
  end

  logic [47:0] dn_s, dn_x, dn_y;
  logic [47:0] dq_s, dq_x, dq_y;
  logic [26:0] dr_s, dr_x, dr_y;
  logic        ng_s, ng_x, ng_y;
  logic [26:0] den;
  logic [5:0]  dcnt;
  logic [27:0] rs_s, rs_x, rs_y;

  logic signed [49:0] q_s, q_x, q_y;
  assign q_s  = ng_s ? -$signed({2'b00, dq_s}) : $signed({2'b00, dq_s});
  assign q_x  = ng_x ? -$signed({2'b00, dq_x}) : $signed({2'b00, dq_x});
  assign q_y  = ng_y ? -$signed({2'b00, dq_y}) : $signed({2'b00, dq_y});
  assign rs_s = {dr_s, dn_s[47]};
  assign rs_x = {dr_x, dn_x[47]};
  assign rs_y = {dr_y, dn_y[47]};

  logic [7:0] sh, tu, tv;
  logic [3:0] bay;
  logic [8:0] shd;
  logic [3:0] lvl;

  always_comb begin
    sh = clamp8(g);
    tu = clamp8(gu);
    tv = clamp8(gv);
    case ({y[1:0], x[1:0]})
      4'h0: bay = 4'd0;   4'h1: bay = 4'd8;   4'h2: bay = 4'd2;   4'h3: bay = 4'd10;
      4'h4: bay = 4'd12;  4'h5: bay = 4'd4;   4'h6: bay = 4'd14;  4'h7: bay = 4'd6;
      4'h8: bay = 4'd3;   4'h9: bay = 4'd11;  4'hA: bay = 4'd1;   4'hB: bay = 4'd9;
      4'hC: bay = 4'd15;  4'hD: bay = 4'd7;   4'hE: bay = 4'd13;  default: bay = 4'd5;
    endcase
    shd = {1'b0, sh} + (dith ? {5'd0, bay} : 9'd0);
    lvl = shd[8] ? 4'd15 : shd[7:4];
  end

  logic        p_we, p_tx;
  logic [15:0] p_addr;
  logic [7:0]  p_col, p_sh;
  logic [3:0]  p_bay;
  logic [11:0] tm;
  logic [7:0]  tcol;

  assign tex_addr = {tv[6:0], tu};
  assign tex_re   = !stall;

  always_ff @(posedge clk) begin
    if (rst) begin
      p_we <= 1'b0;
    end else if (!stall) begin
      p_we   <= (state == S_CLEAR) || (state == S_RUN && in_tri);
      p_tx   <= (state == S_RUN) && tex;
      p_addr <= addr;
      p_col  <= (gour && state == S_RUN) ? col + {4'd0, lvl} : col;
      p_sh   <= sh;
      p_bay  <= bay;
    end
  end

  always_comb begin
    tm   = {8'd0, tex_q[3:0]} * {4'd0, p_sh} + (dith ? {5'd0, p_bay, 3'd0} : 12'd0);
    tcol = !gour ? tex_q : {tex_q[7:4], (tm[11:7] > 5'd15) ? 4'd15 : tm[10:7]};
  end

  assign busy    = (state != S_IDLE) || p_we;
  assign fb_addr = p_addr;
  assign fb_data = p_tx ? tcol : p_col;
  assign fb_we   = p_we && !stall && !(p_tx && trn && tex_q == 8'd0);

  always_ff @(posedge clk) begin
    if (rst) begin
      state <= S_IDLE;
    end else begin
      case (state)
        S_IDLE: if (start) begin
          ax  <= x0;  ay <= y0;
          bx  <= x1;  by <= y1;
          cx  <= x2;  cy <= y2;
          col <= color;
          cul <= cull;
          gour <= gouraud;
          dith <= dither;
          tex <= textured;
          trn <= transp;
          sa  <= s0;  sb <= s1;  sc <= s2;
          ua  <= u0;  va <= v0;
          ub  <= u1;  vb <= v1;
          uc  <= u2;  vc <= v2;
          addr <= 16'd0;
          state <= op_tri ? S_AREA : S_CLEAR;
        end

        S_CLEAR: if (!stall) begin
          if (addr == 16'd63999) state <= S_IDLE;
          else                   addr  <= addr + 16'd1;
        end

        S_AREA: begin
          area  <= area_n;
          state <= S_ORIENT;
        end

        S_ORIENT: begin
          if (area == 27'sd0 || (area < 27'sd0 && cul)) state <= S_IDLE;
          else begin
            if (area < 27'sd0) begin
              bx <= cx;  by <= cy;  sb <= sc;  ub <= uc;  vb <= vc;
              cx <= bx;  cy <= by;  sc <= sb;  uc <= ub;  vc <= vb;
            end
            den   <= area[26] ? -area : area;
            state <= S_BOX;
          end
        end

        S_BOX: begin
          minx <= cminx;  maxx <= cmaxx;
          miny <= cminy;  maxy <= cmaxy;
          dx0 <= cx - bx;  dy0 <= cy - by;
          dx1 <= ax - cx;  dy1 <= ay - cy;
          dx2 <= bx - ax;  dy2 <= by - ay;
          if (cminx > cmaxx || cminy > cmaxy) state <= S_IDLE;
          else                                state <= S_EDGE;
        end

        S_EDGE: begin
          w0 <= w0_n;  w1 <= w1_n;  w2 <= w2_n;
          r0 <= w0_n;  r1 <= w1_n;  r2 <= w2_n;
          x  <= minx;
          y  <= miny;
          addr     <= start_addr;
          row_addr <= start_addr;
          ai    <= gour ? 2'd0 : 2'd1;
          state <= (gour || tex) ? S_NUM : S_RUN;
        end

        S_NUM: begin
          dn_s <= mag48(ns_n);  ng_s <= ns_n[49];
          dn_x <= mag48(nx_n);  ng_x <= nx_n[49];
          dn_y <= mag48(ny_n);  ng_y <= ny_n[49];
          dr_s <= '0;  dr_x <= '0;  dr_y <= '0;
          dcnt <= 6'd47;
          state <= S_DIV;
        end

        S_DIV: begin
          dn_s <= dn_s << 1;  dn_x <= dn_x << 1;  dn_y <= dn_y << 1;
          if (rs_s >= {1'b0, den}) begin dr_s <= 27'(rs_s - {1'b0, den}); dq_s <= {dq_s[46:0], 1'b1}; end
          else                     begin dr_s <= rs_s[26:0];              dq_s <= {dq_s[46:0], 1'b0}; end
          if (rs_x >= {1'b0, den}) begin dr_x <= 27'(rs_x - {1'b0, den}); dq_x <= {dq_x[46:0], 1'b1}; end
          else                     begin dr_x <= rs_x[26:0];              dq_x <= {dq_x[46:0], 1'b0}; end
          if (rs_y >= {1'b0, den}) begin dr_y <= 27'(rs_y - {1'b0, den}); dq_y <= {dq_y[46:0], 1'b1}; end
          else                     begin dr_y <= rs_y[26:0];              dq_y <= {dq_y[46:0], 1'b0}; end
          if (dcnt == 6'd0) state <= S_LOAD;
          dcnt <= dcnt - 6'd1;
        end

        S_LOAD: begin
          case (ai)
            2'd0: begin
              g    <= q_s;  gr  <= q_s;  gdx  <= q_x;  gdy  <= q_y;
            end
            2'd1: begin
              gu   <= q_s;  gur <= q_s;  gudx <= q_x;  gudy <= q_y;
            end
            default: begin
              gv   <= q_s;  gvr <= q_s;  gvdx <= q_x;  gvdy <= q_y;
            end
          endcase
          if (ai == 2'd2 || (ai == 2'd0 && !tex)) state <= S_RUN;
          else begin
            ai    <= ai + 2'd1;
            state <= S_NUM;
          end
        end

        S_RUN: if (!stall) begin
          if (x == maxx) begin
            if (y == maxy) state <= S_IDLE;
            else begin
              y  <= y + 13'sd1;
              x  <= minx;
              r0 <= r0 + dx0;  r1 <= r1 + dx1;  r2 <= r2 + dx2;
              w0 <= r0 + dx0;  w1 <= r1 + dx1;  w2 <= r2 + dx2;
              gr  <= gr + gdy;    g  <= gr + gdy;
              gur <= gur + gudy;  gu <= gur + gudy;
              gvr <= gvr + gvdy;  gv <= gvr + gvdy;
              row_addr <= row_addr + 16'd320;
              addr     <= row_addr + 16'd320;
            end
          end else begin
            x  <= x + 13'sd1;
            w0 <= w0 - dy0;  w1 <= w1 - dy1;  w2 <= w2 - dy2;
            g  <= g + gdx;
            gu <= gu + gudx;
            gv <= gv + gvdx;
            addr <= addr + 16'd1;
          end
        end

        default: state <= S_IDLE;
      endcase
    end
  end

endmodule
