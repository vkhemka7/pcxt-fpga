module uart_host #(
  parameter int CLKS_PER_BIT = 27,
  parameter int TIMEOUT_CLKS = 25_000_000,
  parameter int MAX_SECTORS  = 131071
)(
  input  logic         clk,
  input  logic         rst,
  input  logic         rxd,
  output logic         txd,
  output logic [7:0]   kb_data,
  output logic         kb_valid,
  input  logic         kb_ready,
  output logic         pc_hold,
  output logic         disk_ready,
  output logic         loading,
  output logic         load_error,
  output logic         ln_req,
  output logic [21:0]  ln_idx,
  output logic [127:0] ln_data,
  input  logic         ln_done_async,
  output logic [15:0]  dbg_rx_lines,
  output logic [15:0]  dbg_wr_lines,
  output logic [7:0]   dbg_frame_errs,
  output logic         snap_save,
  output logic         snap_load
);
  // link to the mac for keys uploads and commands

  logic [7:0] rx_data;
  logic       rx_valid, rx_ferr;

  uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_rx (
    .clk (clk), .rst (rst), .rxd (rxd), .data (rx_data), .valid (rx_valid), .frame_err (rx_ferr)
  );

  logic [23:0] tx_q;
  logic [1:0]  tx_n;
  logic        tx_busy, tx_start;

  assign tx_start = (tx_n != 2'd0) && !tx_busy;

  uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (
    .clk (clk), .rst (rst), .data (tx_q[7:0]), .start (tx_start), .busy (tx_busy), .txd (txd)
  );

  logic [7:0] kq [0:15];
  logic [3:0] kq_wr, kq_rd;
  logic [4:0] kq_n;
  logic       kq_push, kq_pop;

  assign kb_data  = kq[kq_rd];
  assign kb_valid = (kq_n != 5'd0);
  assign kq_pop   = kb_valid && kb_ready;

  always_ff @(posedge clk) begin
    if (rst) begin
      kq_wr <= 4'd0;
      kq_rd <= 4'd0;
      kq_n  <= 5'd0;
    end else begin
      if (kq_push && kq_n != 5'd16) begin
        kq[kq_wr] <= rx_data;
        kq_wr     <= kq_wr + 4'd1;
      end
      if (kq_pop) kq_rd <= kq_rd + 4'd1;
      kq_n <= kq_n + 5'(kq_push && kq_n != 5'd16) - 5'(kq_pop);
    end
  end

  typedef enum logic [3:0] {H_CMD, H_KEY, H_S0, H_S1, H_S2, H_N0, H_N1, H_N2, H_DATA, H_ZERO, H_FLUSH} state_t;
  state_t       state;
  logic [7:0]   cmd_q;
  logic [23:0]  start_s;
  logic [23:0]  sectors;
  logic [23:0]  nsec;
  logic [21:0]  base_line;
  logic [21:0]  lines_total;
  logic [21:0]  line_n;
  logic [3:0]   byte_n;
  logic [119:0] lbuf;
  logic [15:0]  sum;
  logic         overrun;
  logic         batch;
  logic         batch_err;
  logic [24:0]  quiet;
  logic [3:0]   rst_cnt;
  logic [2:0]   dn_s;
  logic         wr_busy;
  logic         last_line;

  assign wr_busy   = (ln_req != dn_s[2]);
  assign pc_hold   = loading || batch || (rst_cnt != 4'd0);
  assign kq_push   = (state == H_KEY) && rx_valid;
  assign nsec      = {rx_data, sectors[15:0]};
  assign last_line = (line_n == lines_total - 22'd1);
  assign dbg_rx_lines = line_n[15:0];

  logic dn_q;
  always_ff @(posedge clk) begin
    dn_q <= dn_s[2];
    if (rst) begin
      dbg_wr_lines   <= 16'd0;
      dbg_frame_errs <= 8'd0;
    end else begin
      if (state == H_N2 && rx_valid) dbg_wr_lines <= 16'd0;
      else if (dn_q != dn_s[2])      dbg_wr_lines <= dbg_wr_lines + 16'd1;
      if (rx_ferr && dbg_frame_errs != 8'hFF) dbg_frame_errs <= dbg_frame_errs + 8'd1;
    end
  end

  always_ff @(posedge clk) begin
    dn_s <= {dn_s[1:0], ln_done_async};
    snap_save <= 1'b0;
    snap_load <= 1'b0;
    if (tx_start) begin
      tx_q <= {8'h00, tx_q[23:8]};
      tx_n <= tx_n - 2'd1;
    end

    if (rst) begin
      state      <= H_CMD;
      loading    <= 1'b0;
      load_error <= 1'b0;
      disk_ready <= 1'b0;
      batch      <= 1'b0;
      batch_err  <= 1'b0;
      ln_req     <= 1'b0;
      dn_s       <= 3'b000;
      rst_cnt    <= 4'd0;
      tx_n       <= 2'd0;
      quiet      <= '0;
    end else begin
      if (rst_cnt != 4'd0) rst_cnt <= rst_cnt - 4'd1;

      case (state)
        H_CMD: if (rx_valid) begin
          cmd_q <= rx_data;
          case (rx_data)
            8'h01: state <= H_KEY;
            8'h02: begin start_s <= 24'd0; state <= H_N0; end
            8'h05, 8'h06: state <= H_S0;
            8'h03: rst_cnt <= 4'd15;
            8'h04: begin tx_q <= 24'h000050; tx_n <= 2'd1; end
            8'h08: snap_save <= !rst;
            8'h09: snap_load <= !rst;
            8'h07: begin
              disk_ready <= !batch_err;
              load_error <= batch_err;
              batch      <= 1'b0;
              rst_cnt    <= 4'd15;
              tx_q       <= 24'h00004B;
              tx_n       <= 2'd1;
            end
            default: ;
          endcase
        end

        H_KEY: if (rx_valid) state <= H_CMD;

        H_S0: if (rx_valid) begin start_s[7:0]   <= rx_data; state <= H_S1; end
        H_S1: if (rx_valid) begin start_s[15:8]  <= rx_data; state <= H_S2; end
        H_S2: if (rx_valid) begin start_s[23:16] <= rx_data; state <= H_N0; end
        H_N0: if (rx_valid) begin sectors[7:0]   <= rx_data; state <= H_N1; end
        H_N1: if (rx_valid) begin sectors[15:8]  <= rx_data; state <= H_N2; end
        H_N2: if (rx_valid) begin
          if (nsec == 24'd0 || {1'b0, start_s} + {1'b0, nsec} > 25'(MAX_SECTORS)) begin
            if (cmd_q != 8'h02) batch_err <= 1'b1;
            tx_q  <= 24'h000045;
            tx_n  <= 2'd3;
            state <= H_CMD;
          end else begin
            sectors     <= nsec;
            base_line   <= 22'(start_s << 5);
            lines_total <= 22'(nsec << 5);
            line_n      <= 22'd0;
            byte_n      <= 4'd0;
            sum         <= 16'd0;
            overrun     <= 1'b0;
            quiet       <= '0;
            loading     <= 1'b1;
            disk_ready  <= 1'b0;
            if (cmd_q == 8'h02) begin
              load_error <= 1'b0;
            end else begin
              if (!batch) begin
                batch_err  <= 1'b0;
                load_error <= 1'b0;
              end
              batch <= 1'b1;
            end
            state <= (cmd_q == 8'h06) ? H_ZERO : H_DATA;
          end
        end

        H_DATA: begin
          if (rx_valid) begin
            quiet  <= '0;
            sum    <= sum + 16'(rx_data);
            byte_n <= byte_n + 4'd1;
            if (byte_n != 4'd15) begin
              lbuf[{byte_n, 3'b000} +: 8] <= rx_data;
            end else begin
              ln_data <= {rx_data, lbuf};
              ln_idx  <= base_line + line_n;
              if (wr_busy) overrun <= 1'b1;
              ln_req  <= ~ln_req;
              line_n  <= line_n + 22'd1;
              if (last_line) state <= H_FLUSH;
            end
          end else if (quiet == 25'(TIMEOUT_CLKS)) begin
            loading    <= 1'b0;
            batch      <= 1'b0;
            disk_ready <= 1'b0;
            load_error <= 1'b1;
            tx_q       <= 24'h000054;
            tx_n       <= 2'd3;
            state      <= H_CMD;
          end else begin
            quiet <= quiet + 25'd1;
          end
        end

        H_ZERO: begin
          if (!wr_busy) begin
            quiet   <= '0;
            ln_data <= '0;
            ln_idx  <= base_line + line_n;
            ln_req  <= ~ln_req;
            line_n  <= line_n + 22'd1;
            if (last_line) state <= H_FLUSH;
          end else if (quiet == 25'(TIMEOUT_CLKS)) begin
            loading    <= 1'b0;
            batch      <= 1'b0;
            disk_ready <= 1'b0;
            load_error <= 1'b1;
            tx_q       <= 24'h000054;
            tx_n       <= 2'd3;
            state      <= H_CMD;
          end else begin
            quiet <= quiet + 25'd1;
          end
        end

        H_FLUSH: begin
          if (!wr_busy) begin
            loading <= 1'b0;
            if (cmd_q == 8'h02) begin
              disk_ready <= !overrun;
              load_error <= overrun;
            end else if (overrun) begin
              batch_err <= 1'b1;
            end
            tx_q <= overrun ? 24'h000045 : {sum, 8'h44};
            tx_n <= 2'd3;
            state <= H_CMD;
          end else if (quiet == 25'(TIMEOUT_CLKS)) begin
            loading    <= 1'b0;
            batch      <= 1'b0;
            disk_ready <= 1'b0;
            load_error <= 1'b1;
            tx_q       <= 24'h000054;
            tx_n       <= 2'd3;
            state      <= H_CMD;
          end else begin
            quiet <= quiet + 25'd1;
          end
        end

        default: state <= H_CMD;
      endcase
    end
  end

endmodule
