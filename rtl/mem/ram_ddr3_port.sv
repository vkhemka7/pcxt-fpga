module ram_ddr3_port #(
  parameter logic [26:0] BASE = 27'h0400000
)(
  input  logic         clk,
  input  logic         rst,
  input  logic         req_async,
  input  logic         wb,
  input  logic [15:0]  wb_line,
  input  logic         wb_hi,
  input  logic [15:0]  rd_line,
  input  logic         rd_hi,
  input  logic [127:0] wline,
  output logic         done,
  output logic [127:0] rline,
  output logic [26:0]  app_addr,
  output logic [2:0]   app_cmd,
  output logic         app_en,
  input  logic         app_rdy,
  output logic [63:0]  app_wdf_data,
  output logic         app_wdf_wren,
  output logic         app_wdf_end,
  input  logic         app_wdf_rdy,
  input  logic [63:0]  app_rd_data,
  input  logic         app_rd_data_valid,
  input  logic         app_rd_data_end
);
  // ddr3 side of the cache

  typedef enum logic [1:0] {P_IDLE, P_WRITE, P_RCMD, P_RDATA} state_t;
  state_t     state;
  logic [2:0] req_s;
  logic       req;
  logic       cmd_done;
  logic [1:0] wbeat;
  logic       cmd_ok, data_ok;

  assign req = req_s[1];

  always_comb begin
    app_en       = ((state == P_WRITE) && !cmd_done) || (state == P_RCMD);
    app_cmd      = (state == P_RCMD) ? 3'b001 : 3'b000;
    app_addr     = BASE + {7'd0, (state == P_WRITE) ? {wb_hi, wb_line} : {rd_hi, rd_line}, 3'b000};
    app_wdf_wren = (state == P_WRITE) && (wbeat != 2'd2);
    app_wdf_end  = (wbeat == 2'd1);
    app_wdf_data = (wbeat == 2'd1) ? wline[127:64] : wline[63:0];
    cmd_ok       = cmd_done || (app_en && app_rdy);
    data_ok      = (wbeat == 2'd2) || (wbeat == 2'd1 && app_wdf_rdy);
  end

  always_ff @(posedge clk) begin
    req_s <= {req_s[1:0], req_async};
    if (rst) begin
      state    <= P_IDLE;
      done     <= 1'b0;
      cmd_done <= 1'b0;
      wbeat    <= 2'd0;
    end else begin
      case (state)
        P_IDLE: if (req != done) state <= wb ? P_WRITE : P_RCMD;

        P_WRITE: begin
          if (cmd_ok && data_ok) begin
            cmd_done <= 1'b0;
            wbeat    <= 2'd0;
            state    <= P_RCMD;
          end else begin
            cmd_done <= cmd_ok;
            if (app_wdf_wren && app_wdf_rdy) wbeat <= wbeat + 2'd1;
          end
        end

        P_RCMD: if (app_rdy) state <= P_RDATA;

        P_RDATA: if (app_rd_data_valid) begin
          if (!app_rd_data_end) rline[63:0] <= app_rd_data;
          else begin
            rline[127:64] <= app_rd_data;
            done          <= ~done;
            state         <= P_IDLE;
          end
        end

        default: state <= P_IDLE;
      endcase
    end
  end

endmodule
