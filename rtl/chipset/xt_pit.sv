module xt_pit (
  input  logic       clk,
  input  logic       rst,
  input  logic       sel,
  input  logic [1:0] addr,
  input  logic       rd,
  input  logic       wr,
  input  logic [7:0] wdata,
  output logic [7:0] rdata,
  input  logic       tick,
  input  logic [2:0] gate,
  output logic [2:0] out
);
  // 8253 timer for the system tick and speaker

  logic [2:0][7:0] c_rdata;

  for (genvar i = 0; i < 3; i++) begin : g_cnt
    xt_pit_counter u_cnt (
      .clk     (clk),
      .rst     (rst),
      .tick    (tick),
      .gate    (gate[i]),
      .cw_wr   (sel && wr && (addr == 2'd3) && (wdata[7:6] == 2'(i))),
      .cw      (wdata[5:0]),
      .data_wr (sel && wr && (addr == 2'(i))),
      .data_rd (sel && rd && (addr == 2'(i))),
      .wdata   (wdata),
      .rdata   (c_rdata[i]),
      .out     (out[i])
    );
  end

  assign rdata = (addr == 2'd3) ? 8'hFF : c_rdata[addr];

endmodule

module xt_pit_counter (
  input  logic       clk,
  input  logic       rst,
  input  logic       tick,
  input  logic       gate,
  input  logic       cw_wr,
  input  logic [5:0] cw,
  input  logic       data_wr,
  input  logic       data_rd,
  input  logic [7:0] wdata,
  output logic [7:0] rdata,
  output logic       out
);
  // one 8253 counter

  logic [2:0]  mode, mode_n;
  logic [1:0]  rw, rw_n;
  logic [15:0] cr, cr_n;
  logic [7:0]  lsb, lsb_n;
  logic [15:0] ce, ce_n;
  logic [15:0] ol, ol_n;
  logic        latched, latched_n;
  logic        wr_hi, wr_hi_n;
  logic        rd_hi, rd_hi_n;
  logic        armed, armed_n;
  logic        load, load_n;
  logic        run, run_n;
  logic        trig, trig_n;
  logic        gate_q, gate_q_n;
  logic        fired, fired_n;
  logic        m3_first, m3_first_n;
  logic        m3_odd, m3_odd_n;
  logic        out_n;

  logic [2:0]  new_mode;
  logic        trig_now;
  logic [15:0] val;
  logic [16:0] ce17;
  logic [1:0]  dec;
  logic        complete;
  logic [15:0] newc;

  always_comb begin
    val = latched ? ol : ce;
    case (rw)
      2'd1:    rdata = val[7:0];
      2'd2:    rdata = val[15:8];
      default: rdata = rd_hi ? val[15:8] : val[7:0];
    endcase
  end

  always_comb begin
    mode_n     = mode;
    rw_n       = rw;
    cr_n       = cr;
    lsb_n      = lsb;
    ce_n       = ce;
    ol_n       = ol;
    latched_n  = latched;
    wr_hi_n    = wr_hi;
    rd_hi_n    = rd_hi;
    armed_n    = armed;
    load_n     = load;
    run_n      = run;
    fired_n    = fired;
    m3_first_n = m3_first;
    m3_odd_n   = m3_odd;
    out_n      = out;
    gate_q_n   = gate;
    trig_now   = trig || (gate && !gate_q);
    trig_n     = trig_now;
    new_mode   = cw[3] && cw[2] ? {1'b0, cw[2:1]} : cw[3:1];
    ce17       = (ce == 16'h0000) ? 17'h10000 : {1'b0, ce};
    dec        = 2'd2;
    complete   = 1'b0;
    newc       = cr;

    if (tick) begin
      trig_n = 1'b0;
      case (mode)
        3'd0: begin
          if (load) begin
            ce_n = cr;  load_n = 1'b0;  run_n = 1'b1;
          end else if (run && gate) begin
            ce_n = ce - 16'd1;
            if (ce == 16'd1) out_n = 1'b1;
          end
        end
        3'd1: begin
          if (trig_now && armed) begin
            ce_n = cr;  run_n = 1'b1;  out_n = 1'b0;
          end else if (run) begin
            ce_n = ce - 16'd1;
            if (ce == 16'd1) out_n = 1'b1;
          end
        end
        3'd2: begin
          if ((load || trig_now) && armed) begin
            ce_n = cr;  load_n = 1'b0;  run_n = 1'b1;  out_n = 1'b1;
          end else if (run && gate) begin
            if (ce == 16'd1) begin
              ce_n = cr;  out_n = 1'b1;
            end else begin
              ce_n = ce - 16'd1;
              if (ce == 16'd2) out_n = 1'b0;
            end
          end
        end
        3'd3: begin
          if ((load || trig_now) && armed) begin
            ce_n = cr;  load_n = 1'b0;  run_n = 1'b1;  out_n = 1'b1;
            m3_first_n = 1'b1;  m3_odd_n = cr[0];
          end else if (run && gate) begin
            if (m3_odd && m3_first) dec = out ? 2'd1 : 2'd3;
            if (ce17 <= {15'd0, dec}) begin
              out_n = !out;  ce_n = cr;
              m3_first_n = 1'b1;  m3_odd_n = cr[0];
            end else begin
              ce_n = ce - {14'd0, dec};
              m3_first_n = 1'b0;
            end
          end
        end
        3'd4: begin
          if (!out) out_n = 1'b1;
          if (load) begin
            ce_n = cr;  load_n = 1'b0;  run_n = 1'b1;  fired_n = 1'b0;
          end else if (run && gate) begin
            ce_n = ce - 16'd1;
            if ((ce == 16'd1) && !fired) begin
              out_n = 1'b0;  fired_n = 1'b1;
            end
          end
        end
        default: begin
          if (!out) out_n = 1'b1;
          if (trig_now && armed) begin
            ce_n = cr;  run_n = 1'b1;  fired_n = 1'b0;
          end else if (run) begin
            ce_n = ce - 16'd1;
            if ((ce == 16'd1) && !fired) begin
              out_n = 1'b0;  fired_n = 1'b1;
            end
          end
        end
      endcase
    end

    if (((mode == 3'd2) || (mode == 3'd3)) && !gate) out_n = 1'b1;

    if (cw_wr) begin
      if (cw[5:4] == 2'b00) begin
        if (!latched) begin
          ol_n = ce;  latched_n = 1'b1;
        end
      end else begin
        rw_n      = cw[5:4];
        mode_n    = new_mode;
        out_n     = (new_mode == 3'd0) ? 1'b0 : 1'b1;
        armed_n   = 1'b0;
        load_n    = 1'b0;
        run_n     = 1'b0;
        wr_hi_n   = 1'b0;
        rd_hi_n   = 1'b0;
        latched_n = 1'b0;
        fired_n   = 1'b0;
      end
    end

    if (data_wr) begin
      case (rw)
        2'd1: begin newc = {8'h00, wdata};  complete = 1'b1; end
        2'd2: begin newc = {wdata, 8'h00};  complete = 1'b1; end
        default: begin
          if (!wr_hi) begin
            lsb_n   = wdata;
            wr_hi_n = 1'b1;
            if (mode == 3'd0) begin
              run_n = 1'b0;  out_n = 1'b0;
            end
          end else begin
            newc     = {wdata, lsb};
            wr_hi_n  = 1'b0;
            complete = 1'b1;
          end
        end
      endcase
      if (complete) begin
        cr_n    = newc;
        armed_n = 1'b1;
        case (mode)
          3'd0:       begin out_n = 1'b0;  load_n = 1'b1;  run_n = 1'b0; end
          3'd2, 3'd3: if (!run) load_n = 1'b1;
          3'd4:       load_n = 1'b1;
          default:    ;
        endcase
      end
    end

    if (data_rd) begin
      if (rw == 2'd3) begin
        rd_hi_n = !rd_hi;
        if (rd_hi) latched_n = 1'b0;
      end else begin
        latched_n = 1'b0;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      mode <= 3'd0;  rw <= 2'd3;  cr <= 16'h0000;  lsb <= 8'h00;  ce <= 16'h0000;  ol <= 16'h0000;
      latched <= 1'b0;  wr_hi <= 1'b0;  rd_hi <= 1'b0;  armed <= 1'b0;  load <= 1'b0;  run <= 1'b0;
      trig <= 1'b0;  gate_q <= 1'b0;  fired <= 1'b0;  m3_first <= 1'b0;  m3_odd <= 1'b0;  out <= 1'b0;
    end else begin
      mode <= mode_n;  rw <= rw_n;  cr <= cr_n;  lsb <= lsb_n;  ce <= ce_n;  ol <= ol_n;
      latched <= latched_n;  wr_hi <= wr_hi_n;  rd_hi <= rd_hi_n;  armed <= armed_n;  load <= load_n;  run <= run_n;
      trig <= trig_n;  gate_q <= gate_q_n;  fired <= fired_n;  m3_first <= m3_first_n;  m3_odd <= m3_odd_n;  out <= out_n;
    end
  end

endmodule
