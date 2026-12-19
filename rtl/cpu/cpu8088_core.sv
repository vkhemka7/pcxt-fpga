module cpu8088_core
  import cpu8088_pkg::*;
#(
  parameter bit BUS_GAP = 1'b1,
  parameter bit CPU186  = 1'b0
)(
  input  logic                        clk,
  input  logic                        rst,

  output logic [19:0]                 addr,
  output logic [7:0]                  wdata,
  input  logic [7:0]                  rdata,
  output logic                        rd,
  output logic                        wr,
  output logic                        io,
  output logic                        inta,
  input  logic                        ready,
  input  logic                        intr,
  input  logic                        nmi,

  input  logic                        dbg_hold,
  input  logic                        dbg_load,
  input  logic [DBG_WORDS-1:0][15:0]  dbg_state_in,
  output logic [DBG_WORDS-1:0][15:0]  dbg_state,
  output logic                        dbg_boundary,
  output logic                        dbg_inhibit,
  output logic                        dbg_halted
);
  // main cpu state machine for fetch decode execute and interrupts

  typedef struct packed {
    state_t      state;
    logic [3:0]  step;
    logic [7:0]  opcode;
    logic [7:0]  modrm;
    logic [15:0] disp;
    logic [15:0] imm;
    logic [15:0] imm2;
    logic [1:0]  fcnt;
    logic        pfx_seg_en;
    logic [1:0]  pfx_seg;
    logic        pfx_rep;
    logic        pfx_repz;
    logic [15:0] ea_off;
    logic [1:0]  ea_seg;
    logic [15:0] ta;
    logic [15:0] tb;
    logic [15:0] mdr;
    logic [15:0] b_seg;
    logic [15:0] b_off;
    logic [15:0] b_wdat;
    logic        b_w;
    logic        b_wr;
    logic        b_io;
    logic        b_hi;
    logic        b_last;
    logic        bus_idle;
    logic [7:0]  cnt;
    logic        in_int;
    logic [7:0]  int_vec;
    logic        nmi_q;
    logic        nmi_pend;
    logic        inhibit;
    logic        trap_arm;
    logic [15:0] ip_start;
  } core_reg_t;

  core_reg_t r, rn;

  logic        wa_en, wa_w;
  logic [2:0]  wa_idx;
  logic [15:0] wa_data;
  logic        wb_en;
  logic [2:0]  wb_idx;
  logic [15:0] wb_data;
  logic        ws_en;
  logic [1:0]  ws_idx;
  logic [15:0] ws_data;
  logic        wip_en;
  logic [15:0] wip_data;
  logic        wf_en;
  logic [15:0] wf_data;

  logic [7:0][15:0] gpr;
  logic [3:0][15:0] sreg;
  logic [15:0]      ip;
  logic [15:0]      flags;

  cpu8088_regs u_regs (
    .clk      (clk),
    .rst      (rst),
    .wa_en    (wa_en),
    .wa_w     (wa_w),
    .wa_idx   (wa_idx),
    .wa_data  (wa_data),
    .wb_en    (wb_en),
    .wb_idx   (wb_idx),
    .wb_data  (wb_data),
    .ws_en    (ws_en),
    .ws_idx   (ws_idx),
    .ws_data  (ws_data),
    .wip_en   (wip_en),
    .wip_data (wip_data),
    .wf_en    (wf_en),
    .wf_data  (wf_data),
    .ld_en    (dbg_load),
    .ld_data  (dbg_state_in),
    .gpr      (gpr),
    .sreg     (sreg),
    .ip       (ip),
    .flags    (flags)
  );

  logic [15:0] ax, cx, dx, bx, sp, bp, si, di;
  logic [15:0] es, cs, ss;

  assign ax = gpr[R_AX];
  assign cx = gpr[R_CX];
  assign dx = gpr[R_DX];
  assign bx = gpr[R_BX];
  assign sp = gpr[R_SP];
  assign bp = gpr[R_BP];
  assign si = gpr[R_SI];
  assign di = gpr[R_DI];
  assign es = sreg[SR_ES];
  assign cs = sreg[SR_CS];
  assign ss = sreg[SR_SS];

  assign dbg_state = {flags, ip, sreg[3], sreg[2], sreg[1], sreg[0], gpr[7], gpr[6], gpr[5], gpr[4], gpr[3], gpr[2], gpr[1], gpr[0]};
  assign dbg_boundary = (r.state == S_NEXT);
  assign dbg_inhibit  = r.inhibit;
  assign dbg_halted   = (r.state == S_HALT);

  decode_t     d;
  logic [1:0]  ea_disp_len;
  logic [15:0] ea_calc;
  logic        ea_use_ss;
  logic [15:0] alu_res, alu_flags;
  logic        md_start, md_done, md_err, md_ovf, md_w, md_flip;
  logic [1:0]  md_op;
  logic [31:0] md_a;
  logic [15:0] md_b, md_lo, md_hi;

  cpu8088_decode #(.CPU186(CPU186)) u_decode (
    .opcode (r.opcode),
    .modrm  (r.modrm),
    .d      (d)
  );

  cpu8088_ea u_ea (
    .modrm    (r.modrm),
    .disp     (r.disp),
    .bx       (bx),
    .bp       (bp),
    .si       (si),
    .di       (di),
    .disp_len (ea_disp_len),
    .ea       (ea_calc),
    .use_ss   (ea_use_ss)
  );

  cpu8088_alu u_alu (
    .op        (d.alu),
    .w         (d.w),
    .a         (r.ta),
    .b         (r.tb),
    .flags_in  (flags),
    .res       (alu_res),
    .flags_out (alu_flags)
  );

  always_comb begin
    md_flip = 1'b0;
    case (d.cls)
      C_AAM: begin
        md_op = 2'b10;
        md_w  = 1'b0;
        md_a  = {24'h000000, ax[7:0]};
        md_b  = r.imm;
      end
      C_AAD: begin
        md_op = 2'b00;
        md_w  = 1'b0;
        md_a  = {24'h000000, ax[15:8]};
        md_b  = r.imm;
      end
      C_IMUL3: begin
        md_op = 2'b01;
        md_w  = 1'b1;
        md_a  = {16'h0000, r.ta};
        md_b  = r.imm;
      end
      default: begin
        md_op   = r.modrm[4:3];
        md_w    = d.w;
        md_a    = {dx, ax};
        md_b    = r.ta;
        md_flip = r.pfx_rep && (r.modrm[4:3] == 2'b11);
      end
    endcase
  end

  cpu8088_muldiv u_muldiv (
    .clk    (clk),
    .rst    (rst),
    .start  (md_start),
    .op     (md_op),
    .w      (md_w),
    .a      (md_a),
    .b      (md_b),
    .flip   (md_flip),
    .done   (md_done),
    .err    (md_err),
    .ovf    (md_ovf),
    .res_lo (md_lo),
    .res_hi (md_hi)
  );

  logic        rm_is_mem;
  logic [15:0] eff_off;
  logic [1:0]  eff_seg;
  logic [15:0] eff_segv;
  logic [1:0]  dseg;
  logic [15:0] dsegv;
  logic [1:0]  sreg_idx;
  logic [2:0]  f_rm, f_reg, f_opreg;
  logic [15:0] rm_val, reg_val, acc_val, opreg_val, sreg_val;
  logic [15:0] dst_val, src_val;
  logic        src_is_sp;
  logic [15:0] push_val;
  logic [15:0] sp_m2, sp_p2;
  logic [15:0] str_delta;
  logic [15:0] ip_rel;
  logic        jcc_base, jcc_take;
  logic        irq_pend;
  logic [15:0] io_port;
  logic        alu_wr;
  logic [15:0] vec_off;
  logic [15:0] xlat_off;
  logic [15:0] pusha_val;
  logic [2:0]  popa_idx;
  logic        bound_out;

  function automatic logic [15:0] rd_gpr(input logic [7:0][15:0] g, input logic wsel, input logic [2:0] idx);
    if (wsel)        rd_gpr = g[idx];
    else if (idx[2]) rd_gpr = {8'h00, g[idx[1:0]][15:8]};
    else             rd_gpr = {8'h00, g[idx[1:0]][7:0]};
  endfunction

  always_comb begin
    f_rm    = r.modrm[2:0];
    f_reg   = r.modrm[5:3];
    f_opreg = r.opcode[2:0];

    rm_is_mem = d.moffs | (d.modrm & (r.modrm[7:6] != 2'b11));

    dseg     = r.pfx_seg_en ? r.pfx_seg : SR_DS;
    dsegv    = sreg[dseg];
    eff_off  = d.moffs ? r.imm : r.ea_off;
    eff_seg  = d.moffs ? dseg  : r.ea_seg;
    eff_segv = sreg[eff_seg];

    sreg_idx = d.modrm ? r.modrm[4:3] : r.opcode[4:3];

    rm_val    = rm_is_mem ? r.mdr : rd_gpr(gpr, d.w, f_rm);
    reg_val   = rd_gpr(gpr, d.w, f_reg);
    acc_val   = rd_gpr(gpr, d.w, R_AX);
    opreg_val = rd_gpr(gpr, d.w, f_opreg);
    sreg_val  = sreg[sreg_idx];

    case (d.dst)
      OP_RM:    dst_val = rm_val;
      OP_REG:   dst_val = reg_val;
      OP_ACC:   dst_val = acc_val;
      OP_OPREG: dst_val = opreg_val;
      OP_SREG:  dst_val = sreg_val;
      OP_IMM:   dst_val = r.imm;
      OP_FLAGS: dst_val = flags;
      default:  dst_val = 16'h0000;
    endcase

    case (d.src)
      OP_RM:    src_val = rm_val;
      OP_REG:   src_val = reg_val;
      OP_ACC:   src_val = acc_val;
      OP_OPREG: src_val = opreg_val;
      OP_SREG:  src_val = sreg_val;
      OP_IMM:   src_val = r.imm;
      OP_FLAGS: src_val = flags;
      default:  src_val = 16'h0000;
    endcase

    sp_m2 = sp - 16'd2;
    sp_p2 = sp + 16'd2;

    src_is_sp = ((d.src == OP_OPREG) && (f_opreg == R_SP)) ||
                ((d.src == OP_RM) && !rm_is_mem && (f_rm == R_SP));
    push_val  = src_is_sp ? sp_m2 : src_val;

    case ({flags[F_DF], d.w})
      2'b00:   str_delta = 16'h0001;
      2'b01:   str_delta = 16'h0002;
      2'b10:   str_delta = 16'hFFFF;
      default: str_delta = 16'hFFFE;
    endcase

    ip_rel = ip + r.imm;

    case (r.opcode[3:1])
      3'd0:    jcc_base = flags[F_OF];
      3'd1:    jcc_base = flags[F_CF];
      3'd2:    jcc_base = flags[F_ZF];
      3'd3:    jcc_base = flags[F_CF] | flags[F_ZF];
      3'd4:    jcc_base = flags[F_SF];
      3'd5:    jcc_base = flags[F_PF];
      3'd6:    jcc_base = flags[F_SF] ^ flags[F_OF];
      default: jcc_base = flags[F_ZF] | (flags[F_SF] ^ flags[F_OF]);
    endcase
    jcc_take = jcc_base ^ r.opcode[0];

    irq_pend = r.nmi_pend | (intr & flags[F_IF]) | r.trap_arm;

    io_port  = r.opcode[3] ? dx : {8'h00, r.imm[7:0]};

    alu_wr   = (d.alu != ALU_CMP) && (d.alu != ALU_TEST);

    vec_off  = {6'b000000, r.int_vec, 2'b00};
    xlat_off = bx + {8'h00, ax[7:0]};

    pusha_val = (r.step == 4'd4) ? r.ta : gpr[r.step[2:0]];
    popa_idx  = 3'(4'd8 - r.step);
    bound_out = ($signed(reg_val) < $signed(r.ta)) || ($signed(reg_val) > $signed(r.mdr));
  end

  logic        st_code, st_bus, st_inta;
  logic        bus_act, xfer_done;
  logic [15:0] data_off;

  always_comb begin
    st_code = (r.state == S_FETCH) || (r.state == S_MODRM) || (r.state == S_DISP)  || (r.state == S_IMM);
    st_bus  = (r.state == S_BUS);
    st_inta = (r.state == S_INTA);

    bus_act   = (st_code | st_bus | st_inta) & ~r.bus_idle;
    xfer_done = bus_act & ready;
    data_off = r.b_off + {15'h0000, r.b_hi};

    if (st_bus) begin
      if (r.b_io) addr = {4'h0, data_off};
      else        addr = {r.b_seg, 4'h0} + {4'h0, data_off};
    end else begin
      addr = {cs, 4'h0} + {4'h0, ip};
    end

    rd    = bus_act & (st_code | (st_bus & ~r.b_wr));
    wr    = bus_act & st_bus & r.b_wr;
    io    = st_bus & r.b_io;
    inta  = bus_act & st_inta;
    wdata = r.b_hi ? r.b_wdat[15:8] : r.b_wdat[7:0];
  end

  `define CPU_BUS(SEGV, OFF, WORD, WRITE, IOSP, DATA, LAST) \
    begin \
      rn.b_seg  = SEGV; \
      rn.b_off  = OFF; \
      rn.b_w    = WORD; \
      rn.b_wr   = WRITE; \
      rn.b_io   = IOSP; \
      rn.b_wdat = DATA; \
      rn.b_last = LAST; \
      rn.b_hi   = 1'b0; \
      rn.state  = S_BUS; \
    end
  `define CPU_MEM_RD(SEGV, OFF, WORD) \
    `CPU_BUS(SEGV, OFF, WORD, 1'b0, 1'b0, 16'h0000, 1'b0)
  `define CPU_MEM_WR(SEGV, OFF, WORD, DATA, LAST) \
    `CPU_BUS(SEGV, OFF, WORD, 1'b1, 1'b0, DATA, LAST)
  `define CPU_PUSH(DATA, LAST) \
    begin \
      wb_en   = 1'b1; \
      wb_idx  = R_SP; \
      wb_data = sp_m2; \
      `CPU_BUS(ss, sp_m2, 1'b1, 1'b1, 1'b0, DATA, LAST) \
    end
  `define CPU_POP \
    begin \
      wb_en   = 1'b1; \
      wb_idx  = R_SP; \
      wb_data = sp_p2; \
      `CPU_BUS(ss, sp, 1'b1, 1'b0, 1'b0, 16'h0000, 1'b0) \
    end

  `define CPU_INT(VEC) \
    begin \
      rn.in_int  = 1'b1; \
      rn.int_vec = VEC; \
      rn.step    = 4'd0; \
      rn.state   = S_EXEC; \
    end

  logic        wdst_en;
  opsel_t      wdst_sel;
  logic [15:0] wdst_val;
  logic        is_cmp_str;

  always_comb begin
    rn = r;

    wa_en    = 1'b0;
    wa_w     = 1'b1;
    wa_idx   = R_AX;
    wa_data  = 16'h0000;
    wb_en    = 1'b0;
    wb_idx   = R_SP;
    wb_data  = 16'h0000;
    ws_en    = 1'b0;
    ws_idx   = SR_CS;
    ws_data  = 16'h0000;
    wip_en   = 1'b0;
    wip_data = ip + 16'd1;
    wf_en    = 1'b0;
    wf_data  = flags;

    md_start = 1'b0;

    wdst_en  = 1'b0;
    wdst_sel = d.dst;
    wdst_val = 16'h0000;

    is_cmp_str = (d.cls == C_CMPS) || (d.cls == C_SCAS);

    rn.bus_idle = (BUS_GAP || st_inta) ? xfer_done : 1'b0;

    rn.nmi_q = nmi;
    if (nmi && !r.nmi_q) rn.nmi_pend = 1'b1;

    case (r.state)
      S_NEXT: begin
        if (!dbg_hold) begin

          rn.pfx_seg_en = 1'b0;
          rn.pfx_rep    = 1'b0;
          rn.pfx_repz   = 1'b0;
          rn.step       = 4'd0;
          rn.fcnt       = 2'd0;
          rn.in_int     = 1'b0;
          rn.inhibit    = 1'b0;
          rn.ip_start   = ip;

          if (!r.inhibit && r.trap_arm) begin
            rn.trap_arm = 1'b0;
            `CPU_INT(8'd1)
          end else if (!r.inhibit && r.nmi_pend) begin
            rn.nmi_pend = 1'b0;
            `CPU_INT(8'd2)
          end else if (!r.inhibit && intr && flags[F_IF]) begin
            rn.state = S_INTA;
          end else begin
            rn.trap_arm = flags[F_TF];
            rn.state    = S_FETCH;
          end
        end
      end

      S_INTA: begin
        if (xfer_done) begin
          if (r.fcnt == 2'd0) begin
            rn.fcnt = 2'd1;
          end else begin
            `CPU_INT(rdata)
          end
        end
      end

      S_FETCH: begin
        if (xfer_done) begin
          rn.opcode = rdata;
          wip_en    = 1'b1;
          rn.state  = S_DECODE;
        end
      end

      S_DECODE: begin
        rn.step = 4'd0;
        rn.fcnt = 2'd0;
        if (d.prefix) begin
          if (r.opcode[7:5] == 3'b001) begin
            rn.pfx_seg_en = 1'b1;
            rn.pfx_seg    = r.opcode[4:3];
          end else if (r.opcode[1]) begin
            rn.pfx_rep    = 1'b1;
            rn.pfx_repz   = r.opcode[0];
          end
          rn.state = S_FETCH;
        end else if (d.modrm) begin
          rn.state = S_MODRM;
        end else if (d.imm != IMM_NONE) begin
          rn.state = S_IMM;
        end else begin
          rn.state = S_EXEC;
        end
      end

      S_MODRM: begin
        if (xfer_done) begin
          rn.modrm = rdata;
          wip_en   = 1'b1;
          rn.state = S_MODRM2;
        end
      end

      S_MODRM2: begin
        rn.fcnt = 2'd0;
        rn.disp = 16'h0000;
        if (ea_disp_len != 2'd0) rn.state = S_DISP;
        else                     rn.state = S_EA;
      end

      S_DISP: begin
        if (xfer_done) begin
          wip_en = 1'b1;
          if (r.fcnt == 2'd0) begin
            if (ea_disp_len == 2'd1) begin
              rn.disp  = {{8{rdata[7]}}, rdata};
              rn.state = S_EA;
            end else begin
              rn.disp[7:0] = rdata;
              rn.fcnt      = 2'd1;
            end
          end else begin
            rn.disp[15:8] = rdata;
            rn.state      = S_EA;
          end
        end
      end

      S_EA: begin
        rn.ea_off = ea_calc;
        if (r.pfx_seg_en)   rn.ea_seg = r.pfx_seg;
        else if (ea_use_ss) rn.ea_seg = SR_SS;
        else                rn.ea_seg = SR_DS;
        rn.fcnt = 2'd0;
        if (d.imm != IMM_NONE) rn.state = S_IMM;
        else                   rn.state = S_OPER;
      end

      S_IMM: begin
        if (xfer_done) begin
          wip_en = 1'b1;
          case (r.fcnt)
            2'd0: begin
              if (d.imm == IMM_8) begin
                rn.imm   = {8'h00, rdata};
                rn.state = S_OPER;
              end else if (d.imm == IMM_8S) begin
                rn.imm   = {{8{rdata[7]}}, rdata};
                rn.state = S_OPER;
              end else begin
                rn.imm[7:0] = rdata;
                rn.fcnt     = 2'd1;
              end
            end
            2'd1: begin
              rn.imm[15:8] = rdata;
              if ((d.imm == IMM_32) || (d.imm == IMM_24)) rn.fcnt  = 2'd2;
              else                                        rn.state = S_OPER;
            end
            2'd2: begin
              if (d.imm == IMM_24) begin
                rn.imm2  = {8'h00, rdata};
                rn.state = S_OPER;
              end else begin
                rn.imm2[7:0] = rdata;
                rn.fcnt      = 2'd3;
              end
            end
            default: begin
              rn.imm2[15:8] = rdata;
              rn.state      = S_OPER;
            end
          endcase
        end
      end

      S_OPER: begin
        rn.step = 4'd0;
        if (d.rd_rm && rm_is_mem) begin
          `CPU_MEM_RD(eff_segv, eff_off, d.w)
        end else begin
          rn.state = S_EXEC;
        end
      end

      S_BUS: begin
        if (xfer_done) begin
          if (!r.b_wr) begin
            if (!r.b_hi) rn.mdr       = {8'h00, rdata};
            else         rn.mdr[15:8] = rdata;
          end
          if (r.b_w && !r.b_hi) begin
            rn.b_hi = 1'b1;
          end else begin
            rn.state = r.b_last ? S_NEXT : S_EXEC;
          end
        end
      end

      S_HALT: begin
        if (r.nmi_pend || (intr && flags[F_IF]) || r.trap_arm) rn.state = S_NEXT;
      end

      S_EXEC: begin
        if (r.in_int) begin
          case (r.step)
            4'd0: begin
              `CPU_PUSH(flags, 1'b0)
              rn.step = 4'd1;
            end
            4'd1: begin
              wf_en         = 1'b1;
              wf_data[F_IF] = 1'b0;
              wf_data[F_TF] = 1'b0;
              `CPU_PUSH(cs, 1'b0)
              rn.step = 4'd2;
            end
            4'd2: begin
              `CPU_PUSH(ip, 1'b0)
              rn.step = 4'd3;
            end
            4'd3: begin
              `CPU_MEM_RD(16'h0000, vec_off, 1'b1)
              rn.step = 4'd4;
            end
            4'd4: begin
              rn.ta = r.mdr;
              `CPU_MEM_RD(16'h0000, vec_off + 16'd2, 1'b1)
              rn.step = 4'd5;
            end
            default: begin
              wip_en    = 1'b1;
              wip_data  = r.ta;
              ws_en     = 1'b1;
              ws_idx    = SR_CS;
              ws_data   = r.mdr;
              rn.in_int = 1'b0;
              rn.state  = S_NEXT;
            end
          endcase
        end else begin

          case (d.cls)
            C_ALU: begin
              if (r.step == 4'd0) begin
                rn.ta   = dst_val;
                rn.tb   = src_val;
                rn.step = 4'd1;
              end else begin
                wf_en   = 1'b1;
                wf_data = alu_flags;
                if (alu_wr) begin
                  wdst_en  = 1'b1;
                  wdst_val = alu_res;
                end else begin
                  rn.state = S_NEXT;
                end
              end
            end

            C_MOV: begin
              wdst_en  = 1'b1;
              wdst_val = src_val;
            end

            C_XCHG: begin
              case (r.step)
                4'd0: begin
                  rn.ta   = reg_val;
                  rn.tb   = rm_val;
                  rn.step = 4'd1;
                end
                4'd1: begin
                  wa_en   = 1'b1;
                  wa_w    = d.w;
                  wa_idx  = f_reg;
                  wa_data = r.tb;
                  rn.step = 4'd2;
                end
                default: begin
                  wdst_en  = 1'b1;
                  wdst_sel = OP_RM;
                  wdst_val = r.ta;
                end
              endcase
            end

            C_XCHG_AX: begin
              wa_en    = 1'b1;
              wa_w     = 1'b1;
              wa_idx   = R_AX;
              wa_data  = opreg_val;
              wb_en    = 1'b1;
              wb_idx   = f_opreg;
              wb_data  = ax;
              rn.state = S_NEXT;
            end

            C_LEA: begin
              wa_en    = 1'b1;
              wa_w     = 1'b1;
              wa_idx   = f_reg;
              wa_data  = r.ea_off;
              rn.state = S_NEXT;
            end

            C_LXS: begin
              if (r.step == 4'd0) begin
                rn.ta = r.mdr;
                `CPU_MEM_RD(eff_segv, eff_off + 16'd2, 1'b1)
                rn.step = 4'd1;
              end else begin
                wa_en    = 1'b1;
                wa_w     = 1'b1;
                wa_idx   = f_reg;
                wa_data  = r.ta;
                ws_en    = 1'b1;
                ws_idx   = r.opcode[0] ? SR_DS : SR_ES;
                ws_data  = r.mdr;
                rn.state = S_NEXT;
              end
            end

            C_PUSH: begin
              `CPU_PUSH(push_val, 1'b1)
            end

            C_POP: begin
              if (r.step == 4'd0) begin
                `CPU_POP
                rn.step = 4'd1;
              end else begin
                wdst_en  = 1'b1;
                wdst_val = r.mdr;
              end
            end

            C_JCC: begin
              if (jcc_take) begin
                wip_en   = 1'b1;
                wip_data = ip_rel;
              end
              rn.state = S_NEXT;
            end

            C_JMP_REL: begin
              wip_en   = 1'b1;
              wip_data = ip_rel;
              rn.state = S_NEXT;
            end

            C_JMP_FAR: begin
              wip_en   = 1'b1;
              wip_data = r.imm;
              ws_en    = 1'b1;
              ws_idx   = SR_CS;
              ws_data  = r.imm2;
              rn.state = S_NEXT;
            end

            C_JMP_RM: begin
              wip_en   = 1'b1;
              wip_data = rm_val;
              rn.state = S_NEXT;
            end

            C_JMP_FARM: begin
              if (r.step == 4'd0) begin
                rn.ta = r.mdr;
                `CPU_MEM_RD(eff_segv, eff_off + 16'd2, 1'b1)
                rn.step = 4'd1;
              end else begin
                wip_en   = 1'b1;
                wip_data = r.ta;
                ws_en    = 1'b1;
                ws_idx   = SR_CS;
                ws_data  = r.mdr;
                rn.state = S_NEXT;
              end
            end

            C_CALL_REL: begin
              `CPU_PUSH(ip, 1'b1)
              wip_en   = 1'b1;
              wip_data = ip_rel;
            end

            C_CALL_RM: begin
              `CPU_PUSH(ip, 1'b1)
              wip_en   = 1'b1;
              wip_data = rm_val;
            end

            C_CALL_FAR: begin
              if (r.step == 4'd0) begin
                `CPU_PUSH(cs, 1'b0)
                rn.step = 4'd1;
              end else begin
                `CPU_PUSH(ip, 1'b1)
                wip_en   = 1'b1;
                wip_data = r.imm;
                ws_en    = 1'b1;
                ws_idx   = SR_CS;
                ws_data  = r.imm2;
              end
            end

            C_CALL_FARM: begin
              case (r.step)
                4'd0: begin
                  rn.ta = r.mdr;
                  `CPU_MEM_RD(eff_segv, eff_off + 16'd2, 1'b1)
                  rn.step = 4'd1;
                end
                4'd1: begin
                  `CPU_PUSH(cs, 1'b0)
                  rn.step = 4'd2;
                end
                default: begin
                  `CPU_PUSH(ip, 1'b1)
                  wip_en   = 1'b1;
                  wip_data = r.ta;
                  ws_en    = 1'b1;
                  ws_idx   = SR_CS;
                  ws_data  = r.mdr;
                end
              endcase
            end

            C_RET: begin
              if (r.step == 4'd0) begin
                `CPU_POP
                rn.step = 4'd1;
              end else begin
                wip_en   = 1'b1;
                wip_data = r.mdr;
                if (d.imm == IMM_16) begin
                  wb_en   = 1'b1;
                  wb_idx  = R_SP;
                  wb_data = sp + r.imm;
                end
                rn.state = S_NEXT;
              end
            end

            C_RETF: begin
              case (r.step)
                4'd0: begin
                  `CPU_POP
                  rn.step = 4'd1;
                end
                4'd1: begin
                  wip_en   = 1'b1;
                  wip_data = r.mdr;
                  `CPU_POP
                  rn.step = 4'd2;
                end
                default: begin
                  ws_en   = 1'b1;
                  ws_idx  = SR_CS;
                  ws_data = r.mdr;
                  if (d.imm == IMM_16) begin
                    wb_en   = 1'b1;
                    wb_idx  = R_SP;
                    wb_data = sp + r.imm;
                  end
                  rn.state = S_NEXT;
                end
              endcase
            end

            C_IRET: begin
              case (r.step)
                4'd0: begin
                  `CPU_POP
                  rn.step = 4'd1;
                end
                4'd1: begin
                  wip_en   = 1'b1;
                  wip_data = r.mdr;
                  `CPU_POP
                  rn.step = 4'd2;
                end
                4'd2: begin
                  ws_en   = 1'b1;
                  ws_idx  = SR_CS;
                  ws_data = r.mdr;
                  `CPU_POP
                  rn.step = 4'd3;
                end
                default: begin
                  wf_en    = 1'b1;
                  wf_data  = r.mdr;
                  rn.state = S_NEXT;
                end
              endcase
            end

            C_LOOP: begin
              wa_en   = 1'b1;
              wa_w    = 1'b1;
              wa_idx  = R_CX;
              wa_data = cx - 16'd1;
              if ((cx != 16'd1) && (r.opcode[1] || (flags[F_ZF] == r.opcode[0]))) begin
                wip_en   = 1'b1;
                wip_data = ip_rel;
              end
              rn.state = S_NEXT;
            end

            C_JCXZ: begin
              if (cx == 16'd0) begin
                wip_en   = 1'b1;
                wip_data = ip_rel;
              end
              rn.state = S_NEXT;
            end

            C_INT3: begin
              `CPU_INT(8'd3)
            end

            C_INT: begin
              `CPU_INT(r.imm[7:0])
            end

            C_INTO: begin
              if (flags[F_OF]) begin
                `CPU_INT(8'd4)
              end else begin
                rn.state = S_NEXT;
              end
            end

            C_HLT: begin
              rn.state = S_HALT;
            end

            C_FLAGOP: begin
              wf_en = 1'b1;
              case (r.opcode[3:0])
                4'h5:    wf_data[F_CF] = ~flags[F_CF];
                4'h8:    wf_data[F_CF] = 1'b0;
                4'h9:    wf_data[F_CF] = 1'b1;
                4'hA:    wf_data[F_IF] = 1'b0;
                4'hB: begin
                  wf_data[F_IF] = 1'b1;
                  rn.inhibit    = 1'b1;
                end
                4'hC:    wf_data[F_DF] = 1'b0;
                default: wf_data[F_DF] = 1'b1;
              endcase
              rn.state = S_NEXT;
            end

            C_CBW: begin
              wa_en    = 1'b1;
              wa_w     = 1'b1;
              wa_idx   = R_AX;
              wa_data  = {{8{ax[7]}}, ax[7:0]};
              rn.state = S_NEXT;
            end

            C_CWD: begin
              wa_en    = 1'b1;
              wa_w     = 1'b1;
              wa_idx   = R_DX;
              wa_data  = {16{ax[15]}};
              rn.state = S_NEXT;
            end

            C_SAHF: begin
              wf_en    = 1'b1;
              wf_data  = {flags[15:8], ax[15:8]};
              rn.state = S_NEXT;
            end

            C_LAHF: begin
              wa_en    = 1'b1;
              wa_w     = 1'b0;
              wa_idx   = 3'd4;
              wa_data  = {8'h00, flags[7:0]};
              rn.state = S_NEXT;
            end

            C_SALC: begin
              wa_en    = 1'b1;
              wa_w     = 1'b0;
              wa_idx   = 3'd0;
              wa_data  = flags[F_CF] ? 16'h00FF : 16'h0000;
              rn.state = S_NEXT;
            end

            C_XLAT: begin
              if (r.step == 4'd0) begin
                `CPU_MEM_RD(dsegv, xlat_off, 1'b0)
                rn.step = 4'd1;
              end else begin
                wa_en    = 1'b1;
                wa_w     = 1'b0;
                wa_idx   = 3'd0;
                wa_data  = r.mdr;
                rn.state = S_NEXT;
              end
            end

            C_IN: begin
              if (r.step == 4'd0) begin
                `CPU_BUS(16'h0000, io_port, d.w, 1'b0, 1'b1, 16'h0000, 1'b0)
                rn.step = 4'd1;
              end else begin
                wa_en    = 1'b1;
                wa_w     = d.w;
                wa_idx   = 3'd0;
                wa_data  = r.mdr;
                rn.state = S_NEXT;
              end
            end

            C_OUT: begin
              `CPU_BUS(16'h0000, io_port, d.w, 1'b1, 1'b1, ax, 1'b1)
            end

            C_SHIFT: begin
              case (r.step)
                4'd0: begin
                  rn.ta   = rm_val;
                  if (!r.opcode[4])     rn.cnt = {3'b000, r.imm[4:0]};
                  else if (r.opcode[1]) rn.cnt = CPU186 ? {3'b000, cx[4:0]} : cx[7:0];
                  else                  rn.cnt = 8'd1;
                  rn.step = 4'd1;
                end
                4'd1: begin
                  if (r.cnt == 8'd0) begin
                    rn.step = 4'd2;
                  end else begin
                    rn.ta   = alu_res;
                    wf_en   = 1'b1;
                    wf_data = alu_flags;
                    rn.cnt  = r.cnt - 8'd1;
                  end
                end
                default: begin
                  wdst_en  = 1'b1;
                  wdst_sel = OP_RM;
                  wdst_val = r.ta;
                end
              endcase
            end

            C_MULDIV: begin
              case (r.step)
                4'd0: begin
                  rn.ta   = rm_val;
                  rn.step = 4'd1;
                end
                4'd1: begin
                  md_start = 1'b1;
                  rn.step  = 4'd2;
                end
                default: begin
                  if (md_done) begin
                    if (r.modrm[4] && md_err) begin
                      `CPU_INT(8'd0)
                    end else begin
                      wa_en   = 1'b1;
                      wa_w    = 1'b1;
                      wa_idx  = R_AX;
                      wa_data = md_lo;
                      if (d.w) begin
                        wb_en   = 1'b1;
                        wb_idx  = R_DX;
                        wb_data = md_hi;
                      end
                      if (!r.modrm[4]) begin
                        wf_en         = 1'b1;
                        wf_data[F_CF] = md_ovf;
                        wf_data[F_OF] = md_ovf;
                      end
                      rn.state = S_NEXT;
                    end
                  end
                end
              endcase
            end

            C_AAM: begin
              case (r.step)
                4'd0: begin
                  md_start = 1'b1;
                  rn.step  = 4'd1;
                end
                4'd1: begin
                  if (md_done) begin
                    if (md_err) begin
                      wf_en         = 1'b1;
                      wf_data[F_SF] = 1'b0;
                      wf_data[F_ZF] = 1'b1;
                      wf_data[F_PF] = 1'b1;
                      `CPU_INT(8'd0)
                    end else begin
                      wa_en   = 1'b1;
                      wa_w    = 1'b1;
                      wa_idx  = R_AX;
                      wa_data = {md_lo[7:0], md_lo[15:8]};
                      rn.ta   = {8'h00, md_lo[15:8]};
                      rn.tb   = 16'h0000;
                      rn.step = 4'd2;
                    end
                  end
                end
                default: begin
                  wf_en    = 1'b1;
                  wf_data  = alu_flags;
                  rn.state = S_NEXT;
                end
              endcase
            end

            C_AAD: begin
              case (r.step)
                4'd0: begin
                  md_start = 1'b1;
                  rn.step  = 4'd1;
                end
                4'd1: begin
                  if (md_done) begin
                    rn.ta   = {8'h00, ax[7:0]};
                    rn.tb   = {8'h00, md_lo[7:0]};
                    rn.step = 4'd2;
                  end
                end
                default: begin
                  wa_en    = 1'b1;
                  wa_w     = 1'b1;
                  wa_idx   = R_AX;
                  wa_data  = {8'h00, alu_res[7:0]};
                  wf_en    = 1'b1;
                  wf_data  = alu_flags;
                  rn.state = S_NEXT;
                end
              endcase
            end

            C_PUSHA: begin
              if (r.step == 4'd0) begin
                rn.ta = sp;
                `CPU_PUSH(ax, 1'b0)
              end else begin
                `CPU_PUSH(pusha_val, (r.step == 4'd7))
              end
              rn.step = r.step + 4'd1;
            end

            C_POPA: begin
              if (r.step == 4'd0) begin
                `CPU_POP
                rn.step = 4'd1;
              end else if (r.step != 4'd8) begin
                if (popa_idx != R_SP) begin
                  wa_en   = 1'b1;
                  wa_w    = 1'b1;
                  wa_idx  = popa_idx;
                  wa_data = r.mdr;
                end
                `CPU_POP
                rn.step = r.step + 4'd1;
              end else begin
                wa_en    = 1'b1;
                wa_w     = 1'b1;
                wa_idx   = R_AX;
                wa_data  = r.mdr;
                rn.state = S_NEXT;
              end
            end

            C_BOUND: begin
              if (r.step == 4'd0) begin
                if (!rm_is_mem) begin
                  wip_en   = 1'b1;
                  wip_data = r.ip_start;
                  `CPU_INT(8'd6)
                end else begin
                  rn.ta = r.mdr;
                  `CPU_MEM_RD(eff_segv, eff_off + 16'd2, 1'b1)
                  rn.step = 4'd1;
                end
              end else if (bound_out) begin
                wip_en   = 1'b1;
                wip_data = r.ip_start;
                `CPU_INT(8'd5)
              end else begin
                rn.state = S_NEXT;
              end
            end

            C_IMUL3: begin
              case (r.step)
                4'd0: begin
                  rn.ta   = rm_val;
                  rn.step = 4'd1;
                end
                4'd1: begin
                  md_start = 1'b1;
                  rn.step  = 4'd2;
                end
                default: begin
                  if (md_done) begin
                    wa_en         = 1'b1;
                    wa_w          = 1'b1;
                    wa_idx        = f_reg;
                    wa_data       = md_lo;
                    wf_en         = 1'b1;
                    wf_data[F_CF] = md_ovf;
                    wf_data[F_OF] = md_ovf;
                    rn.state      = S_NEXT;
                  end
                end
              endcase
            end

            C_ENTER: begin
              case (r.step)
                4'd0: begin
                  rn.cnt  = {3'b000, r.imm2[4:0]};
                  rn.tb   = sp_m2;
                  rn.disp = bp;
                  `CPU_PUSH(bp, 1'b0)
                  rn.step = 4'd1;
                end
                4'd1: begin
                  if (r.cnt == 8'd0) begin
                    wa_en    = 1'b1;
                    wa_w     = 1'b1;
                    wa_idx   = R_BP;
                    wa_data  = r.tb;
                    wb_en    = 1'b1;
                    wb_idx   = R_SP;
                    wb_data  = sp - r.imm;
                    rn.state = S_NEXT;
                  end else if (r.cnt == 8'd1) begin
                    `CPU_PUSH(r.tb, 1'b0)
                    rn.step = 4'd3;
                  end else begin
                    rn.disp = r.disp - 16'd2;
                    `CPU_MEM_RD(ss, r.disp - 16'd2, 1'b1)
                    rn.step = 4'd2;
                  end
                end
                4'd2: begin
                  `CPU_PUSH(r.mdr, 1'b0)
                  rn.cnt  = r.cnt - 8'd1;
                  rn.step = 4'd1;
                end
                default: begin
                  wa_en    = 1'b1;
                  wa_w     = 1'b1;
                  wa_idx   = R_BP;
                  wa_data  = r.tb;
                  wb_en    = 1'b1;
                  wb_idx   = R_SP;
                  wb_data  = sp - r.imm;
                  rn.state = S_NEXT;
                end
              endcase
            end

            C_LEAVE: begin
              case (r.step)
                4'd0: begin
                  wb_en   = 1'b1;
                  wb_idx  = R_SP;
                  wb_data = bp;
                  rn.step = 4'd1;
                end
                4'd1: begin
                  `CPU_POP
                  rn.step = 4'd2;
                end
                default: begin
                  wa_en    = 1'b1;
                  wa_w     = 1'b1;
                  wa_idx   = R_BP;
                  wa_data  = r.mdr;
                  rn.state = S_NEXT;
                end
              endcase
            end

            C_MOVS, C_STOS, C_LODS, C_CMPS, C_SCAS, C_INS, C_OUTS: begin
              if (r.step == ST_TAIL) begin
                if (!r.pfx_rep) begin
                  rn.state = S_NEXT;
                end else begin
                  wa_en   = 1'b1;
                  wa_w    = 1'b1;
                  wa_idx  = R_CX;
                  wa_data = cx - 16'd1;
                  if (is_cmp_str && (flags[F_ZF] != r.pfx_repz)) begin
                    rn.state = S_NEXT;
                  end else if (cx == 16'd1) begin
                    rn.state = S_NEXT;
                  end else if (irq_pend) begin
                    wip_en   = 1'b1;
                    wip_data = r.ip_start;
                    rn.state = S_NEXT;
                  end else begin
                    rn.step = 4'd0;
                  end
                end
              end else if ((r.step == 4'd0) && r.pfx_rep && (cx == 16'd0)) begin
                rn.state = S_NEXT;
              end else begin
                case (d.cls)
                  C_MOVS: begin
                    if (r.step == 4'd0) begin
                      `CPU_MEM_RD(dsegv, si, d.w)
                      rn.step = 4'd1;
                    end else begin
                      `CPU_MEM_WR(es, di, d.w, r.mdr, 1'b0)
                      wa_en   = 1'b1;
                      wa_w    = 1'b1;
                      wa_idx  = R_SI;
                      wa_data = si + str_delta;
                      wb_en   = 1'b1;
                      wb_idx  = R_DI;
                      wb_data = di + str_delta;
                      rn.step = ST_TAIL;
                    end
                  end

                  C_STOS: begin
                    `CPU_MEM_WR(es, di, d.w, ax, 1'b0)
                    wb_en   = 1'b1;
                    wb_idx  = R_DI;
                    wb_data = di + str_delta;
                    rn.step = ST_TAIL;
                  end

                  C_INS: begin
                    if (r.step == 4'd0) begin
                      `CPU_BUS(16'h0000, dx, d.w, 1'b0, 1'b1, 16'h0000, 1'b0)
                      rn.step = 4'd1;
                    end else begin
                      `CPU_MEM_WR(es, di, d.w, r.mdr, 1'b0)
                      wb_en   = 1'b1;
                      wb_idx  = R_DI;
                      wb_data = di + str_delta;
                      rn.step = ST_TAIL;
                    end
                  end

                  C_OUTS: begin
                    if (r.step == 4'd0) begin
                      `CPU_MEM_RD(dsegv, si, d.w)
                      wb_en   = 1'b1;
                      wb_idx  = R_SI;
                      wb_data = si + str_delta;
                      rn.step = 4'd1;
                    end else begin
                      `CPU_BUS(16'h0000, dx, d.w, 1'b1, 1'b1, r.mdr, 1'b0)
                      rn.step = ST_TAIL;
                    end
                  end

                  C_LODS: begin
                    if (r.step == 4'd0) begin
                      `CPU_MEM_RD(dsegv, si, d.w)
                      wb_en   = 1'b1;
                      wb_idx  = R_SI;
                      wb_data = si + str_delta;
                      rn.step = 4'd1;
                    end else begin
                      wa_en   = 1'b1;
                      wa_w    = d.w;
                      wa_idx  = 3'd0;
                      wa_data = r.mdr;
                      rn.step = ST_TAIL;
                    end
                  end

                  C_CMPS: begin
                    case (r.step)
                      4'd0: begin
                        `CPU_MEM_RD(dsegv, si, d.w)
                        wb_en   = 1'b1;
                        wb_idx  = R_SI;
                        wb_data = si + str_delta;
                        rn.step = 4'd1;
                      end
                      4'd1: begin
                        rn.ta = r.mdr;
                        `CPU_MEM_RD(es, di, d.w)
                        wb_en   = 1'b1;
                        wb_idx  = R_DI;
                        wb_data = di + str_delta;
                        rn.step = 4'd2;
                      end
                      4'd2: begin
                        rn.tb   = r.mdr;
                        rn.step = 4'd3;
                      end
                      default: begin
                        wf_en   = 1'b1;
                        wf_data = alu_flags;
                        rn.step = ST_TAIL;
                      end
                    endcase
                  end

                  default: begin
                    case (r.step)
                      4'd0: begin
                        `CPU_MEM_RD(es, di, d.w)
                        wb_en   = 1'b1;
                        wb_idx  = R_DI;
                        wb_data = di + str_delta;
                        rn.step = 4'd1;
                      end
                      4'd1: begin
                        rn.ta   = acc_val;
                        rn.tb   = r.mdr;
                        rn.step = 4'd2;
                      end
                      default: begin
                        wf_en   = 1'b1;
                        wf_data = alu_flags;
                        rn.step = ST_TAIL;
                      end
                    endcase
                  end
                endcase
              end
            end

            default: begin
              rn.state = S_NEXT;
            end
          endcase
        end
      end

      default: begin
        rn.state = S_NEXT;
      end
    endcase

    if (wdst_en) begin
      rn.state = S_NEXT;
      case (wdst_sel)

        OP_RM: begin
          if (rm_is_mem) begin
            `CPU_MEM_WR(eff_segv, eff_off, d.w, wdst_val, 1'b1)
          end else begin
            wa_en   = 1'b1;
            wa_w    = d.w;
            wa_idx  = f_rm;
            wa_data = wdst_val;
          end
        end

        OP_REG: begin
          wa_en   = 1'b1;
          wa_w    = d.w;
          wa_idx  = f_reg;
          wa_data = wdst_val;
        end
        OP_ACC: begin
          wa_en   = 1'b1;
          wa_w    = d.w;
          wa_idx  = 3'd0;
          wa_data = wdst_val;
        end

        OP_OPREG: begin
          wa_en   = 1'b1;
          wa_w    = d.w;
          wa_idx  = f_opreg;
          wa_data = wdst_val;
        end

        OP_SREG: begin
          ws_en      = 1'b1;
          ws_idx     = sreg_idx;
          ws_data    = wdst_val;
          rn.inhibit = 1'b1;
        end

        OP_FLAGS: begin
          wf_en   = 1'b1;
          wf_data = wdst_val;
        end

        default: begin
        end
      endcase
    end

    if (dbg_load) begin
      rn       = '0;
      rn.nmi_q = nmi;
    end
  end

  always_ff @(posedge clk) begin
    if (rst) r <= '0;
    else     r <= rn;
  end

  `undef CPU_BUS
  `undef CPU_MEM_RD
  `undef CPU_MEM_WR
  `undef CPU_PUSH
  `undef CPU_POP
  `undef CPU_INT

endmodule
