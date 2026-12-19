`timescale 1ns / 1ps                              // 1 ns time unit

module tb_system;                                  // boots the BIOS and a floppy image on xt_system, prints the text screen

  localparam int RAM_KB = 192;                     // same settings as tools/run_system_model.py --ram 192
  localparam longint TICK_STEP = 64'd1 << 30;      // timer tick every 4 clocks (fast)
  localparam int KB_RESET_CLKS = 200;              // short keyboard reset hold
  localparam int LINE_CLKS = 40;                   // short CGA status timing
  localparam int ACTIVE_CLKS = 28;
  localparam int FRAME_LINES = 20;
  localparam int ACTIVE_LINES = 14;
  localparam int SECTORS = 36352;                  // device size: A: at 0-2879, C: at 4096-36351 (disk_rom.asm)
  localparam int FLOPPY  = 2880;                   // 1.44 MB floppy image
  localparam int HDD_BASE = 4096;                  // first hard disk sector
  localparam int HDD_SIM  = 4096;                  // hard disk sectors kept in the simulation (2 MB); the rest read as zero
  localparam int DISK_DELAY = 200;                 // clocks the stand-in DDR3 side waits before serving a sector

  logic        clk = 1'b0;                         // clock starts low
  always #5 clk = ~clk;

  logic        rst;
  logic [7:0]  kb_data;                            // scancode offered to the keyboard port
  logic        kb_valid, kb_ready;
  logic        speaker, dbg_halted;
  logic [7:0]  post_code;
  logic [15:0] dbg_cs, dbg_ip;
  logic [15:0] vram_data;
  logic [7:0]  cga_mode, cga_color;
  logic [13:0] cga_start, cga_cursor;
  logic [6:0]  cga_cursor_start;
  logic [4:0]  cga_cursor_end;
  logic        disk_req, disk_done, disk_ready;    // disk handshake
  logic [1:0]  disk_cmd;
  logic [23:0] disk_lba;
  logic [8:0]  dbuf_addr;                          // stand-in DDR3 side of the sector window
  logic        dbuf_we;
  logic [7:0]  dbuf_wdata, dbuf_rdata;
  logic        vga_mode13;                         // VGA card: mode 13h picture on

  xt_system #(
    .RAM_KB        (RAM_KB),
    .BIOS_FILE     ("glabios.mem"),                // add rom/bios/glabios.mem, rom/build/disk_rom.mem to the simulation sources
    .DISK_ROM_FILE ("disk_rom.mem"),
    .DISK_SECTORS  (SECTORS),
    .TICK_STEP     (TICK_STEP),
    .KB_RESET_CLKS (KB_RESET_CLKS),
    .LINE_CLKS     (LINE_CLKS),
    .ACTIVE_CLKS   (ACTIVE_CLKS),
    .FRAME_LINES   (FRAME_LINES),
    .ACTIVE_LINES  (ACTIVE_LINES),
    .VGA           (1'b1)                          // mode 13h card in (VGATEST.COM checks it)
  ) dut (
    .clk              (clk),
    .rst              (rst),
    .turbo            (1'b1),                     // full speed
    .kb_host_data     (kb_data),
    .kb_host_valid    (kb_valid),
    .kb_host_ready    (kb_ready),
    .speaker          (speaker),
    .ext_sel          (),                          // EXT_IO = 0: no 3D engine in this top
    .ext_port         (),
    .ext_wdata        (),
    .ext_rd_done      (),
    .ext_wr_done      (),
    .ext_rdata        (8'hFF),
    .fm_sample            (),                          // no FM synthesiser in this build
    .post_code        (post_code),
    .dbg_cs           (dbg_cs),
    .dbg_ip           (dbg_ip),
    .dbg_halted       (dbg_halted),
    .vram_clk         (clk),
    .vram_addr        (13'd0),
    .vram_data        (vram_data),
    .cga_mode         (cga_mode),
    .cga_color        (cga_color),
    .cga_start        (cga_start),
    .cga_cursor       (cga_cursor),
    .cga_cursor_start (cga_cursor_start),
    .cga_cursor_end   (cga_cursor_end),
    .disk_req         (disk_req),
    .disk_cmd         (disk_cmd),
    .disk_lba         (disk_lba),
    .disk_done        (disk_done),
    .disk_ready       (disk_ready),
    .dbuf_clk         (clk),
    .dbuf_addr        (dbuf_addr),
    .dbuf_we          (dbuf_we),
    .dbuf_wdata       (dbuf_wdata),
    .dbuf_rdata       (dbuf_rdata),
    .ram_rst          (1'b0),                      // RAM_DDR3 = 0: block RAM, the DDR3 RAM ports are unused
    .ram_req          (),
    .ram_wb           (),
    .ram_wb_line      (),
    .ram_wb_hi        (),
    .ram_rd_line      (),
    .ram_rd_hi        (),
    .snap_save_req    (1'b0),                      // no save states in this build
    .snap_load_req    (1'b0),
    .snap_msg_stb     (),
    .snap_msg         (),
    .ram_wline        (),
    .ram_done         (1'b0),
    .ram_rline        (128'd0),
    .vga_mode13       (vga_mode13),
    .vga_scan_addr    (16'd0),
    .vga_scan_pix     (),
    .vga_pal_idx      (8'd0),
    .vga_pal_rgb      (),
    .scan_vblank      (1'b0)
  );

  // ---------------------------------------------------------------- stand-in for disk_ddr3 + DDR3
  byte unsigned image [0:FLOPPY*512-1];            // the floppy image
  byte unsigned hdd   [0:HDD_SIM*512-1];           // the start of the hard disk image (+HDD=)

  function automatic logic [7:0] disk_byte(input int lba, input int i);
    if (lba < FLOPPY)                                  disk_byte = image[lba * 512 + i];
    else if (lba >= HDD_BASE && lba < HDD_BASE + HDD_SIM) disk_byte = hdd[(lba - HDD_BASE) * 512 + i];
    else                                               disk_byte = 8'h00;
  endfunction

  task automatic disk_store(input int lba, input int i, input logic [7:0] d);
    if (lba < FLOPPY)                                  image[lba * 512 + i] = d;
    else if (lba >= HDD_BASE && lba < HDD_BASE + HDD_SIM) hdd[(lba - HDD_BASE) * 512 + i] = d;
  endtask
  int          disk_ops;

  initial begin
    string img, himg;
    int    fdi, n;
    disk_done = 1'b0;
    disk_ready = 1'b0;
    dbuf_addr = 9'd0;
    dbuf_we = 1'b0;
    dbuf_wdata = 8'h00;
    disk_ops = 0;
    if (!$value$plusargs("IMG=%s", img)) img = "freedos_demo.img";  // +IMG= floppy image (absolute path in Vivado)
    fdi = $fopen(img, "rb");
    if (fdi == 0) begin
      $display("No disk image %s: running without a disk", img);
    end else begin
      n = $fread(image, fdi);
      $fclose(fdi);
      $display("Loaded %0d bytes from %s", n, img);
      disk_ready = 1'b1;
    end
    for (int i = 0; i < HDD_SIM * 512; i++) hdd[i] = 8'h00;
    if ($value$plusargs("HDD=%s", himg)) begin       // +HDD= hard disk image (absolute path); only its first 2 MB are kept
      fdi = $fopen(himg, "rb");
      if (fdi == 0) $display("No hard disk image %s", himg);
      else begin
        n = $fread(hdd, fdi);
        $fclose(fdi);
        $display("Loaded %0d bytes of hard disk image from %s", n, himg);
      end
    end
    forever begin
      @(posedge clk);
      if (disk_req != disk_done) begin             // a command is waiting (the toggles differ)
        repeat (DISK_DELAY) @(posedge clk);
        for (int i = 0; i < 512; i++) begin
          dbuf_addr  <= 9'(i);
          dbuf_we    <= (disk_cmd == 2'd1);        // read command: fill the window
          dbuf_wdata <= disk_byte(int'(disk_lba), i);
          @(posedge clk);
          if (disk_cmd == 2'd2) begin              // write command: data for address i arrives one clock later
            @(posedge clk);
            disk_store(int'(disk_lba), i, dbuf_rdata);
          end
        end
        dbuf_we <= 1'b0;
        @(posedge clk);
        disk_ops++;
        disk_done <= ~disk_done;
        repeat (4) @(posedge clk);                 // let xt_disk see the toggle before checking again
      end
    end
  end

  // ---------------------------------------------------------------- screen dump
  string screen [0:24];
  string row, stop_text, cmd_text, cmd_stop;
  bit    typed = 1'b0;
  byte   ch;
  bit    changed, any_key, stop_seen, pressed;
  longint cycles, trace;

  function automatic bit has_text(input string s, input string sub);
    has_text = 1'b0;
    for (int i = 0; i + sub.len() <= s.len(); i++)
      if (s.substr(i, i + sub.len() - 1) == sub) has_text = 1'b1;
  endfunction

  task automatic print_screen();                   // characters are the even bytes: bank mem_e, word = character index
    changed = 1'b0;
    any_key = 1'b0;
    stop_seen = 1'b0;
    for (int r = 0; r < 25; r++) begin
      row = "";
      for (int c = 0; c < 80; c++) begin
        ch = dut.u_vram.mem_e[(int'(cga_start) + r * 80 + c) % 8192];
        if (ch >= 32 && ch < 127) row = {row, string'(ch)};
        else if (ch == 0)         row = {row, " "};
        else                      row = {row, "."};
      end
      if (row != screen[r]) changed = 1'b1;
      screen[r] = row;
      if (has_text(row, "Any Key")) any_key = 1'b1;
      if (stop_text.len() > 0 && has_text(row, stop_text)) stop_seen = 1'b1;
    end
    if (changed) begin
      $display("+--------------------------------------------------------------------------------+");
      for (int r = 0; r < 25; r++) $display("|%s|", screen[r]);
      $display("+--------------------------------------------------------------------------------+");
    end
  endtask

  function automatic logic [8:0] ascii_sc(input byte c);  // {shift, make code} for the characters a command needs
    if (c >= "a" && c <= "z") begin
      case (c)
        "q": ascii_sc = 9'h010; "w": ascii_sc = 9'h011; "e": ascii_sc = 9'h012; "r": ascii_sc = 9'h013;
        "t": ascii_sc = 9'h014; "y": ascii_sc = 9'h015; "u": ascii_sc = 9'h016; "i": ascii_sc = 9'h017;
        "o": ascii_sc = 9'h018; "p": ascii_sc = 9'h019; "a": ascii_sc = 9'h01E; "s": ascii_sc = 9'h01F;
        "d": ascii_sc = 9'h020; "f": ascii_sc = 9'h021; "g": ascii_sc = 9'h022; "h": ascii_sc = 9'h023;
        "j": ascii_sc = 9'h024; "k": ascii_sc = 9'h025; "l": ascii_sc = 9'h026; "z": ascii_sc = 9'h02C;
        "x": ascii_sc = 9'h02D; "c": ascii_sc = 9'h02E; "v": ascii_sc = 9'h02F; "b": ascii_sc = 9'h030;
        "n": ascii_sc = 9'h031; default: ascii_sc = 9'h032;  // m
      endcase
    end else if (c >= "1" && c <= "9") ascii_sc = 9'(8'h02 + (c - "1"));
    else begin
      case (c)
        "0":  ascii_sc = 9'h00B;
        " ":  ascii_sc = 9'h039;
        ".":  ascii_sc = 9'h034;
        "-":  ascii_sc = 9'h00C;
        "\\": ascii_sc = 9'h02B;
        ":":  ascii_sc = 9'h127;                   // shift + ;
        default: ascii_sc = 9'h039;
      endcase
    end
  endfunction

  task automatic type_line(input string t);        // type a command and Enter
    logic [8:0] k;
    for (int i = 0; i < t.len(); i++) begin
      k = ascii_sc(t[i]);
      if (k[8]) press(8'h2A);
      press(k[7:0]);
      press(k[7:0] | 8'h80);
      if (k[8]) press(8'hAA);
      repeat (20000) @(posedge clk);               // let DOS echo it
    end
    press(8'h1C);
    press(8'h9C);
  endtask

  task automatic press(input logic [7:0] code);
    kb_data  = code;
    kb_valid = 1'b1;
    do @(posedge clk); while (!kb_ready);
    #1 kb_valid = 1'b0;
  endtask

  initial begin
    if (!$value$plusargs("CYCLES=%d", cycles))   cycles = 400_000_000;  // +CYCLES= run length
    if (!$value$plusargs("TRACE=%d", trace))     trace  = 5_000_000;    // +TRACE= report interval
    if (!$value$plusargs("STOP=%s", stop_text))  stop_text = "A:\\>";   // +STOP= stop when this text shows
    if (!$value$plusargs("CMD=%s", cmd_text))    cmd_text = "";          // +CMD= then type this (spaces: use +CMD=dir_c: , _ = space)
    if (!$value$plusargs("CMDSTOP=%s", cmd_stop)) cmd_stop = "bytes free";  // and stop when this shows
    for (int r = 0; r < 25; r++) screen[r] = "";
    pressed  = 1'b0;
    kb_data  = 8'h00;
    kb_valid = 1'b0;
    rst = 1'b1;
    repeat (8) @(posedge clk);
    #1 rst = 1'b0;

    for (longint i = 0; i < cycles; i += trace) begin
      repeat (trace) @(posedge clk);
      $display("clock %0d  CS:IP %h:%h  halted=%0d  disk ops %0d", i + trace, dbg_cs, dbg_ip, dbg_halted, disk_ops);
      print_screen();
      if (stop_seen && cmd_text.len() > 0 && !typed) begin
        for (int k = 0; k < cmd_text.len(); k++) if (cmd_text[k] == "_") cmd_text[k] = " ";
        $display("Found \"%s\": typing \"%s\"", stop_text, cmd_text);
        type_line(cmd_text);
        typed     = 1'b1;
        stop_text = cmd_stop;
        stop_seen = 1'b0;
      end else if (stop_seen) begin
        $display("Found \"%s\" on screen: stopping", stop_text);
        break;
      end
      if (any_key && !pressed) begin
        $display("  (pressing Space)");
        press(8'h39);
        press(8'hB9);
        pressed = 1'b1;
      end
    end
    $finish;
  end

endmodule
