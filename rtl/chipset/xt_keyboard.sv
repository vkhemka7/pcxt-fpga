module xt_keyboard #(
  parameter int RESET_CLKS = 500_000
)(
  input  logic       clk,
  input  logic       rst,
  input  logic       kbd_clk_en,
  input  logic       kbd_clear,
  input  logic [7:0] host_data,
  input  logic       host_valid,
  output logic       host_ready,
  output logic [7:0] data,
  output logic       irq
);
  // port 60h scancode latch and irq1

  localparam int LW = $clog2(RESET_CLKS + 1);

  logic [LW-1:0] low_cnt;
  logic       full;
  logic       pend_aa;

  assign irq        = full;
  assign host_ready = kbd_clk_en && !kbd_clear && !full && !pend_aa;

  always_ff @(posedge clk) begin
    if (rst) begin
      low_cnt <= '0;
      full    <= 1'b0;
      pend_aa <= 1'b0;
      data    <= 8'h00;
    end else begin
      if (!kbd_clk_en) begin
        if (low_cnt != LW'(RESET_CLKS)) low_cnt <= low_cnt + 1'b1;
      end else begin
        if (low_cnt == LW'(RESET_CLKS)) pend_aa <= 1'b1;
        low_cnt <= '0;
      end

      if (kbd_clear) begin
        full <= 1'b0;
        data <= 8'h00;
      end else if (kbd_clk_en && !full) begin
        if (pend_aa) begin
          data    <= 8'hAA;
          full    <= 1'b1;
          pend_aa <= 1'b0;
        end else if (host_valid) begin
          data <= host_data;
          full <= 1'b1;
        end
      end
    end
  end

endmodule
