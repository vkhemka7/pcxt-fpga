module xt_dma (
  input  logic       clk,
  input  logic       rst,
  input  logic       sel,
  input  logic [3:0] addr,
  input  logic       rd,
  input  logic       wr,
  input  logic [7:0] wdata,
  output logic [7:0] rdata,
  input  logic [3:0] dreq
);
  // 8237 registers only so the bios test passes

  logic [3:0][15:0] base_addr, base_addr_n;
  logic [3:0][15:0] base_cnt, base_cnt_n;
  logic [3:0][15:0] cur_addr, cur_addr_n;
  logic [3:0][15:0] cur_cnt, cur_cnt_n;
  logic [3:0][5:0]  mode, mode_n;
  logic [7:0]       cmd, cmd_n;
  logic [3:0]       mask, mask_n;
  logic [3:0]       req, req_n;
  logic [3:0]       tcst, tcst_n;
  logic             ff, ff_n;
  logic [3:0]       dreq_q, dreq_q_n;
  logic [3:0]       pend, pend_n;

  logic [1:0]       ch;
  logic [15:0]      word;
  logic [3:0]       want;
  logic [1:0]       svc;
  logic             found;

  always_comb begin
    ch   = addr[2:1];
    word = addr[0] ? cur_cnt[ch] : cur_addr[ch];
    if (!addr[3])           rdata = ff ? word[15:8] : word[7:0];
    else if (addr == 4'h8)  rdata = {dreq | req, tcst};
    else if (addr == 4'hD)  rdata = 8'h00;
    else                    rdata = 8'hFF;
  end

  always_comb begin
    base_addr_n = base_addr;
    base_cnt_n  = base_cnt;
    cur_addr_n  = cur_addr;
    cur_cnt_n   = cur_cnt;
    mode_n      = mode;
    cmd_n       = cmd;
    mask_n      = mask;
    req_n       = req;
    tcst_n      = tcst;
    ff_n        = ff;
    dreq_q_n    = dreq;
    pend_n      = (pend | (dreq & ~dreq_q)) & ~mask;

    if (sel && rd && (addr == 4'h8)) tcst_n = 4'h0;

    want  = (pend_n | req) & ~mask & {4{!cmd[2]}};
    svc   = 2'd0;
    found = 1'b0;
    for (int i = 3; i >= 0; i--) begin
      if (want[i]) begin
        svc   = 2'(i);
        found = 1'b1;
      end
    end

    if (found) begin
      cur_addr_n[svc] = mode[svc][3] ? (cur_addr[svc] - 16'd1) : (cur_addr[svc] + 16'd1);
      cur_cnt_n[svc]  = cur_cnt[svc] - 16'd1;
      pend_n[svc]     = 1'b0;
      if (cur_cnt[svc] == 16'h0000) begin
        tcst_n[svc] = 1'b1;
        req_n[svc]  = 1'b0;
        if (mode[svc][2]) begin
          cur_addr_n[svc] = base_addr[svc];
          cur_cnt_n[svc]  = base_cnt[svc];
        end else begin
          mask_n[svc] = 1'b1;
        end
      end
    end

    if (sel && rd && !addr[3]) ff_n = !ff;

    if (sel && wr) begin
      if (!addr[3]) begin
        if (!addr[0]) begin
          if (!ff) begin base_addr_n[ch][7:0]  = wdata;  cur_addr_n[ch][7:0]  = wdata; end
          else     begin base_addr_n[ch][15:8] = wdata;  cur_addr_n[ch][15:8] = wdata; end
        end else begin
          if (!ff) begin base_cnt_n[ch][7:0]   = wdata;  cur_cnt_n[ch][7:0]   = wdata; end
          else     begin base_cnt_n[ch][15:8]  = wdata;  cur_cnt_n[ch][15:8]  = wdata; end
        end
        ff_n = !ff;
      end else begin
        case (addr[2:0])
          3'd0: cmd_n = wdata;
          3'd1: req_n[wdata[1:0]] = wdata[2];
          3'd2: mask_n[wdata[1:0]] = wdata[2];
          3'd3: mode_n[wdata[1:0]] = wdata[7:2];
          3'd4: ff_n = 1'b0;
          3'd5: begin
            cmd_n  = 8'h00;
            tcst_n = 4'h0;
            req_n  = 4'h0;
            ff_n   = 1'b0;
            mask_n = 4'hF;
            pend_n = 4'h0;
          end
          3'd6: mask_n = 4'h0;
          default: mask_n = wdata[3:0];
        endcase
      end
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      base_addr <= '0;  base_cnt <= '0;  cur_addr <= '0;  cur_cnt <= '0;  mode <= '0;
      cmd <= 8'h00;  mask <= 4'hF;  req <= 4'h0;  tcst <= 4'h0;  ff <= 1'b0;  dreq_q <= 4'h0;  pend <= 4'h0;
    end else begin
      base_addr <= base_addr_n;  base_cnt <= base_cnt_n;  cur_addr <= cur_addr_n;  cur_cnt <= cur_cnt_n;  mode <= mode_n;
      cmd <= cmd_n;  mask <= mask_n;  req <= req_n;  tcst <= tcst_n;  ff <= ff_n;  dreq_q <= dreq_q_n;  pend <= pend_n;
    end
  end

endmodule
