## Pins and timing for pcxt_top that are NOT in the course file third_party/ece385/urbana_ddr3.xdc.
## Use both files. urbana_ddr3.xdc covers clk_ref_i (N15), sys_rst, DDR3, SD card, switches,
## LEDs, hex displays, ram_init_done and ram_init_error. These pins come from the Lab 7 XDC.

## HDMI
set_property -dict { PACKAGE_PIN V17 IOSTANDARD TMDS_33 } [get_ports {hdmi_tmds_clk_n}]
set_property -dict { PACKAGE_PIN U16 IOSTANDARD TMDS_33 } [get_ports {hdmi_tmds_clk_p}]
set_property -dict { PACKAGE_PIN U18 IOSTANDARD TMDS_33 } [get_ports {hdmi_tmds_data_n[0]}]
set_property -dict { PACKAGE_PIN R17 IOSTANDARD TMDS_33 } [get_ports {hdmi_tmds_data_n[1]}]
set_property -dict { PACKAGE_PIN T14 IOSTANDARD TMDS_33 } [get_ports {hdmi_tmds_data_n[2]}]
set_property -dict { PACKAGE_PIN U17 IOSTANDARD TMDS_33 } [get_ports {hdmi_tmds_data_p[0]}]
set_property -dict { PACKAGE_PIN R16 IOSTANDARD TMDS_33 } [get_ports {hdmi_tmds_data_p[1]}]
set_property -dict { PACKAGE_PIN R14 IOSTANDARD TMDS_33 } [get_ports {hdmi_tmds_data_p[2]}]

## USB host chip (MAX3421E) on SPI, plus its interrupt and reset
set_property -dict { PACKAGE_PIN T13 IOSTANDARD LVCMOS33 } [get_ports {gpio_usb_int_tri_i[0]}]
set_property -dict { PACKAGE_PIN V13 IOSTANDARD LVCMOS33 } [get_ports gpio_usb_rst_tri_o]
set_property -dict { PACKAGE_PIN V14 IOSTANDARD LVCMOS33 } [get_ports usb_spi_sclk]
set_property -dict { PACKAGE_PIN V15 IOSTANDARD LVCMOS33 } [get_ports usb_spi_mosi]
set_property -dict { PACKAGE_PIN U12 IOSTANDARD LVCMOS33 } [get_ports usb_spi_miso]
set_property -dict { PACKAGE_PIN T12 IOSTANDARD LVCMOS33 } [get_ports usb_spi_ss]

## MicroBlaze UART
set_property -dict { PACKAGE_PIN B16 IOSTANDARD LVCMOS33 } [get_ports uart_rtl_0_rxd]
set_property -dict { PACKAGE_PIN A16 IOSTANDARD LVCMOS33 } [get_ports uart_rtl_0_txd]

## Clock domains. The PC (25 MHz), the MIG user clock and the MicroBlaze clock only meet through
## synchronisers (xt_disk, disk_ddr3, hid_to_xt, the PC reset) and dual-clock RAM (sector_buf),
## so their paths are not timed against each other.
set_clock_groups -asynchronous \
  -group [get_clocks -include_generated_clocks -of_objects [get_pins u_clk/clk_out1]] \
  -group [get_clocks -include_generated_clocks -of_objects [get_pins u_mig/ui_clk]] \
  -group [get_clocks -include_generated_clocks -of_objects [get_pins -hierarchical -filter {NAME =~ *mb_block_i*clk_wiz*/clk_out1}]]
