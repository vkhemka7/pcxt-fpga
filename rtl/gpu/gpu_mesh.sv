module gpu_mesh (
  input  logic               clk,
  input  logic               rst,
  input  logic               start,
  input  logic [11:0]        vbase,
  input  logic [8:0]         nverts,
  input  logic [11:0]        tbase,
  input  logic [9:0]         ntris,
  input  logic               lit,
  input  logic               tex,
  input  logic               sort,
  input  logic [3:0]         zshift,
  input  logic signed [15:0] m00, m01, m02, tx,
  input  logic signed [15:0] m10, m11, m12, ty,
  input  logic signed [15:0] m20, m21, m22, tz,
  input  logic signed [15:0] foc, cx, cy,
  input  logic signed [15:0] lx, ly, lz,
  input  logic [7:0]         amb,
  output logic               busy,
  output logic [11:0]        mm_addr,
  input  logic [15:0]        mm_q,
  output logic               r_start,
  output logic signed [11:0] rx0, ry0, rx1, ry1, rx2, ry2,
  output logic [7:0]         rbase, rs0, rs1, rs2,
  output logic [7:0]         ru0, rv0, ru1, rv1, ru2, rv2,
  input  logic               r_drawing,
  output logic               tri_sent
);
  // transforms lights sorts and draws a mesh

  localparam logic signed [23:0] NEAR = 24'sd8;

  typedef enum logic [4:0] {M_IDLE, M_VA, M_VD, M_MAC, M_PROJ, M_DIV, M_VWR,
                            M_TA, M_TD, M_V0, M_V1, M_V2, M_V3, M_GO,
                            M_HCLR, M_KEY, M_KINC, M_PFX0, M_PFX1, M_SC0, M_SC1, M_SC2, M_DR0, M_DR1} state_t;
  state_t state;

  typedef enum logic [1:0] {PH_DIRECT, PH_COUNT, PH_SORTED} phase_t;
  phase_t phase;

  logic [11:0]        addr;
  logic [8:0]         nv, vi;
  logic [9:0]         nt, ti;
  logic [11:0]        tb;
  logic               lt, srt, tex_r;
  logic [3:0]         zs;
  logic [2:0]         wk;
  logic signed [15:0] vw [0:5];

  assign mm_addr = addr;
  assign busy    = (state != M_IDLE);

  logic [4:0]         k;
  logic [1:0]         row, col;
  logic signed [17:0] ma;
  logic signed [15:0] mb;
  logic signed [39:0] acc, acc_n;
  logic signed [23:0] px, py, pz;
  logic signed [17:0] nx, ny, nz;
  logic signed [39:0] dot;

  always_comb begin
    ma = 18'sd0;
    mb = 16'sd0;
    if (k < 5'd18) begin
      case ({row, col})
        4'b00_00: ma = m00;  4'b00_01: ma = m01;  4'b00_10: ma = m02;
        4'b01_00: ma = m10;  4'b01_01: ma = m11;  4'b01_10: ma = m12;
        4'b10_00: ma = m20;  4'b10_01: ma = m21;  default:  ma = m22;
      endcase
      mb = vw[(k < 5'd9) ? {1'b0, col} : {1'b0, col} + 3'd3];
    end else begin
      case (col)
        2'd0:    begin ma = nx; mb = lx; end
        2'd1:    begin ma = ny; mb = ly; end
        default: begin ma = nz; mb = lz; end
      endcase
    end
    acc_n = ((col == 2'd0) ? 40'sd0 : acc) + ma * mb;
  end

  logic [39:0] dn_x, dn_y, dq_x, dq_y;
  logic [23:0] dr_x, dr_y, den;
  logic        ng_x, ng_y;
  logic [5:0]  dcnt;
  logic [24:0] rs_x, rs_y;
  logic signed [39:0] numx, numy;

  assign rs_x = {dr_x, dn_x[39]};
  assign rs_y = {dr_y, dn_y[39]};
  assign numx = px * foc;
  assign numy = py * foc;

  function automatic logic [39:0] mag40(input logic signed [39:0] v);
    logic signed [39:0] t;
    t = v[39] ? -v : v;
    mag40 = t;
  endfunction

  function automatic logic signed [11:0] sat12(input logic signed [41:0] v);
    if (v > 42'sd2047)       sat12 = 12'sd2047;
    else if (v < -42'sd2048) sat12 = -12'sd2048;
    else                     sat12 = v[11:0];
  endfunction

  logic signed [41:0] qx, qy, sxf, syf;
  logic signed [39:0] dneg;
  logic [16:0]        lshade;
  logic [7:0]         shade;
  logic [15:0]        z16;

  always_comb begin
    qx     = ng_x ? -$signed({2'b00, dq_x}) : $signed({2'b00, dq_x});
    qy     = ng_y ? -$signed({2'b00, dq_y}) : $signed({2'b00, dq_y});
    sxf    = cx + qx;
    syf    = cy - qy;
    dneg   = -dot;
    lshade = {9'd0, amb} + ((dneg > 40'sd0) ? 17'(dneg >>> 20) : 17'd0);
    shade  = !lt ? 8'd0 : (lshade > 17'd255) ? 8'd255 : lshade[7:0];
    z16    = (pz > 24'sd65535) ? 16'hFFFF : pz[15:0];
  end

  logic [48:0] vbuf [0:255];
  logic [48:0] vq;
  logic [7:0]  vra;
  logic        vwe;
  logic [48:0] vwd;
  logic [48:0] e0, e1, e2;
  logic [15:0] tw0, tw1;
  logic [15:0] tw2, tw3, tw4;

  initial begin
    for (int i = 0; i < 256; i++) vbuf[i] = 49'd0;
  end

  always_ff @(posedge clk) begin
    if (vwe) vbuf[vi[7:0]] <= vwd;
    vq <= vbuf[vra];
  end

  assign vwe = (state == M_VWR);
  assign vwd = (pz < NEAR) ? 49'd0 : {z16, 1'b1, shade, sat12(syf), sat12(sxf)};

  always_comb begin
    case (state)
      M_V0:    vra = tw0[7:0];
      M_V1:    vra = tw0[15:8];
      default: vra = tw1[7:0];
    endcase
  end

  logic [9:0]  hist [0:255];
  logic [9:0]  hq;
  logic [7:0]  hra;
  logic [8:0]  kmem [0:1023];
  logic [8:0]  kq;
  logic [9:0]  omem [0:1023];
  logic [9:0]  oq;
  logic [7:0]  hb, kk;
  logic [9:0]  run, nvalid, j;
  logic [17:0] zsum;
  logic [17:0] zkey;
  logic [7:0]  key_n;
  logic        tri_ok;

  assign tri_ok = e0[32] && e1[32] && e2[32];
  assign zsum   = {2'b00, e0[48:33]} + {2'b00, e1[48:33]} + {2'b00, e2[48:33]};
  assign zkey   = zsum >> zs;
  assign key_n  = (zkey > 18'd255) ? 8'd255 : zkey[7:0];

  always_comb begin
    case (state)
      M_KEY:   hra = key_n;
      M_PFX0:  hra = hb;
      M_SC1:   hra = kq[7:0];
      default: hra = kk;
    endcase
  end

  always_ff @(posedge clk) begin
    hq <= hist[hra];
    kq <= kmem[ti];
    oq <= omem[j];
    case (state)
      M_HCLR:  hist[hb] <= 10'd0;
      M_KINC:  if (tri_ok) hist[kk] <= hq + 10'd1;
      M_PFX1:  hist[hb] <= run;
      M_SC2:   hist[kk] <= hq + 10'd1;
      default: ;
    endcase
    if (state == M_KEY) kmem[ti] <= {tri_ok, key_n};
    if (state == M_SC2) omem[hq] <= ti;
  end

  assign r_start  = (state == M_GO) && tri_ok && !r_drawing;
  assign tri_sent = r_start;
  assign rx0 = e0[11:0];   assign ry0 = e0[23:12];  assign rs0 = e0[31:24];
  assign rx1 = e1[11:0];   assign ry1 = e1[23:12];  assign rs1 = e1[31:24];
  assign rx2 = e2[11:0];   assign ry2 = e2[23:12];  assign rs2 = e2[31:24];
  assign rbase = tw1[15:8];
  assign ru0 = tw2[7:0];   assign rv0 = tw2[15:8];
  assign ru1 = tw3[7:0];   assign rv1 = tw3[15:8];
  assign ru2 = tw4[7:0];   assign rv2 = tw4[15:8];

  always_ff @(posedge clk) begin
    if (rst) begin
      state <= M_IDLE;
    end else begin
      case (state)
        M_IDLE: if (start) begin
          addr <= (nverts == 9'd0) ? tbase : vbase;
          tb   <= tbase;
          nv   <= nverts;
          nt   <= ntris;
          lt   <= lit;
          tex_r <= tex;
          srt  <= sort;
          zs   <= zshift;
          vi   <= 9'd0;
          ti   <= 10'd0;
          wk   <= 3'd0;
          hb   <= 8'd0;
          phase <= sort ? PH_COUNT : PH_DIRECT;
          if (nverts != 9'd0)     state <= M_VA;
          else if (ntris == 10'd0) state <= M_IDLE;
          else                     state <= sort ? M_HCLR : M_TA;
        end

        M_VA: state <= M_VD;
        M_VD: begin
          vw[wk] <= mm_q;
          addr   <= addr + 12'd1;
          if (wk == (lt ? 3'd5 : 3'd2)) begin
            wk  <= 3'd0;
            k   <= 5'd0;
            row <= 2'd0;
            col <= 2'd0;
            state <= M_MAC;
          end else begin
            wk    <= wk + 3'd1;
            state <= M_VA;
          end
        end

        M_MAC: begin
          acc <= acc_n;
          if (col == 2'd2) begin
            if (k < 5'd9) begin
              case (row)
                2'd0:    px <= (acc_n >>> 14) + tx;
                2'd1:    py <= (acc_n >>> 14) + ty;
                default: pz <= (acc_n >>> 14) + tz;
              endcase
            end else if (k < 5'd18) begin
              case (row)
                2'd0:    nx <= acc_n >>> 14;
                2'd1:    ny <= acc_n >>> 14;
                default: nz <= acc_n >>> 14;
              endcase
            end else begin
              dot <= acc_n;
            end
            col <= 2'd0;
            row <= (row == 2'd2) ? 2'd0 : row + 2'd1;
          end else begin
            col <= col + 2'd1;
          end
          k <= k + 5'd1;
          if (k == (lt ? 5'd20 : 5'd8)) state <= M_PROJ;
        end

        M_PROJ: begin
          dn_x <= mag40(numx);  ng_x <= numx[39];
          dn_y <= mag40(numy);  ng_y <= numy[39];
          dr_x <= '0;  dr_y <= '0;
          den  <= pz[23:0];
          dcnt <= 6'd39;
          state <= (pz < NEAR) ? M_VWR : M_DIV;
        end

        M_DIV: begin
          dn_x <= dn_x << 1;  dn_y <= dn_y << 1;
          if (rs_x >= {1'b0, den}) begin dr_x <= 24'(rs_x - {1'b0, den}); dq_x <= {dq_x[38:0], 1'b1}; end
          else                     begin dr_x <= rs_x[23:0];              dq_x <= {dq_x[38:0], 1'b0}; end
          if (rs_y >= {1'b0, den}) begin dr_y <= 24'(rs_y - {1'b0, den}); dq_y <= {dq_y[38:0], 1'b1}; end
          else                     begin dr_y <= rs_y[23:0];              dq_y <= {dq_y[38:0], 1'b0}; end
          if (dcnt == 6'd0) state <= M_VWR;
          dcnt <= dcnt - 6'd1;
        end

        M_VWR: begin
          vi <= vi + 9'd1;
          if (vi + 9'd1 == nv) begin
            addr <= tb;
            if (nt == 10'd0) state <= M_IDLE;
            else             state <= srt ? M_HCLR : M_TA;
          end else begin
            state <= M_VA;
          end
        end

        M_HCLR: begin
          hb <= hb + 8'd1;
          if (hb == 8'd255) state <= M_TA;
        end

        M_TA: state <= M_TD;
        M_TD: begin
          addr <= addr + 12'd1;
          case (wk)
            3'd0: begin tw0 <= mm_q; wk <= 3'd1; state <= M_TA; end
            3'd1: begin
              tw1 <= mm_q;
              if (tex_r) begin wk <= 3'd2; state <= M_TA; end
              else    begin wk <= 3'd0; state <= M_V0; end
            end
            3'd2: begin tw2 <= mm_q; wk <= 3'd3; state <= M_TA; end
            3'd3: begin tw3 <= mm_q; wk <= 3'd4; state <= M_TA; end
            default: begin tw4 <= mm_q; wk <= 3'd0; state <= M_V0; end
          endcase
        end
        M_V0: state <= M_V1;
        M_V1: begin e0 <= vq; state <= M_V2; end
        M_V2: begin e1 <= vq; state <= M_V3; end
        M_V3: begin
          e2 <= vq;
          state <= (phase == PH_COUNT) ? M_KEY : M_GO;
        end

        M_GO: if (!tri_ok || !r_drawing) begin
          if (phase == PH_SORTED) begin
            j <= j + 10'd1;
            state <= (j + 10'd1 == nvalid) ? M_IDLE : M_DR0;
          end else begin
            ti <= ti + 10'd1;
            state <= (ti + 10'd1 == nt) ? M_IDLE : M_TA;
          end
        end

        M_KEY: begin
          kk    <= key_n;
          state <= M_KINC;
        end
        M_KINC: begin
          ti <= ti + 10'd1;
          if (ti + 10'd1 == nt) begin
            hb    <= 8'd255;
            run   <= 10'd0;
            state <= M_PFX0;
          end else begin
            state <= M_TA;
          end
        end

        M_PFX0: state <= M_PFX1;
        M_PFX1: begin
          run <= run + hq;
          if (hb == 8'd0) begin
            nvalid <= run + hq;
            ti     <= 10'd0;
            state  <= M_SC0;
          end else begin
            hb    <= hb - 8'd1;
            state <= M_PFX0;
          end
        end

        M_SC0: state <= M_SC1;
        M_SC1: begin
          kk <= kq[7:0];
          if (kq[8]) state <= M_SC2;
          else begin
            ti <= ti + 10'd1;
            if (ti + 10'd1 == nt) begin j <= 10'd0; state <= (nvalid == 10'd0) ? M_IDLE : M_DR0; end
            else state <= M_SC0;
          end
        end
        M_SC2: begin
          ti <= ti + 10'd1;
          if (ti + 10'd1 == nt) begin j <= 10'd0; state <= M_DR0; end
          else state <= M_SC0;
        end

        M_DR0: begin
          phase <= PH_SORTED;
          state <= M_DR1;
        end
        M_DR1: begin
          addr  <= tex_r ? tb + {oq, 2'b00} + {2'b00, oq}
                      : tb + {1'b0, oq, 1'b0};
          state <= M_TA;
        end

        default: state <= M_IDLE;
      endcase
    end
  end

endmodule
