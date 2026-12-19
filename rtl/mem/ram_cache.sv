module ram_cache #(
  parameter int LINES = 1024
)(
  input  logic         clk,
  input  logic         rst,
  input  logic [19:0]  addr,
  input  logic         sel,
  input  logic         rd,
  input  logic         wr,
  input  logic [7:0]   wdata,
  output logic [7:0]   rdata,
  output logic         ready,
  output logic         req,
  output logic         wb,
  output logic [15:0]  wb_line,
  output logic         wb_hi,
  output logic [15:0]  rd_line,
  output logic         rd_hi,
  output logic [127:0] wline,
  input  logic         done_async,
  input  logic [127:0] rline,
  input  logic         snap_save,
  input  logic         snap_load,
  output logic         snap_busy
);
  // write back cache in front of ddr3 plus save state copy

  localparam int IB = $clog2(LINES);
  localparam int TB = 16 - IB;

  logic [15:0]   line;
  logic [IB-1:0] idx;
  logic [TB-1:0] tag;
  assign line = addr[19:4];
  assign idx  = line[IB-1:0];
  assign tag  = line[15:IB];

  typedef enum logic [3:0] {C_IDLE, C_LOOK, C_WAIT, C_FILL,
                            C_SF0, C_SF1, C_SFW, C_SC, C_SCW, C_SINV, C_SDONE} state_t;
  state_t        state;
  logic [IB-1:0] f;
  logic [16:0]   cl;
  logic          smode;
  logic          sfirst;
  logic [IB-1:0] ridx;
  assign ridx = (state == C_SF0 || state == C_SF1 || state == C_SFW) ? f : idx;

  logic [127:0]  dmem [0:LINES-1];
  logic [TB+1:0] tmem [0:LINES-1];
  logic [127:0]  dq;
  logic [TB+1:0] tq;
  logic [15:0]   dwe;
  logic [127:0]  dwd;
  logic          twe;
  logic [TB+1:0] twd;
  logic [IB-1:0] widx;

  initial begin
    for (int i = 0; i < LINES; i++) begin
      tmem[i] = '0;
      dmem[i] = '0;
    end
  end

  logic [IB-1:0] q_idx;
  logic          q_ok;

  always_ff @(posedge clk) begin
    for (int b = 0; b < 16; b++)
      if (dwe[b]) dmem[widx][8*b +: 8] <= dwd[8*b +: 8];
    if (twe) tmem[widx] <= twd;
    dq    <= dmem[ridx];
    tq    <= tmem[ridx];
    q_idx <= ridx;
    q_ok  <= !(|dwe) && !twe;
  end

  logic          access, hit, fast, snap_req;
  logic [IB-1:0] m_idx;
  logic [TB-1:0] m_tag;
  logic [2:0]    done_s;
  logic          done;
  logic          dirty_f;

  assign access   = sel && (rd || wr);
  assign hit      = tq[TB+1] && (tq[TB-1:0] == tag);
  assign done     = done_s[1];
  assign rdata    = dq[8*addr[3:0] +: 8];
  assign snap_req = snap_save || snap_load;
  assign dirty_f  = tq[TB+1] && tq[TB];
  assign fast     = (state == C_IDLE) && access && q_ok && (q_idx == idx) && hit && !snap_req;

  always_comb begin
    ready = 1'b0;
    dwe   = '0;
    dwd   = {16{wdata}};
    widx  = idx;
    twe   = 1'b0;
    twd   = {1'b1, 1'b1, tag};
    case (state)
      C_IDLE: if (fast) begin
        ready = 1'b1;
        if (wr) begin
          dwe[addr[3:0]] = 1'b1;
          twe            = 1'b1;
        end
      end
      C_LOOK: if (access && hit) begin
        ready = 1'b1;
        if (wr) begin
          dwe[addr[3:0]] = 1'b1;
          twe            = 1'b1;
        end
      end
      C_FILL: begin
        dwe  = '1;
        dwd  = rline;
        widx = m_idx;
        twe  = 1'b1;
        twd  = {1'b1, 1'b0, m_tag};
      end
      C_SF1: if (dirty_f) begin
        widx = f;
        twe  = 1'b1;
        twd  = {1'b1, 1'b0, tq[TB-1:0]};
      end
      C_SINV: begin
        widx = f;
        twe  = 1'b1;
        twd  = '0;
      end
      default: ;
    endcase
  end

  always_ff @(posedge clk) begin
    done_s <= {done_s[1:0], done_async};
    if (rst) begin
      state     <= C_IDLE;
      req       <= 1'b0;
      wb        <= 1'b0;
      wb_hi     <= 1'b0;
      rd_hi     <= 1'b0;
      snap_busy <= 1'b0;
    end else begin
      case (state)
        C_IDLE: if (snap_req) begin
          snap_busy <= 1'b1;
          smode     <= snap_load;
          f         <= '0;
          cl        <= '0;
          sfirst    <= 1'b1;
          state     <= snap_load ? C_SC : C_SF0;
        end else if (access && !fast) state <= C_LOOK;
        C_LOOK: begin
          if (!access || hit) state <= C_IDLE;
          else begin
            m_idx   <= idx;
            m_tag   <= tag;
            wb      <= tq[TB+1] && tq[TB];
            wb_line <= {tq[TB-1:0], idx};
            wb_hi   <= 1'b0;
            rd_line <= line;
            rd_hi   <= 1'b0;
            wline   <= dq;
            req     <= ~req;
            state   <= C_WAIT;
          end
        end
        C_WAIT: if (done == req) state <= C_FILL;
        C_FILL: state <= C_IDLE;

        C_SF0: state <= C_SF1;
        C_SF1: begin
          if (dirty_f) begin
            wb      <= 1'b1;
            wb_line <= {tq[TB-1:0], f};
            wb_hi   <= 1'b0;
            rd_line <= {tq[TB-1:0], f};
            rd_hi   <= 1'b0;
            wline   <= dq;
            req     <= ~req;
            state   <= C_SFW;
          end else if (f == (LINES - 1)) state <= C_SC;
          else begin
            f     <= f + 1'b1;
            state <= C_SF0;
          end
        end
        C_SFW: if (done == req) begin
          if (f == (LINES - 1)) state <= C_SC;
          else begin
            f     <= f + 1'b1;
            state <= C_SF0;
          end
        end

        C_SC: begin
          wb      <= !sfirst;
          wb_line <= cl[15:0] - 16'd1;
          wb_hi   <= !smode;
          rd_line <= cl[15:0];
          rd_hi   <= smode;
          req     <= ~req;
          state   <= C_SCW;
        end
        C_SCW: if (done == req) begin
          wline  <= rline;
          sfirst <= 1'b0;
          if (cl == 17'd65536) begin
            f     <= '0;
            state <= smode ? C_SINV : C_SDONE;
          end else begin
            cl    <= cl + 17'd1;
            state <= C_SC;
          end
        end

        C_SINV: if (f == (LINES - 1)) state <= C_SDONE;
                else f <= f + 1'b1;
        C_SDONE: begin
          wb        <= 1'b0;
          wb_hi     <= 1'b0;
          rd_hi     <= 1'b0;
          snap_busy <= 1'b0;
          state     <= C_IDLE;
        end
        default: state <= C_IDLE;
      endcase
    end
  end

endmodule
