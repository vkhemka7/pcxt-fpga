## For pcxt_ddr3_top: the board's USB host port (MAX3421E on SPI, run by the MicroBlaze) for a USB
## keyboard or a PlayStation controller. Pins as in the Lab 6.2 mb_usb_hdmi_top.xdc.
## Needed with USB_PAD = 1 and with USB_PAD = 0 (the ports exist either way).
set_property -dict { PACKAGE_PIN T13 IOSTANDARD LVCMOS33 } [get_ports {gpio_usb_int_tri_i[0]}]
set_property -dict { PACKAGE_PIN V13 IOSTANDARD LVCMOS33 } [get_ports gpio_usb_rst_tri_o]
set_property -dict { PACKAGE_PIN V14 IOSTANDARD LVCMOS33 } [get_ports usb_spi_sclk]
set_property -dict { PACKAGE_PIN V15 IOSTANDARD LVCMOS33 } [get_ports usb_spi_mosi]
set_property -dict { PACKAGE_PIN U12 IOSTANDARD LVCMOS33 } [get_ports usb_spi_miso]
set_property -dict { PACKAGE_PIN T12 IOSTANDARD LVCMOS33 } [get_ports usb_spi_ss]

## The MicroBlaze clock (block design clk_wiz_1) meets the PC clock only through the two-flop
## synchronisers in hid_to_xt and the LED status bits, so the domains are not timed against each other.
## With USB_PAD = 0 this line finds no MicroBlaze clock and Vivado warns about it: disable it then.
## USB_PAD = 1 build: clock groups on (comment them out again for USB_PAD = 0).
set_clock_groups -asynchronous \
  -group [get_clocks -include_generated_clocks -of_objects [get_pins -hierarchical -filter {NAME =~ *mb_block_i*clk_wiz_1*/clk_out1}]] \
  -group [get_clocks -include_generated_clocks -of_objects [get_pins u_clk/clk_out1]] \
  -group [get_clocks -include_generated_clocks -of_objects [get_pins u_mig/ui_clk]]
