module disk_line_writer #(
  parameter logic [26:0] BASE = 27'd0
)(
  input  logic         clk,
  input  logic         rst,
  input  logic         req_async,
  input  logic [21:0]  idx,
  input  logic [127:0] data,
  output logic         done,
  output logic [26:0]  app_addr,
  output logic [2:0]   app_cmd,
  output logic         app_en,
  input  logic         app_rdy,
  output logic [63:0]  app_wdf_data,
  output logic         app_wdf_wren,
  output logic         app_wdf_end,
  input  logic         app_wdf_rdy
);
  // writes uploaded disk lines into ddr3

  logic [2:0]   req_s;
  logic         busy;
  logic [127:0] line;
  logic         cmd_done;
  logic [1:0]   wbeat;
  logic         cmd_ok, data_ok;

  always_comb begin
    app_cmd      = 3'b000;
    app_en       = busy && !cmd_done;
    app_wdf_wren = busy && (wbeat != 2'd2);
    app_wdf_end  = (wbeat == 2'd1);
    app_wdf_data = (wbeat == 2'd0) ? line[127:64] : line[63:0];
    cmd_ok       = cmd_done || (app_en && app_rdy);
    data_ok      = (wbeat == 2'd2) || (wbeat == 2'd1 && app_wdf_rdy);
  end

  always_ff @(posedge clk) begin
    req_s <= {req_s[1:0], req_async};
    if (rst) begin
      busy     <= 1'b0;
      done     <= 1'b0;
      req_s    <= 3'b000;
      cmd_done <= 1'b0;
      wbeat    <= 2'd0;
    end else if (!busy) begin
      if (req_s[2] != done) begin
        line     <= data;
        app_addr <= BASE + 27'({idx, 3'b000});
        cmd_done <= 1'b0;
        wbeat    <= 2'd0;
        busy     <= 1'b1;
      end
    end else begin
      if (cmd_ok && data_ok) begin
        busy <= 1'b0;
        done <= ~done;
      end else begin
        cmd_done <= cmd_ok;
        if (app_wdf_wren && app_wdf_rdy) wbeat <= wbeat + 2'd1;
      end
    end
  end

endmodule
