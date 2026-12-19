module audio_dac (
  input  logic               clk,
  input  logic               rst,
  input  logic               spk,
  input  logic signed [15:0] fm,
  input  logic               full,
  input  logic               mute,
  output logic               out
);
  // mixes speaker and fm into pwm for the audio jack

  logic signed [17:0] mix, fm18;
  logic [15:0]        level;
  logic [16:0]        acc;

  always_comb begin
    fm18 = {{2{fm[15]}}, fm};
    mix  = full ? (fm18 + (spk ? 18'sd16384 : -18'sd16384))
                : ((fm18 + (spk ? 18'sd16384 : -18'sd16384)) >>> 2);
    if (mix > 18'sd32767)       level = 16'hFFFF;
    else if (mix < -18'sd32768) level = 16'h0000;
    else                        level = mix[15:0] ^ 16'h8000;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      acc <= '0;
      out <= 1'b0;
    end else begin
      acc[7:0] <= acc[7:0] + 8'd1;
      out      <= !mute && (level[15:8] > acc[7:0]);
    end
  end

endmodule
