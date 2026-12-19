module xt_disk #(
  parameter int SECTORS = 2880
)(
  input  logic        clk,
  input  logic        rst,
  input  logic        sel,
  input  logic [2:0]  port,
  input  logic        rd_done,
  input  logic        wr_done,
  input  logic [7:0]  wdata,
  output logic [7:0]  rdata,
  output logic        req,
  output logic [1:0]  cmd,
  output logic [23:0] lba,
  input  logic        done_async,
  input  logic        ready_async
);
  // sector device at 300h for the option rom

  logic       busy;
  logic       err;
  logic       done_s1, done_s2, done_s3;
  logic       ready_s1, ready_s2;

  always_comb begin
    case (port)
      3'd0:    rdata = lba[7:0];
      3'd1:    rdata = lba[15:8];
      3'd2:    rdata = lba[23:16];
      3'd3:    rdata = {busy, ready_s2, 5'b00000, err};
      3'd4:    rdata = SECTORS[7:0];
      3'd5:    rdata = SECTORS[15:8];
      3'd6:    rdata = SECTORS[23:16];
      default: rdata = 8'hFF;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      busy     <= 1'b0;
      err      <= 1'b0;
      req      <= 1'b0;
      cmd      <= 2'd0;
      lba      <= 24'd0;
      done_s1  <= 1'b0;
      done_s2  <= 1'b0;
      done_s3  <= 1'b0;
      ready_s1 <= 1'b0;
      ready_s2 <= 1'b0;
    end else begin
      done_s1  <= done_async;
      done_s2  <= done_s1;
      done_s3  <= done_s2;
      ready_s1 <= ready_async;
      ready_s2 <= ready_s1;

      if (done_s2 != done_s3) busy <= 1'b0;

      if (sel && wr_done && !busy) begin
        case (port)
          3'd0: lba[7:0]   <= wdata;
          3'd1: lba[15:8]  <= wdata;
          3'd2: lba[23:16] <= wdata;
          3'd3: begin
            if (!ready_s2 || (lba >= 24'(SECTORS)) || ((wdata != 8'd1) && (wdata != 8'd2))) begin
              err <= 1'b1;
            end else begin
              err  <= 1'b0;
              cmd  <= wdata[1:0];
              busy <= 1'b1;
              req  <= ~req;
            end
          end
          default: ;
        endcase
      end
    end
  end

endmodule
