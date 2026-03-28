MEMORY
{
    SRAM (rwx) : ORIGIN = 0x00000000, LENGTH = 16K
}

_stack_size = 0x400;
_heap_size  = 0x200;

SECTIONS
{
    . = ORIGIN(SRAM);

    .init   : { KEEP(*(.init .init*)) } > SRAM
    .text   : { *(.text .text*) } > SRAM
    .rodata : {
        __rodata_load_start__ = .;
        __rodata_start__ = .;
        *(.rodata .rodata*)
        __rodata_end__ = .;
    } > SRAM

    .ctors : { __ctors_start__ = .; KEEP(*(.ctors)) __ctors_end__ = .; } > SRAM
    .dtors : { __dtors_start__ = .; KEEP(*(.dtors)) __dtors_end__ = .; } > SRAM

    __fast_load_start__ = .; __fast_start__ = .; __fast_end__ = .;
    __tdata_load_start__ = .; __tdata_start__ = .; __tdata_end__ = .;
    __tbss_start__ = .; __tbss_end__ = .;

    .data : {
        __data_load_start__ = .;
        __data_start__ = .;
        *(.data .data*)
        __data_end__ = .;
    } > SRAM

    .sdata : {
        __sdata_load_start__ = .;
        __sdata_start__ = .;
        *(.sdata .sdata* .sdata2 .sdata2*)
        __sdata_end__ = .;
    } > SRAM

    .bss (NOLOAD) : {
        __bss_start__ = .;
        *(.bss .bss*) *(COMMON)
        __bss_end__ = .;
    } > SRAM

    .sbss (NOLOAD) : {
        __sbss_start__ = .;
        *(.sbss .sbss*)
        __sbss_end__ = .;
    } > SRAM

    .heap (NOLOAD) : {
        __heap_start__ = .;
        . += _heap_size;
        __heap_end__ = .;
    } > SRAM

    .stack (NOLOAD) : {
        . += _stack_size;
        __stack_end__ = .;
    } > SRAM
}

__global_pointer$ = __sdata_start__ + 0x800;
