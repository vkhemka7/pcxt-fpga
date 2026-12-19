module ddr3_test #(
  parameter int BURSTS = 1 << 23
)(
  input  logic        clk,
  input  logic        rst,
  input  logic        calib_done,
  output logic [26:0] app_addr,
  output logic [2:0]  app_cmd,
  output logic        app_en,
  input  logic        app_rdy,
  output logic [63:0] app_wdf_data,
  output logic        app_wdf_wren,
  output logic        app_wdf_end,
  input  logic        app_wdf_rdy,
  input  logic [63:0] app_rd_data,
  input  logic        app_rd_data_valid,
  input  logic        app_rd_data_end,
  output logic [15:0] passes,
  output logic [15:0] errors,
  output logic [22:0] first_err,
  output logic [1:0]  phase,
  output logic [22:0] burst,
  output logic [2:0]  dbg_state,
  output logic        dbg_stuck
);
  // writes and reads back all of ddr3

  typedef enum logic [2:0] {S_WAIT = 3'd0, S_WRITE = 3'd1, S_RCMD = 3'd4, S_RDATA = 3'd5} state_t;
  state_t state;

  function automatic logic [63:0] pattern(input logic [22:0] b, input logic beat, input logic [15:0] p);
    logic [31:0] a;
    a = {9'h000, b} ^ {p, 16'h0000};
    pattern = beat ? {~a, a ^ 32'h5A5A_A5A5} : {a, ~a ^ {p, p}};
  endfunction

  logic       cmd_done;
  logic [1:0] wbeat;
  logic       cmd_ok, data_ok;

  always_comb begin
    app_en       = ((state == S_WRITE) && !cmd_done) || (state == S_RCMD);
    app_cmd      = (state == S_RCMD) ? 3'b001 : 3'b000;
    app_addr     = {1'b0, burst, 3'b000};
    app_wdf_wren = (state == S_WRITE) && (wbeat != 2'd2);
    app_wdf_end  = (wbeat == 2'd1);
    app_wdf_data = pattern(burst, wbeat == 2'd1, passes);
    cmd_ok       = cmd_done || (app_en && app_rdy);
    data_ok      = (wbeat == 2'd2) || (wbeat == 2'd1 && app_wdf_rdy);
  end

  logic last;
  assign last = (burst == 23'(BURSTS - 1));

  logic [63:0] rd_q, exp0_q, exp1_q;
  logic        rd_v, rd_e, chk_v, chk_e, chk_bad;

  always_ff @(posedge clk) begin
    rd_q    <= app_rd_data;
    rd_v    <= app_rd_data_valid && !rst;
    rd_e    <= app_rd_data_end;
    exp0_q  <= pattern(burst, 1'b0, passes);
    exp1_q  <= pattern(burst, 1'b1, passes);
    chk_v   <= rd_v && !rst;
    chk_e   <= rd_e;
    chk_bad <= rd_q != (rd_e ? exp1_q : exp0_q);
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state     <= S_WAIT;
      burst     <= '0;
      passes    <= '0;
      errors    <= '0;
      first_err <= '0;
      phase     <= 2'd0;
      cmd_done  <= 1'b0;
      wbeat     <= 2'd0;
    end else begin
      case (state)
        S_WAIT: if (calib_done) begin
          state <= S_WRITE;
          phase <= 2'd1;
        end

        S_WRITE: begin
          if (cmd_ok && data_ok) begin
            cmd_done <= 1'b0;
            wbeat    <= 2'd0;
            if (last) begin
              burst <= '0;
              state <= S_RCMD;
              phase <= 2'd2;
            end else begin
              burst <= burst + 23'd1;
            end
          end else begin
            cmd_done <= cmd_ok;
            if (app_wdf_wren && app_wdf_rdy) wbeat <= wbeat + 2'd1;
          end
        end

        S_RCMD: if (app_rdy) state <= S_RDATA;
        S_RDATA: if (chk_v) begin
          if (chk_bad) begin
            if (errors == 16'd0) first_err <= burst;
            if (errors != 16'hFFFF) errors <= errors + 16'd1;
          end
          if (chk_e) begin
            if (last) begin
              burst  <= '0;
              passes <= passes + 16'd1;
              state  <= S_WRITE;
              phase  <= 2'd1;
            end else begin
              burst <= burst + 23'd1;
              state <= S_RCMD;
            end
          end
        end

        default: state <= S_WAIT;
      endcase
    end
  end

  assign dbg_state = state;

  logic [23:0] idle;
  logic [22:0] burst_q;
  state_t      state_q;
  always_ff @(posedge clk) begin
    state_q <= state;
    burst_q <= burst;
    if (rst) begin
      idle      <= '0;
      dbg_stuck <= 1'b0;
    end else if (state != state_q || burst != burst_q || state == S_WAIT) begin
      idle <= '0;
    end else if (idle != 24'hFFFFFF) begin
      idle <= idle + 24'd1;
    end else begin
      dbg_stuck <= 1'b1;
    end
  end

endmodule
