CC      = riscv64-unknown-elf-gcc
OBJCOPY = riscv64-unknown-elf-objcopy
ARCH    = -march=rv32ec -mabi=ilp32e
CFLAGS  = $(ARCH) -Os
LDFLAGS = $(ARCH) -T memory.ld -nostartfiles -nodefaultlibs
LIBGCC  = $(shell $(CC) $(ARCH) -print-libgcc-file-name)

CRT0    = riscv_crt0.s
SRC_DIR = ../gw_vex/src
TRANSLATE = ../example/translate.py

all: Hello_world.hex

Hello_world.elf: main.c $(CRT0)
	$(CC) $(CFLAGS) $(LDFLAGS) \
	  -x assembler-with-cpp $(CRT0) \
	  -x c main.c \
	  -x none $(LIBGCC) \
	  -o $@

Hello_world.bin: Hello_world.elf
	$(OBJCOPY) -O binary $< $@

Hello_world.hex: Hello_world.bin
	cp $< ../example/Hello_world.bin
	cd ../example && python3 translate.py
	cp ../example/Hello_world.hex $(SRC_DIR)/Hello_world.hex
	@echo "Hex copied to $(SRC_DIR)/Hello_world.hex"

clean:
	rm -f Hello_world.elf Hello_world.bin Hello_world.hex

.PHONY: all clean
