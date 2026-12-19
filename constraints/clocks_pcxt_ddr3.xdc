## For pcxt_ddr3_top, together with the course urbana_ddr3.xdc and hdmi.xdc.
## The PC (25 MHz from clk_wiz_0) and the DDR3 controller (ui_clk) only talk through the toggle
## handshake in ram_cache / ram_ddr3_port, so their paths are not timed against each other.
set_clock_groups -asynchronous \
  -group [get_clocks -include_generated_clocks -of_objects [get_pins u_clk/clk_out1]] \
  -group [get_clocks -include_generated_clocks -of_objects [get_pins u_mig/ui_clk]]
