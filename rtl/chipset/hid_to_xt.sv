module hid_to_xt #(
  parameter int DELAY_CLKS = 12_500_000,
  parameter int RATE_CLKS  = 2_500_000
)(
  input  logic        clk,
  input  logic        rst,
  input  logic [31:0] gpio_a,
  input  logic [31:0] gpio_b,
  output logic [7:0]  xt_data,
  output logic        xt_valid,
  input  logic        xt_ready
);
  // usb keyboard reports to xt scancodes

  function automatic logic [7:0] hid2xt(input logic [7:0] u);
    case (u)
      8'h04: hid2xt = 8'h1E;  8'h05: hid2xt = 8'h30;  8'h06: hid2xt = 8'h2E;  8'h07: hid2xt = 8'h20;
      8'h08: hid2xt = 8'h12;  8'h09: hid2xt = 8'h21;  8'h0A: hid2xt = 8'h22;  8'h0B: hid2xt = 8'h23;
      8'h0C: hid2xt = 8'h17;  8'h0D: hid2xt = 8'h24;  8'h0E: hid2xt = 8'h25;  8'h0F: hid2xt = 8'h26;
      8'h10: hid2xt = 8'h32;  8'h11: hid2xt = 8'h31;  8'h12: hid2xt = 8'h18;  8'h13: hid2xt = 8'h19;
      8'h14: hid2xt = 8'h10;  8'h15: hid2xt = 8'h13;  8'h16: hid2xt = 8'h1F;  8'h17: hid2xt = 8'h14;
      8'h18: hid2xt = 8'h16;  8'h19: hid2xt = 8'h2F;  8'h1A: hid2xt = 8'h11;  8'h1B: hid2xt = 8'h2D;
      8'h1C: hid2xt = 8'h15;  8'h1D: hid2xt = 8'h2C;
      8'h1E: hid2xt = 8'h02;  8'h1F: hid2xt = 8'h03;  8'h20: hid2xt = 8'h04;  8'h21: hid2xt = 8'h05;
      8'h22: hid2xt = 8'h06;  8'h23: hid2xt = 8'h07;  8'h24: hid2xt = 8'h08;  8'h25: hid2xt = 8'h09;
      8'h26: hid2xt = 8'h0A;  8'h27: hid2xt = 8'h0B;
      8'h28: hid2xt = 8'h1C;  8'h29: hid2xt = 8'h01;  8'h2A: hid2xt = 8'h0E;  8'h2B: hid2xt = 8'h0F;
      8'h2C: hid2xt = 8'h39;  8'h2D: hid2xt = 8'h0C;  8'h2E: hid2xt = 8'h0D;  8'h2F: hid2xt = 8'h1A;
      8'h30: hid2xt = 8'h1B;  8'h31: hid2xt = 8'h2B;  8'h32: hid2xt = 8'h2B;  8'h33: hid2xt = 8'h27;
      8'h34: hid2xt = 8'h28;  8'h35: hid2xt = 8'h29;  8'h36: hid2xt = 8'h33;  8'h37: hid2xt = 8'h34;
      8'h38: hid2xt = 8'h35;  8'h39: hid2xt = 8'h3A;
      8'h3A: hid2xt = 8'h3B;  8'h3B: hid2xt = 8'h3C;  8'h3C: hid2xt = 8'h3D;  8'h3D: hid2xt = 8'h3E;
      8'h3E: hid2xt = 8'h3F;  8'h3F: hid2xt = 8'h40;  8'h40: hid2xt = 8'h41;  8'h41: hid2xt = 8'h42;
      8'h42: hid2xt = 8'h43;  8'h43: hid2xt = 8'h44;  8'h44: hid2xt = 8'h57;  8'h45: hid2xt = 8'h58;
      8'h46: hid2xt = 8'h37;  8'h47: hid2xt = 8'h46;
      8'h49: hid2xt = 8'h52;  8'h4A: hid2xt = 8'h47;  8'h4B: hid2xt = 8'h49;  8'h4C: hid2xt = 8'h53;
      8'h4D: hid2xt = 8'h4F;  8'h4E: hid2xt = 8'h51;  8'h4F: hid2xt = 8'h4D;  8'h50: hid2xt = 8'h4B;
      8'h51: hid2xt = 8'h50;  8'h52: hid2xt = 8'h48;  8'h53: hid2xt = 8'h45;  8'h54: hid2xt = 8'h35;
      8'h55: hid2xt = 8'h37;  8'h56: hid2xt = 8'h4A;  8'h57: hid2xt = 8'h4E;  8'h58: hid2xt = 8'h1C;
      8'h59: hid2xt = 8'h4F;  8'h5A: hid2xt = 8'h50;  8'h5B: hid2xt = 8'h51;  8'h5C: hid2xt = 8'h4B;
      8'h5D: hid2xt = 8'h4C;  8'h5E: hid2xt = 8'h4D;  8'h5F: hid2xt = 8'h47;  8'h60: hid2xt = 8'h48;
      8'h61: hid2xt = 8'h49;  8'h62: hid2xt = 8'h52;  8'h63: hid2xt = 8'h53;
      default: hid2xt = 8'h00;
    endcase
  endfunction

  function automatic logic [7:0] mod2xt(input logic [2:0] i);
    case (i)
      3'd0, 3'd4: mod2xt = 8'h1D;
      3'd1:       mod2xt = 8'h2A;
      3'd5:       mod2xt = 8'h36;
      3'd2, 3'd6: mod2xt = 8'h38;
      default:    mod2xt = 8'h00;
    endcase
  endfunction

  logic [63:0] s1, s2;
  logic        tog_q;

  always_ff @(posedge clk) begin
    s1 <= {gpio_b, gpio_a};
    s2 <= s1;
  end

  logic [5:0][7:0] new_keys, old_keys;
  logic [7:0]      new_mods, old_mods;
  logic [5:0][7:0] in_keys;
  logic            rollover;

  assign in_keys  = {s2[47:40], s2[39:32], s2[31:24], s2[23:16], s2[15:8], s2[7:0]};
  assign rollover = (in_keys[0] == 8'h01);

  logic [7:0] fifo [0:15];
  logic [3:0] wp, rp;
  logic [4:0] count;
  logic       push;
  logic [7:0] push_data;

  assign xt_valid = (count != 5'd0);
  assign xt_data  = fifo[rp];

  typedef enum logic [1:0] {WAIT, MODS, BREAKS, MAKES} phase_t;
  phase_t     phase;
  logic [2:0] idx;
  logic [7:0] rep_key;
  localparam int RW = $clog2(DELAY_CLKS + 1);
  logic [RW-1:0] rep_cnt;
  logic       in_new, in_old;
  logic [7:0] key_now;

  always_comb begin
    key_now = (phase == BREAKS) ? old_keys[idx] : new_keys[idx];
    in_new  = 1'b0;
    in_old  = 1'b0;
    for (int i = 0; i < 6; i++) begin
      if (new_keys[i] == key_now) in_new = 1'b1;
      if (old_keys[i] == key_now) in_old = 1'b1;
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      tog_q    <= 1'b0;
      phase    <= WAIT;
      idx      <= 3'd0;
      new_keys <= '0;
      old_keys <= '0;
      new_mods <= 8'h00;
      old_mods <= 8'h00;
      rep_key  <= 8'h00;
      rep_cnt  <= '0;
      wp       <= 4'd0;
      rp       <= 4'd0;
      count    <= 5'd0;
    end else begin
      push      = 1'b0;
      push_data = 8'h00;
      tog_q     <= s2[63];

      case (phase)
        WAIT: begin
          if ((s2[63] != tog_q) && !rollover) begin
            old_keys <= new_keys;
            old_mods <= new_mods;
            new_keys <= in_keys;
            new_mods <= s2[55:48];
            idx      <= 3'd0;
            phase    <= MODS;
          end else if (rep_key != 8'h00) begin
            if (rep_cnt == '0) begin
              push      = 1'b1;
              push_data = hid2xt(rep_key);
              rep_cnt   <= RW'(RATE_CLKS);
            end else begin
              rep_cnt <= rep_cnt - 1'b1;
            end
          end
        end

        MODS: begin
          if ((new_mods[idx] != old_mods[idx]) && (mod2xt(idx) != 8'h00)) begin
            push      = 1'b1;
            push_data = mod2xt(idx) | (new_mods[idx] ? 8'h00 : 8'h80);
          end
          idx <= idx + 3'd1;
          if (idx == 3'd7) begin
            idx   <= 3'd0;
            phase <= BREAKS;
          end
        end

        BREAKS: begin
          if ((old_keys[idx] != 8'h00) && !in_new && (hid2xt(old_keys[idx]) != 8'h00)) begin
            push      = 1'b1;
            push_data = hid2xt(old_keys[idx]) | 8'h80;
            if (old_keys[idx] == rep_key) rep_key <= 8'h00;
          end
          if (idx == 3'd5) begin
            idx   <= 3'd0;
            phase <= MAKES;
          end else begin
            idx <= idx + 3'd1;
          end
        end

        default: begin
          if ((new_keys[idx] != 8'h00) && !in_old && (hid2xt(new_keys[idx]) != 8'h00)) begin
            push      = 1'b1;
            push_data = hid2xt(new_keys[idx]);
            rep_key   <= new_keys[idx];
            rep_cnt   <= RW'(DELAY_CLKS);
          end
          if (idx == 3'd5) begin
            idx   <= 3'd0;
            phase <= WAIT;
          end else begin
            idx <= idx + 3'd1;
          end
        end
      endcase

      if (push && (count != 5'd16)) begin
        fifo[wp] <= push_data;
        wp       <= wp + 4'd1;
      end
      if (xt_valid && xt_ready) rp <= rp + 4'd1;
      count <= count + ((push && (count != 5'd16)) ? 5'd1 : 5'd0) - ((xt_valid && xt_ready) ? 5'd1 : 5'd0);
    end
  end

endmodule
