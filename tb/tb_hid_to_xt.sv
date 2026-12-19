`timescale 1ns / 1ps                              // 1 ns time unit

module tb_hid_to_xt;                               // replays tb/vectors/kbd.vec (made by tools/test_kbd_model.py)

  logic        clk = 1'b0;                         // clock starts low
  always #5 clk = ~clk;                            // 100 MHz

  logic        rst;
  logic [31:0] gpio_a, gpio_b;                     // report inputs
  logic [7:0]  xt_data;                            // converter output
  logic        xt_valid;

  hid_to_xt #(.DELAY_CLKS(200), .RATE_CLKS(50)) dut (  // same short typematic times as the Python test
    .clk      (clk),
    .rst      (rst),
    .gpio_a   (gpio_a),
    .gpio_b   (gpio_b),
    .xt_data  (xt_data),
    .xt_valid (xt_valid),
    .xt_ready (1'b1)                               // take every byte at once
  );

  logic [7:0]  got [0:255];                       // bytes collected since the last check (plain array: xsim mis-compares queue elements)
  int          got_n;                              // how many are in got
  int          fd, code, n, a, b, fails, steps;
  string       op;

  initial begin
    string path;
    if (!$value$plusargs("VEC=%s", path)) path = "tb/vectors/kbd.vec";
    rst = 1'b1;  gpio_a = 32'h0;  gpio_b = 32'h0;  fails = 0;  steps = 0;  got_n = 0;
    repeat (4) @(posedge clk);
    #1 rst = 1'b0;
    fd = $fopen(path, "r");
    if (fd == 0) begin
      $display("ERROR: cannot open %s", path);
      $finish;
    end
    while ($fscanf(fd, "%s", op) == 1) begin
      if (op == "x") break;
      case (op)
        "r": begin                                 // new report
          code = $fscanf(fd, "%h %h", a, b);
          gpio_a = a;
          gpio_b = b;
        end
        "c": begin                                 // run clocks and collect output bytes
          code = $fscanf(fd, "%h", n);
          repeat (n) begin
            if (xt_valid && got_n < 256) begin     // sampled before the edge that takes it
              got[got_n] = xt_data;
              got_n++;
            end
            @(posedge clk);
            #1;
          end
        end
        "e": begin                                 // compare
          code = $fscanf(fd, "%h", n);
          steps++;
          if (got_n != n) begin
            $display("  FAIL step %0d: %0d bytes, expected %0d", steps - 1, got_n, n);
            fails++;
          end
          for (int i = 0; i < n; i++) begin
            code = $fscanf(fd, "%h", a);
            if (i < got_n && got[i] !== a[7:0]) begin
              $display("  FAIL step %0d byte %0d: %h, expected %h", steps - 1, i, got[i], a[7:0]);
              fails++;
            end
          end
          got_n = 0;
        end
        default: begin
          $display("ERROR: unknown operation %s", op);
          $finish;
        end
      endcase
    end
    $fclose(fd);
    $display("\n==== %0d steps, %0d failures ====", steps, fails);
    if (fails == 0) $display("ALL PASSED");
    $finish;
  end

endmodule
