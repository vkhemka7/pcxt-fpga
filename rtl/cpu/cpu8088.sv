module cpu8088
  import cpu8088_pkg::*;
#(
  parameter bit BUS_GAP = 1'b1,
  parameter bit CPU186  = 1'b0
)(
  input  logic        clk,
  input  logic        rst,

  output logic [19:0] addr,
  output logic [7:0]  wdata,
  input  logic [7:0]  rdata,
  output logic        rd,
  output logic        wr,
  output logic        io,
  input  logic        ready,

  input  logic        intr,
  output logic        inta,
  input  logic        nmi,

  output logic [15:0] dbg_cs,
  output logic [15:0] dbg_ip,
  output logic        dbg_halted,

  input  logic                       snap_hold,
  input  logic                       snap_load,
  input  logic [DBG_WORDS-1:0][15:0] snap_state_in,
  output logic [DBG_WORDS-1:0][15:0] snap_state,
  output logic                       snap_boundary,
  output logic                       snap_inhibit
);
  // 8088 cpu top with a simple bus and save state hooks

  logic [DBG_WORDS-1:0][15:0] dbg_state;
  logic                       dbg_boundary;

  cpu8088_core #(
    .BUS_GAP (BUS_GAP),
    .CPU186  (CPU186)
  ) u_core (
    .clk          (clk),
    .rst          (rst),
    .addr         (addr),
    .wdata        (wdata),
    .rdata        (rdata),
    .rd           (rd),
    .wr           (wr),
    .io           (io),
    .inta         (inta),
    .ready        (ready),
    .intr         (intr),
    .nmi          (nmi),
    .dbg_hold     (snap_hold),
    .dbg_load     (snap_load),
    .dbg_state_in (snap_state_in),
    .dbg_state    (dbg_state),
    .dbg_boundary (dbg_boundary),
    .dbg_inhibit  (snap_inhibit),
    .dbg_halted   (dbg_halted)
  );

  assign snap_state    = dbg_state;
  assign snap_boundary = dbg_boundary;
  assign dbg_cs = dbg_state[9];
  assign dbg_ip = dbg_state[12];

endmodule
