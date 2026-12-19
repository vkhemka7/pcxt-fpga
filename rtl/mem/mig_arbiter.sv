module mig_arbiter (
  input  logic             clk,
  input  logic             rst,
  input  logic [2:0][26:0] m_addr,
  input  logic [2:0][2:0]  m_cmd,
  input  logic [2:0]       m_en,
  output logic [2:0]       m_rdy,
  input  logic [2:0][63:0] m_wdf_data,
  input  logic [2:0]       m_wdf_wren,
  input  logic [2:0]       m_wdf_end,
  output logic [2:0]       m_wdf_rdy,
  output logic [2:0]       m_rd_valid,
  output logic [26:0]      app_addr,
  output logic [2:0]       app_cmd,
  output logic             app_en,
  input  logic             app_rdy,
  output logic [63:0]      app_wdf_data,
  output logic             app_wdf_wren,
  output logic             app_wdf_end,
  input  logic             app_wdf_rdy,
  input  logic             app_rd_data_valid,
  input  logic             app_rd_data_end
);
  // round robin sharing of the mig

  logic       busy;
  logic [1:0] own, last;
  logic       is_rd;
  logic       cmd_dn, dat_dn;
  logic       cmd_now, dat_now;
  logic [2:0] asking;

  assign asking = m_en | m_wdf_wren;

  always_comb begin
    app_addr     = m_addr[own];
    app_cmd      = m_cmd[own];
    app_wdf_data = m_wdf_data[own];
    app_wdf_end  = m_wdf_end[own];
    app_en       = busy && !cmd_dn && m_en[own];
    app_wdf_wren = busy && !is_rd && !dat_dn && m_wdf_wren[own];
    m_rdy        = 3'b000;
    m_wdf_rdy    = 3'b000;
    m_rd_valid   = 3'b000;
    if (busy) begin
      m_rdy[own]      = app_rdy && !cmd_dn;
      m_wdf_rdy[own]  = app_wdf_rdy && !is_rd && !dat_dn;
      m_rd_valid[own] = app_rd_data_valid && is_rd;
    end
    cmd_now = cmd_dn || (app_en && app_rdy);
    dat_now = dat_dn || (is_rd ? (app_rd_data_valid && app_rd_data_end)
                               : (app_wdf_wren && app_wdf_rdy && app_wdf_end));
  end

  function automatic logic [1:0] next_of(input logic [1:0] l, input logic [2:0] a);
    logic [1:0] i;
    next_of = 2'd3;
    for (int k = 3; k >= 1; k--) begin
      i = 2'((int'(l) + k) % 3);
      if (a[i]) next_of = i;
    end
  endfunction

  logic [1:0] pick;
  assign pick = next_of(last, asking);

  always_ff @(posedge clk) begin
    if (rst) begin
      busy   <= 1'b0;
      own    <= 2'd0;
      last   <= 2'd2;
      is_rd  <= 1'b0;
      cmd_dn <= 1'b0;
      dat_dn <= 1'b0;
    end else if (!busy) begin
      if (pick != 2'd3) begin
        busy   <= 1'b1;
        own    <= pick;
        is_rd  <= m_en[pick] && (m_cmd[pick] == 3'b001);
        cmd_dn <= 1'b0;
        dat_dn <= 1'b0;
      end
    end else begin
      cmd_dn <= cmd_now;
      dat_dn <= dat_now;
      if (cmd_now && dat_now) begin
        busy <= 1'b0;
        last <= own;
      end else if (!cmd_dn && !m_en[own] && (is_rd || (!dat_dn && !m_wdf_wren[own]))) begin
        busy <= 1'b0;
        last <= own;
      end
    end
  end

endmodule
