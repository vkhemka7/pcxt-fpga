## USB-UART to the Mac (same pins as the MicroBlaze UART in Neelesh's urbana_pcxt.xdc), for pcxt_ddr3_top
set_property -dict {PACKAGE_PIN B16 IOSTANDARD LVCMOS33} [get_ports uart_rxd]
set_property -dict {PACKAGE_PIN A16 IOSTANDARD LVCMOS33} [get_ports uart_txd]
