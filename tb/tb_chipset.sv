`timescale 1ns / 1ps                              // 1 ns time unit

module tb_chipset;                                 // replays tb/vectors/chipset.vec (made by tools/test_chipset_model.py)

  logic        clk = 1'b0;                         // clock starts low
  always #5 clk = ~clk;                            // 100 MHz clock

  logic        rst;                                // reset
  int          dev;                                // chip addressed: 0 PIC, 1 PIT, 2 PPI, 3 DMA, -1 none
  logic [3:0]  port;                               // address inside the chip
  logic        rd, wr, inta, tick;                 // strobes, one clock wide
  logic [7:0]  wdata;                              // data written
  logic [7:0]  ir;                                 // PIC request lines
  logic [2:0]  gate;                               // PIT GATE inputs
  logic [3:0]  dreq;                               // DMA request lines
  logic [7:0]  pa_in, pb_in, pc_in;                // PPI input pins

  logic [7:0]  pic_rdata, pit_rdata, ppi_rdata, dma_rdata;  // read data from each chip
  logic [7:0]  pic_vector;                         // vector during the second acknowledge
  logic        intr;                               // PIC interrupt request
  logic [2:0]  pit_out;                            // PIT OUT pins
  logic [7:0]  pa_out, pb_out, pc_out, pc_is_out;  // PPI outputs and port C direction
  logic        pa_is_out, pb_is_out;               // PPI port A/B direction

  xt_pic u_pic (
    .clk    (clk),
    .rst    (rst),
    .sel    (dev == 0),
    .a0     (port[0]),
    .rd     (rd),
    .wr     (wr),
    .wdata  (wdata),
    .rdata  (pic_rdata),
    .inta   (inta),
    .vector (pic_vector),
    .ir     (ir),
    .intr   (intr),
    .in_service ()
  );

  xt_pit u_pit (
    .clk   (clk),
    .rst   (rst),
    .sel   (dev == 1),
    .addr  (port[1:0]),
    .rd    (rd),
    .wr    (wr),
    .wdata (wdata),
    .rdata (pit_rdata),
    .tick  (tick),
    .gate  (gate),
    .out   (pit_out)
  );

  xt_ppi u_ppi (
    .clk       (clk),
    .rst       (rst),
    .sel       (dev == 2),
    .addr      (port[1:0]),
    .wr        (wr),
    .wdata     (wdata),
    .rdata     (ppi_rdata),
    .pa_in     (pa_in),
    .pb_in     (pb_in),
    .pc_in     (pc_in),
    .pa_out    (pa_out),
    .pb_out    (pb_out),
    .pc_out    (pc_out),
    .pa_is_out (pa_is_out),
    .pb_is_out (pb_is_out),
    .pc_is_out (pc_is_out)
  );

  xt_dma u_dma (
    .clk   (clk),
    .rst   (rst),
    .sel   (dev == 3),
    .addr  (port),
    .rd    (rd),
    .wr    (wr),
    .wdata (wdata),
    .rdata (dma_rdata),
    .dreq  (dreq)
  );

  function automatic logic [7:0] chip_rdata(input int d);  // read data of the addressed chip
    case (d)
      0:       chip_rdata = pic_rdata;
      1:       chip_rdata = pit_rdata;
      2:       chip_rdata = ppi_rdata;
      default: chip_rdata = dma_rdata;
    endcase
  endfunction

  function automatic logic [7:0] output_sig(input int s);  // outputs the 'e' operation can check
    case (s)
      0:       output_sig = {7'd0, intr};
      1:       output_sig = {5'd0, pit_out};
      2:       output_sig = pa_out;
      3:       output_sig = pb_out;
      4:       output_sig = pc_out;
      5:       output_sig = pc_is_out;
      default: output_sig = {6'd0, pa_is_out, pb_is_out};
    endcase
  endfunction

  task automatic clock1(input int d, input logic [3:0] p, input logic r, input logic w,  // one clock with these strobes
                        input logic [7:0] wd, input logic t, input logic ia);
    dev = d;  port = p;  rd = r;  wr = w;  wdata = wd;  tick = t;  inta = ia;
    @(posedge clk);                                // the chips act on this edge
    #1;
    dev = -1;  rd = 1'b0;  wr = 1'b0;  tick = 1'b0;  inta = 1'b0;  // back to idle
  endtask

  int          fd, code, test_num, fails, test_fails, a, b, c, d;
  string       op;
  logic [7:0]  got;

  task automatic fail(input string msg);           // report one failed check
    $display("  FAIL test %0d: %s", test_num, msg);
    test_fails++;
  endtask

  initial begin
    string path;
    if (!$value$plusargs("VEC=%s", path)) path = "tb/vectors/chipset.vec";  // +VEC= overrides the file
    rst = 1'b1;  dev = -1;  port = 4'd0;  rd = 1'b0;  wr = 1'b0;  inta = 1'b0;  tick = 1'b0;  wdata = 8'h00;
    ir = 8'h00;  gate = 3'b111;  dreq = 4'h0;  pa_in = 8'h00;  pb_in = 8'h00;  pc_in = 8'h00;
    fails = 0;  test_fails = 0;  test_num = 0;
    repeat (4) @(posedge clk);                     // reset for four clocks
    #1 rst = 1'b0;

    fd = $fopen(path, "r");
    if (fd == 0) begin
      $display("ERROR: cannot open %s", path);
      $finish;
    end

    while ($fscanf(fd, "%s", op) == 1) begin       // one operation per line
      if (op == "x") break;                        // end of file marker
      case (op)
        "n": begin                                 // start of the next test
          if (test_fails != 0) fails++;
          code = $fscanf(fd, "%h", test_num);
          test_fails = 0;
        end
        "w": begin                                 // write, then an idle clock
          code = $fscanf(fd, "%h %h %h", a, b, c);
          clock1(a, b[3:0], 1'b0, 1'b1, c[7:0], 1'b0, 1'b0);
          clock1(-1, 4'd0, 1'b0, 1'b0, 8'h00, 1'b0, 1'b0);
        end
        "r": begin                                 // read and check, then an idle clock
          code = $fscanf(fd, "%h %h %h %h", a, b, c, d);
          dev = a;  port = b[3:0];
          #1 got = chip_rdata(a);                  // data is valid before the clock edge
          if ((got & d[7:0]) !== c[7:0]) fail($sformatf("read chip %0d port %h: got %h, expected %h", a, b, got, c));
          clock1(a, b[3:0], 1'b1, 1'b0, 8'h00, 1'b0, 1'b0);
          clock1(-1, 4'd0, 1'b0, 1'b0, 8'h00, 1'b0, 1'b0);
        end
        "k": begin                                 // timer ticks
          code = $fscanf(fd, "%h", a);
          repeat (a) begin
            clock1(-1, 4'd0, 1'b0, 1'b0, 8'h00, 1'b1, 1'b0);
            clock1(-1, 4'd0, 1'b0, 1'b0, 8'h00, 1'b0, 1'b0);
          end
        end
        "c": begin                                 // idle clocks
          code = $fscanf(fd, "%h", a);
          repeat (a) clock1(-1, 4'd0, 1'b0, 1'b0, 8'h00, 1'b0, 1'b0);
        end
        "s": begin                                 // set an input
          code = $fscanf(fd, "%h %h", a, b);
          case (a)
            0:       ir    = b[7:0];
            1:       gate  = b[2:0];
            2:       dreq  = b[3:0];
            3:       pa_in = b[7:0];
            4:       pb_in = b[7:0];
            default: pc_in = b[7:0];
          endcase
        end
        "e": begin                                 // check an output
          code = $fscanf(fd, "%h %h %h", a, b, c);
          #1 got = output_sig(a);
          if ((got & c[7:0]) !== b[7:0]) fail($sformatf("output %0d: got %h, expected %h (mask %h)", a, got & c[7:0], b, c));
        end
        "a": begin                                 // two acknowledge cycles, vector on the second
          code = $fscanf(fd, "%h", a);
          clock1(-1, 4'd0, 1'b0, 1'b0, 8'h00, 1'b0, 1'b1);
          clock1(-1, 4'd0, 1'b0, 1'b0, 8'h00, 1'b0, 1'b0);
          got = pic_vector;
          if (got !== a[7:0]) fail($sformatf("acknowledge: vector %h, expected %h", got, a));
          clock1(-1, 4'd0, 1'b0, 1'b0, 8'h00, 1'b0, 1'b1);
          clock1(-1, 4'd0, 1'b0, 1'b0, 8'h00, 1'b0, 1'b0);
        end
        default: begin
          $display("ERROR: unknown operation '%s' in %s", op, path);
          $finish;
        end
      endcase
    end
    if (test_fails != 0) fails++;
    $fclose(fd);

    $display("");
    $display("==== %0d tests, %0d failed (names in tb/vectors/chipset_tests.txt) ====", test_num, fails);
    if (fails == 0) $display("ALL PASSED");
    $finish;
  end

endmodule
