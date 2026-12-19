module gpu_doom (
  input  logic        clk,
  input  logic        rst,
  input  logic        start,
  input  logic [7:0]  op,
  input  logic [15:0] a0, a1, a2, a3, a4, a5, a6, a7, a8,
  input  logic [15:0] stride,
  output logic        busy,
  output logic [19:0] m_addr,
  output logic        m_rd,
  output logic        m_wr,
  output logic [7:0]  m_wdata,
  input  logic [7:0]  m_rdata,
  input  logic        m_ready,
  output logic [14:0] t_addr,
  output logic        t_re,
  input  logic [7:0]  t_q,
  output logic        t_we,
  output logic [14:0] t_waddr,
  output logic [7:0]  t_wdata,
  output logic        fb_we,
  output logic [15:0] fb_addr,
  output logic [7:0]  fb_data,
  input  logic        fb_stall
);
  // draws doom walls floors and sprites for the cpu

  typedef enum logic [2:0] {D_IDLE, D_RD, D_CM, D_CMQ, D_WR, D_BW, D_TW} dstate_t;
  dstate_t     state;
  logic [7:0]  opr;
  logic [19:0] dest, src, srow;
  logic [15:0] cnt;
  logic [15:0] frac, fstep;
  logic [31:0] pos, pstep;
  logic [5:0]  cm;
  logic [7:0]  colour, texel;
  logic [15:0] width, x, sstride, drow;
  logic [14:0] k;

  logic is_col, is_span, is_fill, is_blit, is_cmap;
  assign is_col  = (opr == 8'h30);
  assign is_span = (opr == 8'h31);
  assign is_fill = (opr == 8'h32);
  assign is_blit = (opr == 8'h33);
  assign is_cmap = (opr == 8'h34);

  assign busy = (state != D_IDLE);

  always_comb begin
    m_rd    = (state == D_RD);
    m_wr    = (state == D_WR);
    m_wdata = colour;
    if (state == D_WR)  m_addr = dest;
    else if (is_col)    m_addr = src + {13'd0, frac[15:9]};
    else if (is_span)   m_addr = src + {8'd0, pos[15:10], pos[31:26]};
    else if (is_blit)   m_addr = srow + {4'd0, x};
    else                m_addr = src + {5'd0, k};
    t_re    = (state == D_CM);
    t_addr  = {1'b0, cm, texel};
    t_we    = (state == D_TW);
    t_waddr = k;
    t_wdata = texel;
    fb_we   = (state == D_BW) && !fb_stall;
    fb_addr = drow + x;
    fb_data = texel;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state <= D_IDLE;
      opr   <= 8'h00;
    end else begin
      case (state)
        D_IDLE: if (start) begin
          opr    <= op;
          dest   <= {a1[3:0], a0};
          cm     <= a1[13:8];
          colour <= a1[15:8];
          cnt    <= a2;
          src    <= {a4[3:0], a3};
          frac   <= a5;
          fstep  <= a6;
          pos    <= {a6, a5};
          pstep  <= {a8, a7};
          k      <= 15'd0;
          x      <= 16'd0;
          case (op)
            8'h30, 8'h31: state <= (a2 == 16'd0) ? D_IDLE : D_RD;
            8'h32:        state <= (a2 == 16'd0) ? D_IDLE : D_WR;
            8'h33: begin
              srow    <= {a1[3:0], a0};
              width   <= a2;
              cnt     <= a3;
              sstride <= a4;
              drow    <= a5;
              state   <= (a2 == 16'd0 || a3 == 16'd0) ? D_IDLE : D_RD;
            end
            8'h34: begin
              src   <= {a1[3:0], a0};
              cnt   <= (a2 > 16'd32768) ? 16'd32768 : a2;
              state <= (a2 == 16'd0) ? D_IDLE : D_RD;
            end
            default: state <= D_IDLE;
          endcase
        end

        D_RD: if (m_ready) begin
          texel <= m_rdata;
          state <= is_blit ? D_BW : is_cmap ? D_TW : D_CM;
        end

        D_CM:  state <= D_CMQ;
        D_CMQ: begin
          colour <= t_q;
          state  <= D_WR;
        end

        D_WR: if (m_ready) begin
          dest  <= dest + (is_span ? 20'd1 : {4'd0, stride});
          frac  <= frac + fstep;
          pos   <= pos + pstep;
          cnt   <= cnt - 16'd1;
          state <= (cnt == 16'd1) ? D_IDLE : is_fill ? D_WR : D_RD;
        end

        D_BW: if (!fb_stall) begin
          if (x == width - 16'd1) begin
            x     <= 16'd0;
            srow  <= srow + {4'd0, sstride};
            drow  <= drow + 16'd320;
            cnt   <= cnt - 16'd1;
            state <= (cnt == 16'd1) ? D_IDLE : D_RD;
          end else begin
            x     <= x + 16'd1;
            state <= D_RD;
          end
        end

        D_TW: begin
          k     <= k + 15'd1;
          cnt   <= cnt - 16'd1;
          state <= (cnt == 16'd1) ? D_IDLE : D_RD;
        end

        default: state <= D_IDLE;
      endcase
    end
  end

endmodule
