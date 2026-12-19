module ddr3_test_top (
  input  logic        clk_ref_i,
  input  logic        sys_rst,
  input  logic        sys_clk_p,
  input  logic        sys_clk_n,
  output logic [12:0] ddr3_addr,
  output logic [2:0]  ddr3_ba,
  output logic        ddr3_cas_n,
  output logic        ddr3_ck_n,
  output logic        ddr3_ck_p,
  output logic        ddr3_cke,
  output logic [1:0]  ddr3_dm,
  inout  wire  [15:0] ddr3_dq,
  inout  wire  [1:0]  ddr3_dqs_n,
  inout  wire  [1:0]  ddr3_dqs_p,
  output logic        ddr3_odt,
  output logic        ddr3_ras_n,
  output logic        ddr3_reset_n,
  output logic        ddr3_we_n,
  output logic [7:0]  hex_segA,
  output logic [3:0]  hex_gridA,
  output logic [7:0]  hex_segB,
  output logic [3:0]  hex_gridB,
  input  logic [15:0] SW,
  output logic [15:0] LED
);
  // ddr3 test build

  logic         ui_clk, ui_rst, calib_done;
  logic [26:0]  app_addr;
  logic [2:0]   app_cmd;
  logic         app_en, app_rdy;
  logic [63:0]  app_wdf_data, app_rd_data;
  logic         app_wdf_wren, app_wdf_end, app_wdf_rdy;
  logic         app_rd_data_valid, app_rd_data_end;
  logic         app_sr_active, app_ref_ack, app_zq_ack;

  mig_7series_0 u_mig (
    .ddr3_addr           (ddr3_addr),
    .ddr3_ba             (ddr3_ba),
    .ddr3_cas_n          (ddr3_cas_n),
    .ddr3_ck_n           (ddr3_ck_n),
    .ddr3_ck_p           (ddr3_ck_p),
    .ddr3_cke            (ddr3_cke),
    .ddr3_ras_n          (ddr3_ras_n),
    .ddr3_we_n           (ddr3_we_n),
    .ddr3_dq             (ddr3_dq),
    .ddr3_dqs_n          (ddr3_dqs_n),
    .ddr3_dqs_p          (ddr3_dqs_p),
    .ddr3_reset_n        (ddr3_reset_n),
    .init_calib_complete (calib_done),
    .ddr3_dm             (ddr3_dm),
    .ddr3_odt            (ddr3_odt),
    .app_addr            (app_addr),
    .app_cmd             (app_cmd),
    .app_en              (app_en),
    .app_wdf_data        (app_wdf_data),
    .app_wdf_end         (app_wdf_end),
    .app_wdf_wren        (app_wdf_wren),
    .app_rd_data         (app_rd_data),
    .app_rd_data_end     (app_rd_data_end),
    .app_rd_data_valid   (app_rd_data_valid),
    .app_rdy             (app_rdy),
    .app_wdf_rdy         (app_wdf_rdy),
    .app_sr_req          (1'b0),
    .app_ref_req         (1'b0),
    .app_zq_req          (1'b0),
    .app_sr_active       (app_sr_active),
    .app_ref_ack         (app_ref_ack),
    .app_zq_ack          (app_zq_ack),
    .ui_clk              (ui_clk),
    .ui_clk_sync_rst     (ui_rst),
    .app_wdf_mask        (8'h00),
    .sys_clk_p           (sys_clk_p),
    .sys_clk_n           (sys_clk_n),
    .clk_ref_i           (clk_ref_i),
    .device_temp         (),
    .sys_rst             (sys_rst)
  );

  logic [15:0] passes, errors;
  logic [22:0] first_err, burst;
  logic [1:0]  phase;
  logic [2:0]  dbg_state;
  logic        dbg_stuck;

  ddr3_test #(.BURSTS(1 << 23)) u_test (
    .clk               (ui_clk),
    .rst               (ui_rst),
    .calib_done        (calib_done),
    .app_addr          (app_addr),
    .app_cmd           (app_cmd),
    .app_en            (app_en),
    .app_rdy           (app_rdy),
    .app_wdf_data      (app_wdf_data),
    .app_wdf_wren      (app_wdf_wren),
    .app_wdf_end       (app_wdf_end),
    .app_wdf_rdy       (app_wdf_rdy),
    .app_rd_data       (app_rd_data),
    .app_rd_data_valid (app_rd_data_valid),
    .app_rd_data_end   (app_rd_data_end),
    .passes            (passes),
    .errors            (errors),
    .first_err         (first_err),
    .phase             (phase),
    .burst             (burst),
    .dbg_state         (dbg_state),
    .dbg_stuck         (dbg_stuck)
  );

  logic [15:0] hex_a, hex_b;
  assign hex_a = SW[1] ? {9'd0, burst[22:16]}     : SW[0] ? {9'd0, first_err[22:16]} : passes;
  assign hex_b = SW[1] ? burst[15:0]               : SW[0] ? first_err[15:0]           : errors;

  hex_driver u_hexa (
    .clk      (ui_clk),
    .reset    (ui_rst),
    .in       ('{hex_a[15:12], hex_a[11:8], hex_a[7:4], hex_a[3:0]}),
    .hex_seg  (hex_segA),
    .hex_grid (hex_gridA)
  );

  hex_driver u_hexb (
    .clk      (ui_clk),
    .reset    (ui_rst),
    .in       ('{hex_b[15:12], hex_b[11:8], hex_b[7:4], hex_b[3:0]}),
    .hex_seg  (hex_segB),
    .hex_grid (hex_gridB)
  );

  assign LED = {burst[22:15], dbg_stuck, dbg_state, (errors != 16'd0), (phase == 2'd2), (phase == 2'd1), calib_done};

endmodule
