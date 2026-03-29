MEMORY
{
    SRAM (rwx) : ORIGIN = 0x00000000, LENGTH = 16K
}

_stack_size = 0x400;
_heap_size  = 0x200;

SECTIONS
{
    . = ORIGIN(SRAM);

    .init   : ALIGN(4) { KEEP(*(.init .init*)) } > SRAM
    .text   : ALIGN(4) { *(.text .text*) } > SRAM
    .rodata : ALIGN(4) {
        __rodata_load_start__ = .;
        __rodata_start__ = .;
        *(.rodata .rodata*)
        . = ALIGN(4);
        __rodata_end__ = .;
    } > SRAM

    .ctors : ALIGN(4) { __ctors_start__ = .; KEEP(*(.ctors)) . = ALIGN(4); __ctors_end__ = .; } > SRAM
    .dtors : ALIGN(4) { __dtors_start__ = .; KEEP(*(.dtors)) . = ALIGN(4); __dtors_end__ = .; } > SRAM

    . = ALIGN(4);
    __fast_load_start__ = .; __fast_start__ = .; __fast_end__ = .;
    __tdata_load_start__ = .; __tdata_start__ = .; __tdata_end__ = .;
    __tbss_start__ = .; __tbss_end__ = .;

    .data : ALIGN(4) {
        __data_load_start__ = .;
        __data_start__ = .;
        *(.data .data*)
        . = ALIGN(4);
        __data_end__ = .;
    } > SRAM

    .sdata : ALIGN(4) {
        __sdata_load_start__ = .;
        __sdata_start__ = .;
        *(.sdata .sdata* .sdata2 .sdata2*)
        . = ALIGN(4);
        __sdata_end__ = .;
    } > SRAM

    .bss (NOLOAD) : ALIGN(4) {
        __bss_start__ = .;
        *(.bss .bss*) *(COMMON)
        . = ALIGN(4);
        __bss_end__ = .;
    } > SRAM

    .sbss (NOLOAD) : ALIGN(4) {
        __sbss_start__ = .;
        *(.sbss .sbss*)
        . = ALIGN(4);
        __sbss_end__ = .;
    } > SRAM

    .heap (NOLOAD) : ALIGN(4) {
        __heap_start__ = .;
        . += _heap_size;
        . = ALIGN(4);
        __heap_end__ = .;
    } > SRAM

    .stack (NOLOAD) : ALIGN(16) {
        . = ALIGN(16);
        . += _stack_size;
        __stack_end__ = .;
    } > SRAM
}

__global_pointer$ = __sdata_start__ + 0x800;
