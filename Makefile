GW_SH  = /home/douglas/Gowin/Gowin_V1.9.12.01_linux/IDE/bin/gw_sh
BOARD  = tangprimer25k
FS     = gw_vex/impl/pnr/gw_vex.fs

all: program

firmware:
	$(MAKE) -C firmware

bitstream: firmware
	cd gw_vex && $(GW_SH) build.tcl; test -f impl/pnr/gw_vex.fs

program: bitstream
	openFPGALoader --board $(BOARD) $(FS)

clean:
	$(MAKE) -C firmware clean

.PHONY: all firmware bitstream program clean
