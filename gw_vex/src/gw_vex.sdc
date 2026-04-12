create_clock -name clk      -period 20    -waveform {0 10}    [get_ports {clk}]
create_clock -name cmos_pclk -period 13.468 -waveform {0 6.734} [get_ports {cmos_pclk}]
