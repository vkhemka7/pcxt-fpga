module gpu #(
  parameter int TEX_VBITS = 7
)(
  input  logic        clk,
  input  logic        rst,
  input  logic        io_sel,
  input  logic [3:0]  port,
  input  logic        rd_done,
  input  logic        wr_done,
  input  logic [7:0]  wdata,
  output logic [7:0]  io_rdata,
  input  logic        scan_vblank,
  output logic        gpu_on,
  output logic        front_b,
  input  logic        a_stall,
  output logic        a_we,
  output logic [15:0] a_addr,
  output logic [7:0]  a_data,
  input  logic [15:0] scan_addr,
  output logic [7:0]  b_scan_pix,
  output logic [19:0] m_addr,
  output logic        m_rd,
  output logic        m_wr,
  output logic [7:0]  m_wdata,
  input  logic [7:0]  m_rdata,
  input  logic        m_ready
);
  // polygon gpu with a command fifo at 2c0h and two framebuffers

  logic [15:0] fifo [0:1023];
  logic [10:0] wptr, rptr;
  logic [10:0] used;
  logic        full, empty, half_free, push, pop;
  logic [7:0]  lo;
  logic [15:0] fq;

  assign used      = wptr - rptr;
  assign full      = (used == 11'd1024);
  assign empty     = (used == 11'd0);
  assign half_free = (used <= 11'd512);
  assign push      = io_sel && wr_done && (port == 4'h1) && !full;

  always_ff @(posedge clk) begin
    if (push) fifo[wptr[9:0]] <= {wdata, lo};
    if (pop)  fq <= fifo[rptr[9:0]];
  end

  typedef enum logic [3:0] {P_FETCH, P_DATA, P_RUN, P_FLIP, P_SET, P_MSTART, P_MESH, P_TWAIT,
                            P_DSTART, P_DWAIT} pstate_t;
  pstate_t     state;
  logic        is_op;
  logic [3:0]  argi, nargs;
  logic [7:0]  opc, flg;
  logic [15:0] args [0:11];
  logic [15:0] up_left;
  logic [13:0] up_addr;
  logic        up_tex;
  logic        is_tri, is_gtri, is_ttri, use_mesh;
  assign is_tri   = (opc == 8'h02);
  assign is_gtri  = (opc == 8'h04);
  assign is_ttri  = (opc == 8'h05);
  assign use_mesh = (state == P_MESH);

  logic [15:0] mmem [0:4095];
  logic [11:0] mm_raddr;
  logic [15:0] mm_q;
  logic        mm_we;
  assign mm_we = (state == P_DATA) && (up_left != 16'd0) && !up_tex;

  always_ff @(posedge clk) begin
    if (mm_we) mmem[up_addr[11:0]] <= fq;
    mm_q <= mmem[mm_raddr];
  end

  localparam int TW = TEX_VBITS + 7;
  logic [15:0] tmem [0:(1 << TW) - 1];
  logic [15:0] tq16;
  logic        tsel, tm_we, t_re;
  logic [14:0] t_addr;
  logic [7:0]  t_q;
  logic [14:0] r_taddr, d_taddr, d_twaddr;
  logic        r_tre, d_tre, d_twe, d_busy;
  logic [7:0]  d_twdata;
  logic [TW-1:0] tw_a;
  logic [15:0]   tw_d;
  logic [1:0]    tw_be;
  assign tm_we  = (state == P_DATA) && (up_left != 16'd0) && up_tex;
  assign t_addr = d_busy ? d_taddr : r_taddr;
  assign t_re   = d_busy ? d_tre : r_tre;

  always_comb begin
    tw_a  = up_addr[TW-1:0];
    tw_d  = fq;
    tw_be = 2'b00;
    if (tm_we) tw_be = 2'b11;
    else if (d_twe) begin
      tw_a  = d_twaddr[TW:1];
      tw_d  = {d_twdata, d_twdata};
      tw_be = d_twaddr[0] ? 2'b10 : 2'b01;
    end
  end

  always_ff @(posedge clk) begin
    if (tw_be[0]) tmem[tw_a][7:0]  <= tw_d[7:0];
    if (tw_be[1]) tmem[tw_a][15:8] <= tw_d[15:8];
    if (t_re) begin
      tq16 <= tmem[t_addr[TW:1]];
      tsel <= t_addr[0];
    end
  end
  assign t_q = tsel ? tq16[15:8] : tq16[7:0];

  logic signed [15:0] m00, m01, m02, tx, m10, m11, m12, ty, m20, m21, m22, tz, foc, cx, cy, lx, ly, lz;
  logic [7:0]         amb;
  logic [3:0]         zshift;

  logic               r_start, r_busy, r_we, r_stall, kick, drawing, p_start;
  logic [15:0]        r_addr;
  logic [7:0]         r_data;
  logic               m_start, m_busy, m_rstart, m_sent, m_kick;
  logic signed [11:0] mx0, my0, mx1, my1, mx2, my2;
  logic [7:0]         mbase, ms0, ms1, ms2, mu0, mv0, mu1, mv1, mu2, mv2;

  assign drawing = r_busy || kick;
  assign p_start = (state == P_RUN) && !drawing;
  assign r_start = p_start || m_rstart;

  gpu_raster u_raster (
    .clk     (clk),
    .rst     (rst),
    .start   (r_start),
    .op_tri  (use_mesh || is_tri || is_gtri || is_ttri),
    .x0      (use_mesh ? mx0 : args[0][11:0]),
    .y0      (use_mesh ? my0 : args[1][11:0]),
    .x1      (use_mesh ? mx1 : args[2][11:0]),
    .y1      (use_mesh ? my1 : args[3][11:0]),
    .x2      (use_mesh ? mx2 : args[4][11:0]),
    .y2      (use_mesh ? my2 : args[5][11:0]),
    .color   (use_mesh ? mbase : is_gtri ? args[7][15:8] : is_tri ? args[6][7:0] : is_ttri ? 8'd0 : args[0][7:0]),
    .cull    (flg[0]),
    .gouraud (use_mesh ? flg[2] : (is_gtri || (is_ttri && flg[2]))),
    .dither  (flg[1]),
    .s0      (use_mesh ? ms0 : is_ttri ? args[9][7:0]  : args[6][7:0]),
    .s1      (use_mesh ? ms1 : is_ttri ? args[9][15:8] : args[6][15:8]),
    .s2      (use_mesh ? ms2 : is_ttri ? args[10][7:0] : args[7][7:0]),
    .textured(use_mesh ? flg[4] : is_ttri),
    .transp  (use_mesh ? flg[5] : flg[3]),
    .u0      (use_mesh ? mu0 : args[6][7:0]),
    .v0      (use_mesh ? mv0 : args[6][15:8]),
    .u1      (use_mesh ? mu1 : args[7][7:0]),
    .v1      (use_mesh ? mv1 : args[7][15:8]),
    .u2      (use_mesh ? mu2 : args[8][7:0]),
    .v2      (use_mesh ? mv2 : args[8][15:8]),
    .tex_addr(r_taddr),
    .tex_re  (r_tre),
    .tex_q   (t_q),
    .stall   (r_stall),
    .busy    (r_busy),
    .fb_we   (r_we),
    .fb_addr (r_addr),
    .fb_data (r_data)
  );

  gpu_mesh u_mesh (
    .clk       (clk),
    .rst       (rst),
    .start     (m_start),
    .vbase     (args[0][11:0]),
    .nverts    (args[1][8:0]),
    .tbase     (args[2][11:0]),
    .ntris     (args[3][9:0]),
    .lit       (flg[2]),
    .tex       (flg[4]),
    .sort      (flg[3]),
    .zshift    (zshift),
    .m00 (m00), .m01 (m01), .m02 (m02), .tx (tx),
    .m10 (m10), .m11 (m11), .m12 (m12), .ty (ty),
    .m20 (m20), .m21 (m21), .m22 (m22), .tz (tz),
    .foc       (foc),
    .cx        (cx),
    .cy        (cy),
    .lx        (lx),
    .ly        (ly),
    .lz        (lz),
    .amb       (amb),
    .busy      (m_busy),
    .mm_addr   (mm_raddr),
    .mm_q      (mm_q),
    .r_start   (m_rstart),
    .rx0       (mx0),
    .ry0       (my0),
    .rx1       (mx1),
    .ry1       (my1),
    .rx2       (mx2),
    .ry2       (my2),
    .rbase     (mbase),
    .rs0       (ms0),
    .rs1       (ms1),
    .rs2       (ms2),
    .ru0       (mu0),
    .rv0       (mv0),
    .ru1       (mu1),
    .rv1       (mv1),
    .ru2       (mu2),
    .rv2       (mv2),
    .r_drawing (drawing),
    .tri_sent  (m_sent)
  );

  assign m_start = (state == P_MSTART);

  logic        d_start, d_fbwe;
  logic [15:0] d_fbaddr;
  logic [7:0]  d_fbdata;
  logic [15:0] dstride;
  assign d_start = (state == P_DSTART) && !drawing;

  gpu_doom u_doom (
    .clk      (clk),
    .rst      (rst),
    .start    (d_start),
    .op       (opc),
    .a0 (args[0]), .a1 (args[1]), .a2 (args[2]), .a3 (args[3]), .a4 (args[4]),
    .a5 (args[5]), .a6 (args[6]), .a7 (args[7]), .a8 (args[8]),
    .stride   (dstride),
    .busy     (d_busy),
    .m_addr   (m_addr),
    .m_rd     (m_rd),
    .m_wr     (m_wr),
    .m_wdata  (m_wdata),
    .m_rdata  (m_rdata),
    .m_ready  (m_ready),
    .t_addr   (d_taddr),
    .t_re     (d_tre),
    .t_q      (t_q),
    .t_we     (d_twe),
    .t_waddr  (d_twaddr),
    .t_wdata  (d_twdata),
    .fb_we    (d_fbwe),
    .fb_addr  (d_fbaddr),
    .fb_data  (d_fbdata),
    .fb_stall (front_b && a_stall)
  );

  logic        w_we;
  logic [15:0] w_addr;
  logic [7:0]  w_data;
  assign w_we    = r_we || d_fbwe;
  assign w_addr  = d_fbwe ? d_fbaddr : r_addr;
  assign w_data  = d_fbwe ? d_fbdata : r_data;
  assign r_stall = front_b && a_stall;
  assign a_we    = w_we && front_b;
  assign a_addr  = w_addr;
  assign a_data  = w_data;

  logic [7:0] bmem [0:65535];

  always_ff @(posedge clk) begin
    if (w_we && !front_b) bmem[w_addr] <= w_data;
    b_scan_pix <= bmem[scan_addr];
  end

  assign pop = (state == P_FETCH) && !empty;

  logic [7:0]  frames, tri_hi;
  logic [15:0] tris;
  logic        vb_q, ovf;

  always_ff @(posedge clk) begin
    kick   <= r_start;
    m_kick <= m_start;
    vb_q   <= scan_vblank;
    if (rst) begin
      state   <= P_FETCH;
      is_op   <= 1'b1;
      up_left <= 16'd0;
      up_tex  <= 1'b0;
      dstride <= 16'd240;
      wptr    <= '0;
      rptr    <= '0;
      front_b <= 1'b0;
      gpu_on  <= 1'b0;
      frames  <= 8'd0;
      tris    <= 16'd0;
      ovf     <= 1'b0;
      kick    <= 1'b0;
      m_kick  <= 1'b0;
      m00 <= 16'sd16384;  m01 <= 16'sd0;      m02 <= 16'sd0;      tx <= 16'sd0;
      m10 <= 16'sd0;      m11 <= 16'sd16384;  m12 <= 16'sd0;      ty <= 16'sd0;
      m20 <= 16'sd0;      m21 <= 16'sd0;      m22 <= 16'sd16384;  tz <= 16'sd256;
      foc <= 16'sd256;    cx  <= 16'sd160;    cy  <= 16'sd100;    zshift <= 4'd2;
      lx  <= 16'sd0;      ly  <= 16'sd0;      lz  <= 16'sd16384;  amb <= 8'd32;
    end else begin
      if (io_sel && wr_done && port == 4'h0) lo <= wdata;
      if (push) wptr <= wptr + 11'd1;
      if (io_sel && wr_done && port == 4'h1 && full) ovf <= 1'b1;
      if (io_sel && wr_done && port == 4'h2) ovf <= 1'b0;
      if (io_sel && wr_done && port == 4'h4) gpu_on <= wdata[0];
      if (io_sel && rd_done && port == 4'h6) tri_hi <= tris[15:8];
      if (scan_vblank && !vb_q) frames <= frames + 8'd1;
      if (pop) rptr <= rptr + 11'd1;
      if ((p_start && (is_tri || is_gtri || is_ttri)) || m_sent) tris <= tris + 16'd1;

      case (state)
        P_FETCH: if (!empty) state <= P_DATA;

        P_DATA: begin
          if (up_left != 16'd0) begin
            up_addr <= up_addr + 14'd1;
            up_left <= up_left - 16'd1;
            state   <= P_FETCH;
          end else if (is_op) begin
            opc  <= fq[7:0];
            flg  <= fq[15:8];
            argi <= 4'd0;
            state <= P_FETCH;
            case (fq[7:0])
              8'h01: begin nargs <= 4'd1;  is_op <= 1'b0; end
              8'h02: begin nargs <= 4'd7;  is_op <= 1'b0; end
              8'h04: begin nargs <= 4'd8;  is_op <= 1'b0; end
              8'h05: begin nargs <= 4'd11; is_op <= 1'b0; end
              8'h10: begin nargs <= 4'd2;  is_op <= 1'b0; end
              8'h11: begin nargs <= 4'd12; is_op <= 1'b0; end
              8'h12: begin nargs <= 4'd4;  is_op <= 1'b0; end
              8'h13: begin nargs <= 4'd4;  is_op <= 1'b0; end
              8'h14: begin nargs <= 4'd4;  is_op <= 1'b0; end
              8'h20: begin nargs <= 4'd2;  is_op <= 1'b0; end
              8'h30: begin nargs <= 4'd7;  is_op <= 1'b0; end
              8'h31: begin nargs <= 4'd9;  is_op <= 1'b0; end
              8'h32: begin nargs <= 4'd3;  is_op <= 1'b0; end
              8'h33: begin nargs <= 4'd6;  is_op <= 1'b0; end
              8'h34: begin nargs <= 4'd3;  is_op <= 1'b0; end
              8'h3F: begin nargs <= 4'd1;  is_op <= 1'b0; end
              8'h03: state <= P_FLIP;
              default: ;
            endcase
          end else begin
            args[argi] <= fq;
            if (argi == nargs - 4'd1) begin
              is_op <= 1'b1;
              case (opc)
                8'h10: begin up_addr <= {2'b00, args[0][11:0]}; up_left <= fq; up_tex <= 1'b0; state <= P_FETCH; end
                8'h20: begin up_addr <= args[0][13:0];          up_left <= fq; up_tex <= 1'b1; state <= P_TWAIT; end
                8'h11, 8'h12, 8'h13, 8'h3F: state <= P_SET;
                8'h14: state <= P_MSTART;
                8'h30, 8'h31, 8'h32, 8'h33, 8'h34: state <= P_DSTART;
                default: state <= P_RUN;
              endcase
            end else begin
              argi  <= argi + 4'd1;
              state <= P_FETCH;
            end
          end
        end

        P_RUN: if (!drawing) state <= P_FETCH;

        P_SET: begin
          case (opc)
            8'h11: begin
              m00 <= args[0];  m01 <= args[1];  m02 <= args[2];   tx <= args[3];
              m10 <= args[4];  m11 <= args[5];  m12 <= args[6];   ty <= args[7];
              m20 <= args[8];  m21 <= args[9];  m22 <= args[10];  tz <= args[11];
            end
            8'h12: begin foc <= args[0];  cx <= args[1];  cy <= args[2];  zshift <= args[3][3:0]; end
            8'h3F: dstride <= args[0];
            default: begin lx <= args[0];  ly <= args[1];  lz <= args[2];  amb <= args[3][7:0]; end
          endcase
          state <= P_FETCH;
        end

        P_MSTART: state <= P_MESH;

        P_MESH: if (!m_busy && !m_kick) state <= P_FETCH;

        P_TWAIT: if (!drawing) state <= P_FETCH;

        P_DSTART: if (!drawing) state <= P_DWAIT;

        P_DWAIT: if (!d_busy) state <= P_FETCH;

        P_FLIP: if (!drawing && scan_vblank) begin
          front_b <= !front_b;
          state   <= P_FETCH;
        end

        default: state <= P_FETCH;
      endcase
    end
  end

  logic busy;
  assign busy = !empty || (state != P_FETCH) || drawing || d_busy || (up_left != 16'd0);

  always_comb begin
    io_rdata = 8'hFF;
    if (io_sel) begin
      case (port)
        4'h2: io_rdata = {1'b0, ovf, half_free, front_b, (state == P_FLIP), empty, full, busy};
        4'h3: io_rdata = frames;
        4'h4: io_rdata = {7'd0, gpu_on};
        4'h6: io_rdata = tris[7:0];
        4'h7: io_rdata = tri_hi;
        default: io_rdata = 8'hFF;
      endcase
    end
  end

endmodule
