set_device -name GW5A-25A GW5A-LV25MG121NC2/I1
add_file sipeed_tang_primer_25k.cst
add_file sipeed_tang_primer_25k.sdc
add_file /home/douglas/litex/pythondata-cpu-vexriscv/pythondata_cpu_vexriscv/verilog/VexRiscv.v
add_file /WORK/FPGA/Gowin/NexTang25k_VexRV_PG/build/gateware/sipeed_tang_primer_25k.v
set_option -use_mspi_as_gpio 1
set_option -use_i2c_as_gpio 1
set_option -use_ready_as_gpio 1
set_option -use_done_as_gpio 1
set_option -use_cpu_as_gpio 1
set_option -rw_check_on_ram 1
run all