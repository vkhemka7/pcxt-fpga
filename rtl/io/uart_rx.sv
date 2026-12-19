module uart_rx #(
  parameter int CLKS_PER_BIT = 27
)(
  input  logic       clk,
  input  logic       rst,
  input  logic       rxd,
  output logic [7:0] data,
  output logic       valid,
  output logic       frame_err
);
  // serial receiver

  localparam int CW = $clog2(CLKS_PER_BIT + 1);

  typedef enum logic [2:0] {R_IDLE, R_START, R_DATA, R_STOP, R_BREAK} state_t;
  state_t        state;
  logic [2:0]    sync;
  logic          rx;
  logic [CW-1:0] cnt;
  logic [2:0]    bitn;
  logic [7:0]    shift;

  assign rx = sync[2];

  always_ff @(posedge clk) begin
    sync      <= {sync[1:0], rxd};
    valid     <= 1'b0;
    frame_err <= 1'b0;
    if (rst) begin
      state <= R_IDLE;
      sync  <= 3'b111;
      cnt   <= '0;
      bitn  <= 3'd0;
    end else begin
      case (state)
        R_IDLE: if (!rx) begin
          cnt   <= CW'(CLKS_PER_BIT / 2 - 3);
          state <= R_START;
        end

        R_START: begin
          if (cnt != '0) cnt <= cnt - 1'b1;
          else if (!rx) begin
            cnt   <= CW'(CLKS_PER_BIT - 1);
            bitn  <= 3'd0;
            state <= R_DATA;
          end else state <= R_IDLE;
        end

        R_DATA: begin
          if (cnt != '0) cnt <= cnt - 1'b1;
          else begin
            shift <= {rx, shift[7:1]};
            cnt   <= CW'(CLKS_PER_BIT - 1);
            if (bitn == 3'd7) state <= R_STOP;
            bitn  <= bitn + 3'd1;
          end
        end

        R_STOP: begin
          if (cnt != '0) cnt <= cnt - 1'b1;
          else begin
            data      <= shift;
            valid     <= 1'b1;
            frame_err <= !rx;
            state     <= rx ? R_IDLE : R_BREAK;
          end
        end

        R_BREAK: if (rx) state <= R_IDLE;

        default: state <= R_IDLE;
      endcase
    end
  end

endmodule
