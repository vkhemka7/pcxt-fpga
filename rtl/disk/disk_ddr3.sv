module disk_ddr3 #(
  parameter logic [26:0] BASE = 27'd0
)(
  input  logic         clk,
  input  logic         rst,
  input  logic         req_async,
  input  logic [1:0]   cmd,
  input  logic [23:0]  lba,
  output logic         done,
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
  input  logic         app_rd_data_end,
  output logic [8:0]   buf_addr,
  output logic         buf_we,
  output logic [7:0]   buf_wdata,
  input  logic [7:0]   buf_rdata
);
  // copies one sector between ddr3 and the sector window

  typedef enum logic [3:0] {
    IDLE,
    RD_CMD,
    RD_DATA,
    RD_STORE,
    WR_LOAD,
    WR_CMD,
    WR_DATA0,
    WR_DATA1,
    FINISH
  } state_t;

  state_t       state;
  logic         req_s1, req_s2, req_s3;
  logic [4:0]   chunk;
  logic [4:0]   byte_i;
  logic [127:0] burst;
  logic [3:0]   prev_i;

  assign prev_i = byte_i[3:0] - 4'd1;

  assign app_addr     = BASE + {lba[18:0], chunk, 3'b000};
  assign app_wdf_data = (state == WR_DATA0) ? burst[127:64] : burst[63:0];

  always_comb begin
    app_en       = (state == RD_CMD) || (state == WR_CMD);
    app_cmd      = (state == WR_CMD) ? 3'b000 : 3'b001;
    app_wdf_wren = (state == WR_DATA0) || (state == WR_DATA1);
    app_wdf_end  = (state == WR_DATA1);
    buf_we       = (state == RD_STORE);
    buf_wdata    = burst[{byte_i[3:0], 3'b000} +: 8];
    buf_addr     = {chunk, byte_i[3:0]};
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state  <= IDLE;
      req_s1 <= 1'b0;
      req_s2 <= 1'b0;
      req_s3 <= 1'b0;
      done   <= 1'b0;
      chunk  <= 5'd0;
      byte_i <= 5'd0;
      burst  <= '0;
    end else begin
      req_s1 <= req_async;
      req_s2 <= req_s1;

      case (state)
        IDLE: begin
          chunk  <= 5'd0;
          byte_i <= 5'd0;
          if (req_s2 != req_s3) begin
            req_s3 <= req_s2;
            state  <= (cmd == 2'd2) ? WR_LOAD : RD_CMD;
          end
        end

        RD_CMD: if (app_rdy) state <= RD_DATA;

        RD_DATA: begin
          if (app_rd_data_valid) begin
            if (app_rd_data_end) begin
              burst[63:0] <= app_rd_data;
              byte_i      <= 5'd0;
              state       <= RD_STORE;
            end else begin
              burst[127:64] <= app_rd_data;
            end
          end
        end

        RD_STORE: begin
          if (byte_i == 5'd15) begin
            byte_i <= 5'd0;
            if (chunk == 5'd31) state <= FINISH;
            else begin
              chunk <= chunk + 5'd1;
              state <= RD_CMD;
            end
          end else begin
            byte_i <= byte_i + 5'd1;
          end
        end

        WR_LOAD: begin
          if (byte_i != 5'd0) burst[{prev_i, 3'b000} +: 8] <= buf_rdata;
          if (byte_i == 5'd16) begin
            byte_i <= 5'd0;
            state  <= WR_CMD;
          end else begin
            byte_i <= byte_i + 5'd1;
          end
        end

        WR_CMD:   if (app_rdy) state <= WR_DATA0;
        WR_DATA0: if (app_wdf_rdy) state <= WR_DATA1;
        WR_DATA1: begin
          if (app_wdf_rdy) begin
            if (chunk == 5'd31) state <= FINISH;
            else begin
              chunk <= chunk + 5'd1;
              state <= WR_LOAD;
            end
          end
        end

        FINISH: begin
          done  <= ~done;
          state <= IDLE;
        end

        default: state <= IDLE;
      endcase
    end
  end

endmodule
