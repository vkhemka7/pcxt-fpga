module cpu8088_regs
  import cpu8088_pkg::*;
(
  input  logic                         clk,
  input  logic                         rst,

  input  logic                         wa_en,
  input  logic                         wa_w,
  input  logic [2:0]                   wa_idx,
  input  logic [15:0]                  wa_data,

  input  logic                         wb_en,
  input  logic [2:0]                   wb_idx,
  input  logic [15:0]                  wb_data,

  input  logic                         ws_en,
  input  logic [1:0]                   ws_idx,
  input  logic [15:0]                  ws_data,

  input  logic                         wip_en,
  input  logic [15:0]                  wip_data,

  input  logic                         wf_en,
  input  logic [15:0]                  wf_data,

  input  logic                         ld_en,
  input  logic [DBG_WORDS-1:0][15:0]   ld_data,

  output logic [7:0][15:0]             gpr,
  output logic [3:0][15:0]             sreg,
  output logic [15:0]                  ip,
  output logic [15:0]                  flags
);
  // register file

  logic f_cf, f_pf, f_af, f_zf, f_sf, f_tf, f_if, f_df, f_of;

  assign flags = {4'b1111, f_of, f_df, f_if, f_tf, f_sf, f_zf, 1'b0, f_af, 1'b0, f_pf, 1'b1, f_cf};

  always_ff @(posedge clk) begin
    if (rst) begin
      gpr          <= '0;
      sreg[SR_ES]  <= 16'h0000;
      sreg[SR_CS]  <= 16'hFFFF;
      sreg[SR_SS]  <= 16'h0000;
      sreg[SR_DS]  <= 16'h0000;
      ip           <= 16'h0000;
      f_cf <= 1'b0;  f_pf <= 1'b0;  f_af <= 1'b0;  f_zf <= 1'b0;  f_sf <= 1'b0;
      f_tf <= 1'b0;  f_if <= 1'b0;  f_df <= 1'b0;  f_of <= 1'b0;
    end else if (ld_en) begin
      gpr[0]  <= ld_data[0];
      gpr[1]  <= ld_data[1];
      gpr[2]  <= ld_data[2];
      gpr[3]  <= ld_data[3];
      gpr[4]  <= ld_data[4];
      gpr[5]  <= ld_data[5];
      gpr[6]  <= ld_data[6];
      gpr[7]  <= ld_data[7];
      sreg[0] <= ld_data[8];
      sreg[1] <= ld_data[9];
      sreg[2] <= ld_data[10];
      sreg[3] <= ld_data[11];
      ip      <= ld_data[12];
      f_cf    <= ld_data[13][F_CF];
      f_pf    <= ld_data[13][F_PF];
      f_af    <= ld_data[13][F_AF];
      f_zf    <= ld_data[13][F_ZF];
      f_sf    <= ld_data[13][F_SF];
      f_tf    <= ld_data[13][F_TF];
      f_if    <= ld_data[13][F_IF];
      f_df    <= ld_data[13][F_DF];
      f_of    <= ld_data[13][F_OF];
    end else begin
      if (wa_en) begin
        if (wa_w)            gpr[wa_idx]             <= wa_data;
        else if (wa_idx[2])  gpr[wa_idx[1:0]][15:8]  <= wa_data[7:0];
        else                 gpr[wa_idx[1:0]][7:0]   <= wa_data[7:0];
      end
      if (wb_en) begin
        gpr[wb_idx] <= wb_data;
      end
      if (ws_en) begin
        sreg[ws_idx] <= ws_data;
      end
      if (wip_en) begin
        ip <= wip_data;
      end
      if (wf_en) begin
        f_cf <= wf_data[F_CF];
        f_pf <= wf_data[F_PF];
        f_af <= wf_data[F_AF];
        f_zf <= wf_data[F_ZF];
        f_sf <= wf_data[F_SF];
        f_tf <= wf_data[F_TF];
        f_if <= wf_data[F_IF];
        f_df <= wf_data[F_DF];
        f_of <= wf_data[F_OF];
      end
    end
  end

endmodule
