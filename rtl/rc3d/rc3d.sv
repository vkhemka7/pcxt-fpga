module rc3d (
  input  logic        clk,
  input  logic        rst,
  input  logic        io_sel,
  input  logic [3:0]  port,
  input  logic        rd_done,
  input  logic        wr_done,
  input  logic [7:0]  wdata,
  output logic [7:0]  io_rdata,
  input  logic        vs,
  output logic        rc_on,
  output logic [7:0]  ceil_c,
  output logic [7:0]  floor_c,
  input  logic [8:0]  col_x,
  output logic [45:0] col_data,
  input  logic [14:0] tex_addr,
  output logic [5:0]  tex_data
);
  // raycasting 3d engine at 2a0h

  logic [15:0] sh_px, sh_py;
  logic [9:0]  sh_ang;
  logic [15:0] cm_px, cm_py;
  logic [9:0]  cm_ang;
  logic [9:0]  map_a;
  logic        frame_par;
  logic        busy;
  logic [3:0]  map_rd_cpu;

  always_comb begin
    io_rdata = 8'hFF;
    if (io_sel) begin
      case (port)
        4'h0: io_rdata = sh_px[7:0];
        4'h1: io_rdata = sh_px[15:8];
        4'h2: io_rdata = sh_py[7:0];
        4'h3: io_rdata = sh_py[15:8];
        4'h4: io_rdata = sh_ang[7:0];
        4'h5: io_rdata = {6'd0, sh_ang[9:8]};
        4'h6: io_rdata = {7'd0, rc_on};
        4'h7: io_rdata = ceil_c;
        4'h8: io_rdata = floor_c;
        4'h9: io_rdata = map_a[7:0];
        4'hA: io_rdata = {6'd0, map_a[9:8]};
        4'hB: io_rdata = {4'd0, map_rd_cpu};
        4'hC: io_rdata = {6'd0, busy, frame_par};
        default: io_rdata = 8'hFF;
      endcase
    end
  end

  logic map_we;
  assign map_we = io_sel && wr_done && (port == 4'hB);

  always_ff @(posedge clk) begin
    if (rst) begin
      sh_px <= {8'd2, 8'd128};  sh_py <= {8'd2, 8'd128};  sh_ang <= 10'd128;
      cm_px <= {8'd2, 8'd128};  cm_py <= {8'd2, 8'd128};  cm_ang <= 10'd128;
      rc_on <= 1'b0;
      ceil_c <= 8'd145;
      floor_c <= 8'd74;
      map_a <= 10'd0;
    end else if (io_sel && wr_done) begin
      case (port)
        4'h0: sh_px[7:0]  <= wdata;
        4'h1: sh_px[15:8] <= wdata;
        4'h2: sh_py[7:0]  <= wdata;
        4'h3: sh_py[15:8] <= wdata;
        4'h4: sh_ang[7:0] <= wdata;
        4'h5: sh_ang[9:8] <= wdata[1:0];
        4'h6: rc_on       <= wdata[0];
        4'h7: ceil_c      <= wdata;
        4'h8: floor_c     <= wdata;
        4'h9: map_a[7:0]  <= wdata;
        4'hA: map_a[9:8]  <= wdata[1:0];
        4'hB: map_a       <= map_a + 10'd1;
        4'hD: begin cm_px <= sh_px; cm_py <= sh_py; cm_ang <= sh_ang; end
        default: ;
      endcase
    end
  end

  logic [9:0] map_ra;
  logic [3:0] tile;

  rc_map u_map (
    .clk (clk), .we (map_we), .waddr (map_a), .wdata (wdata[3:0]),
    .raddr_a (map_ra), .rdata_a (tile), .raddr_b (map_a), .rdata_b (map_rd_cpu)
  );

  logic [9:0]         sin_a;
  logic signed [15:0] sin_q;
  rc_sin u_sin (.a (sin_a), .s (sin_q));

  rc_tex u_tex (.clk (clk), .addr (tex_addr), .data (tex_data));

  logic        front;
  logic        col_we;
  logic [8:0]  col_wx;
  logic [45:0] col_wd;
  logic [45:0] colmem [0:1023];

  always_ff @(posedge clk) begin
    if (col_we) colmem[{!front, col_wx}] <= col_wd;
    col_data <= colmem[{front, col_x}];
  end

  logic vs_q, fstart;
  always_ff @(posedge clk) vs_q <= vs;
  assign fstart = vs_q && !vs;

  always_ff @(posedge clk) begin
    if (rst) begin
      front     <= 1'b0;
      frame_par <= 1'b0;
    end else if (fstart) begin
      front     <= !front;
      frame_par <= !frame_par;
    end
  end

  logic        dv_go;
  logic [31:0] dv_n, dv_q;
  logic [23:0] dv_d;
  logic        dv_busy, dv_done;
  logic [24:0] dv_r, dv_rs;
  logic [5:0]  dv_cnt;

  assign dv_rs = {dv_r[23:0], dv_q[31]};

  always_ff @(posedge clk) begin
    dv_done <= 1'b0;
    if (rst) begin
      dv_busy <= 1'b0;
    end else if (dv_go) begin
      dv_r    <= 25'd0;
      dv_q    <= dv_n;
      dv_cnt  <= 6'd32;
      dv_busy <= 1'b1;
    end else if (dv_busy) begin
      if (dv_rs >= {1'b0, dv_d}) begin
        dv_r <= dv_rs - {1'b0, dv_d};
        dv_q <= {dv_q[30:0], 1'b1};
      end else begin
        dv_r <= dv_rs;
        dv_q <= {dv_q[30:0], 1'b0};
      end
      dv_cnt <= dv_cnt - 6'd1;
      if (dv_cnt == 6'd1) begin
        dv_busy <= 1'b0;
        dv_done <= 1'b1;
      end
    end
  end

  localparam logic [23:0] MAXD = 24'hFFFFFF;

  typedef enum logic [4:0] {
    E_IDLE, E_SIN, E_COS, E_PLANE, E_SETUP, E_COL, E_ABS, E_DX, E_DY, E_SIDE,
    E_STEP, E_CHK, E_PERP, E_DH, E_WALL, E_TEXX, E_DT, E_WRITE, E_NEXT
  } est_t;
  est_t est;

  logic [15:0]        px, py;
  logic [9:0]         ang;
  logic signed [15:0] dxr, dyr;
  logic signed [16:0] plx, ply;
  logic signed [31:0] accx, accy;
  logic signed [31:0] stpx, stpy;
  logic [8:0]         x;
  logic signed [16:0] rdx, rdy;
  logic [23:0]        ddx, ddy, sdx, sdy;
  logic [4:0]         mx, my;
  logic               side;
  logic [6:0]         steps;
  logic [3:0]         tile_r;
  logic [23:0]        perp;
  logic [11:0]        h;
  logic signed [31:0] wall;
  logic [1:0]         shade;
  logic [5:0]         texx;
  logic [22:0]        tsc;

  logic signed [31:0] p_plx, p_ply, p_stx, p_sty;
  logic [15:0]        ax_c, ay_c;
  logic [32:0]        p_sdx, p_sdy;
  logic [24:0]        n_sdx, n_sdy;
  logic signed [41:0] p_wall;
  logic [23:0]        perp_raw, perp_c;
  logic [6:0]         shade_raw;

  assign p_plx = (32'sd10813 * -32'(dyr)) >>> 14;
  assign p_ply = (32'sd10813 *  32'(dxr)) >>> 14;
  assign p_stx = (32'(plx) * 32'sd1638) >>> 10;
  assign p_sty = (32'(ply) * 32'sd1638) >>> 10;
  assign ax_c  = (rdx == 17'sd0) ? 16'd1 : rdx[16] ? 16'(-rdx) : 16'(rdx);
  assign ay_c  = (rdy == 17'sd0) ? 16'd1 : rdy[16] ? 16'(-rdy) : 16'(rdy);
  assign p_sdx = (rdx[16] ? {25'd0, px[7:0]} : 33'd256 - {25'd0, px[7:0]}) * {9'd0, ddx};
  assign p_sdy = (rdy[16] ? {25'd0, py[7:0]} : 33'd256 - {25'd0, py[7:0]}) * {9'd0, ddy};
  assign n_sdx = {1'b0, sdx} + {1'b0, ddx};
  assign n_sdy = {1'b0, sdy} + {1'b0, ddy};
  assign perp_raw  = side ? (sdy - ddy) : (sdx - ddx);
  assign perp_c    = (perp_raw < 24'd64) ? 24'd64 : perp_raw;
  assign p_wall    = $signed({18'd0, perp}) * (side ? 42'(rdx) : 42'(rdy));
  assign shade_raw = {1'b0, perp[23:18]} + {6'd0, side};
  assign map_ra    = {my, mx};
  assign sin_a     = (est == E_SIN) ? ang : ang + 10'd256;

  function automatic logic [23:0] sat24(input logic [32:0] v);
    sat24 = (v > 33'(MAXD)) ? MAXD : v[23:0];
  endfunction

  always_ff @(posedge clk) begin
    col_we <= 1'b0;
    dv_go  <= 1'b0;
    if (rst) begin
      est  <= E_IDLE;
      busy <= 1'b0;
    end else if (fstart) begin
      px   <= cm_px;
      py   <= cm_py;
      ang  <= cm_ang;
      busy <= 1'b1;
      est  <= E_SIN;
    end else begin
      case (est)
        E_IDLE: ;

        E_SIN: begin dyr <= sin_q; est <= E_COS; end
        E_COS: begin dxr <= sin_q; est <= E_PLANE; end

        E_PLANE: begin
          plx <= p_plx[16:0];
          ply <= p_ply[16:0];
          est <= E_SETUP;
        end

        E_SETUP: begin
          accx <= (32'(dxr) - 32'(plx)) <<< 8;
          accy <= (32'(dyr) - 32'(ply)) <<< 8;
          stpx <= p_stx;
          stpy <= p_sty;
          x    <= 9'd0;
          est  <= E_COL;
        end

        E_COL: begin
          rdx <= 17'(accx >>> 8);
          rdy <= 17'(accy >>> 8);
          est <= E_ABS;
        end

        E_ABS: begin
          dv_go <= 1'b1;
          dv_n  <= 32'h4000_0000;
          dv_d  <= {8'd0, ax_c};
          est   <= E_DX;
        end

        E_DX: if (dv_done) begin
          ddx   <= sat24({1'b0, dv_q});
          dv_go <= 1'b1;
          dv_n  <= 32'h4000_0000;
          dv_d  <= {8'd0, ay_c};
          est   <= E_DY;
        end

        E_DY: if (dv_done) begin
          ddy <= sat24({1'b0, dv_q});
          est <= E_SIDE;
        end

        E_SIDE: begin
          sdx   <= sat24({8'd0, p_sdx[32:8]});
          sdy   <= sat24({8'd0, p_sdy[32:8]});
          mx    <= px[12:8];
          my    <= py[12:8];
          steps <= 7'd0;
          est   <= E_STEP;
        end

        E_STEP: begin
          if (steps == 7'd64) begin
            col_we <= 1'b1;
            col_wx <= x;
            col_wd <= {12'd0, 23'd0, 6'd0, 3'd0, 2'd3};
            est    <= E_NEXT;
          end else begin
            if (sdx < sdy) begin
              sdx  <= sat24({8'd0, n_sdx});
              mx   <= rdx[16] ? mx - 5'd1 : mx + 5'd1;
              side <= 1'b0;
            end else begin
              sdy  <= sat24({8'd0, n_sdy});
              my   <= rdy[16] ? my - 5'd1 : my + 5'd1;
              side <= 1'b1;
            end
            steps <= steps + 7'd1;
            est   <= E_CHK;
          end
        end

        E_CHK: begin
          if (tile != 4'd0) begin
            tile_r <= tile;
            est    <= E_PERP;
          end else begin
            est <= E_STEP;
          end
        end

        E_PERP: begin
          perp  <= perp_c;
          dv_go <= 1'b1;
          dv_n  <= 32'd13107200;
          dv_d  <= perp_c;
          est   <= E_DH;
        end

        E_DH: if (dv_done) begin
          h   <= (dv_q > 32'd4095) ? 12'd4095 : dv_q[11:0];
          est <= E_WALL;
        end

        E_WALL: begin
          wall  <= ((side ? 32'(px) : 32'(py)) <<< 8) + 32'(p_wall >>> 14);
          shade <= (shade_raw > 7'd3) ? 2'd3 : shade_raw[1:0];
          est   <= E_TEXX;
        end

        E_TEXX: begin
          texx <= ((!side && !rdx[16] && rdx != 17'sd0) || (side && rdy[16])) ? 6'd63 - wall[15:10] : wall[15:10];
          if (h != 12'd0) begin
            dv_go <= 1'b1;
            dv_n  <= 32'h0040_0000;
            dv_d  <= {12'd0, h};
            est   <= E_DT;
          end else begin
            tsc <= 23'd0;
            est <= E_WRITE;
          end
        end

        E_DT: if (dv_done) begin
          tsc <= dv_q[22:0];
          est <= E_WRITE;
        end

        E_WRITE: begin
          col_we <= 1'b1;
          col_wx <= x;
          col_wd <= {h, tsc, texx, 3'(tile_r - 4'd1), shade};
          est    <= E_NEXT;
        end

        E_NEXT: begin
          accx <= accx + stpx;
          accy <= accy + stpy;
          if (x == 9'd319) begin
            busy <= 1'b0;
            est  <= E_IDLE;
          end else begin
            x   <= x + 9'd1;
            est <= E_COL;
          end
        end

        default: est <= E_IDLE;
      endcase
    end
  end

endmodule
