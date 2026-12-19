module xt_pic (
  input  logic       clk,
  input  logic       rst,
  input  logic       sel,
  input  logic       a0,
  input  logic       rd,
  input  logic       wr,
  input  logic [7:0] wdata,
  output logic [7:0] rdata,
  input  logic       inta,
  output logic [7:0] vector,
  input  logic [7:0] ir,
  output logic       intr,
  output logic       in_service
);
  // 8259 interrupt controller

  logic [7:0] irr, irr_n;
  logic [7:0] isr, isr_n;
  logic [7:0] imr, imr_n;
  logic [4:0] base, base_n;
  logic       ltim, ltim_n;
  logic       aeoi, aeoi_n;
  logic       need_icw3, need_icw3_n;
  logic       need_icw4, need_icw4_n;
  logic [1:0] init_step, init_step_n;
  logic       read_isr, read_isr_n;
  logic       poll, poll_n;
  logic       second, second_n;
  logic [2:0] ack_lvl, ack_lvl_n;
  logic       ack_spur, ack_spur_n;
  logic [7:0] ir_q, ir_q_n;

  logic [7:0] req;
  logic [2:0] req_lvl;
  logic [2:0] isr_lvl;
  logic       int_ok;

  always_comb begin
    req     = irr & ~imr;
    req_lvl = 3'd7;
    for (int i = 7; i >= 0; i--) if (req[i]) req_lvl = 3'(i);
    isr_lvl = 3'd7;
    for (int i = 7; i >= 0; i--) if (isr[i]) isr_lvl = 3'(i);
    int_ok  = (req != 8'h00) && ((isr == 8'h00) || (req_lvl < isr_lvl));
  end

  assign intr   = int_ok && (init_step == 2'd0);
  assign vector = {base, ack_lvl};

  always_comb begin
    if (poll && !a0)   rdata = {int_ok, 4'b0000, req_lvl};
    else if (a0)       rdata = imr;
    else if (read_isr) rdata = isr;
    else               rdata = irr;
  end

  always_comb begin
    irr_n       = ltim ? ir : (irr | (ir & ~ir_q));
    isr_n       = isr;
    imr_n       = imr;
    base_n      = base;
    ltim_n      = ltim;
    aeoi_n      = aeoi;
    need_icw3_n = need_icw3;
    need_icw4_n = need_icw4;
    init_step_n = init_step;
    read_isr_n  = read_isr;
    poll_n      = poll;
    second_n    = second;
    ack_lvl_n   = ack_lvl;
    ack_spur_n  = ack_spur;
    ir_q_n      = ir;

    if (inta) begin
      if (!second) begin
        second_n = 1'b1;
        if (int_ok) begin
          ack_lvl_n        = req_lvl;
          ack_spur_n       = 1'b0;
          isr_n[req_lvl]   = 1'b1;
          if (!ltim) irr_n[req_lvl] = 1'b0;
        end else begin
          ack_lvl_n  = 3'd7;
          ack_spur_n = 1'b1;
        end
      end else begin
        second_n = 1'b0;
        if (aeoi && !ack_spur) isr_n[ack_lvl] = 1'b0;
      end
    end

    if (sel && rd && !a0 && poll) begin
      poll_n = 1'b0;
      if (int_ok) begin
        isr_n[req_lvl] = 1'b1;
        if (!ltim) irr_n[req_lvl] = 1'b0;
      end
    end

    if (sel && wr) begin
      if (!a0 && wdata[4]) begin
        ltim_n      = wdata[3];
        need_icw3_n = !wdata[1];
        need_icw4_n = wdata[0];
        irr_n       = 8'h00;
        isr_n       = 8'h00;
        imr_n       = 8'h00;
        aeoi_n      = 1'b0;
        read_isr_n  = 1'b0;
        poll_n      = 1'b0;
        second_n    = 1'b0;
        init_step_n = 2'd1;
      end else if (a0 && (init_step == 2'd1)) begin
        base_n      = wdata[7:3];
        init_step_n = need_icw3 ? 2'd2 : (need_icw4 ? 2'd3 : 2'd0);
      end else if (a0 && (init_step == 2'd2)) begin
        init_step_n = need_icw4 ? 2'd3 : 2'd0;
      end else if (a0 && (init_step == 2'd3)) begin
        aeoi_n      = wdata[1];
        init_step_n = 2'd0;
      end else if (a0) begin
        imr_n = wdata;
      end else if (!wdata[3]) begin
        case (wdata[7:5])
          3'b001, 3'b101: if (isr != 8'h00) isr_n[isr_lvl] = 1'b0;
          3'b011, 3'b111: isr_n[wdata[2:0]] = 1'b0;
          default: ;
        endcase
      end else begin
        if (wdata[1]) read_isr_n = wdata[0];
        poll_n = wdata[2];
      end
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      irr <= 8'h00;  isr <= 8'h00;  imr <= 8'h00;  base <= 5'd0;
      ltim <= 1'b0;  aeoi <= 1'b0;  need_icw3 <= 1'b0;  need_icw4 <= 1'b0;
      init_step <= 2'd0;  read_isr <= 1'b0;  poll <= 1'b0;  second <= 1'b0;
      ack_lvl <= 3'd0;  ack_spur <= 1'b0;  ir_q <= 8'hFF;
    end else begin
      irr <= irr_n;  isr <= isr_n;  imr <= imr_n;  base <= base_n;
      ltim <= ltim_n;  aeoi <= aeoi_n;  need_icw3 <= need_icw3_n;  need_icw4 <= need_icw4_n;
      init_step <= init_step_n;  read_isr <= read_isr_n;  poll <= poll_n;  second <= second_n;
      ack_lvl <= ack_lvl_n;  ack_spur <= ack_spur_n;  ir_q <= ir_q_n;
    end
  end

  assign in_service = (isr != 8'h00);

endmodule
