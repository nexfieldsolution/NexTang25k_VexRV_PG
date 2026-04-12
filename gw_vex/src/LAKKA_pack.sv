// LAKKA_pack.sv - VexRiscv_Lite (RV32IM, Wishbone) wrapper for Tang Primer 25K
//
// Memory map:
//   0x0000_0000 - 0x0000_3FFF : BRAM 16KB (firmware)
//   0x8000_0000+               : External peripherals (UART @ 0x10, Timer @ 0x00, GPIO @ 0x20)

module LAKKA_pack(
    input  clk,
    input  reset,
    input  debugReset,
    output ndmreset,

    input  jtag_tms,
    input  jtag_tdi,
    output jtag_tdo,
    input  jtag_tck,

    output [11:0] ext_adr,
    output [7:0] ext_do,
    input  [7:0] ext_di,
    output       ext_oe,
    output       ext_rd,  // Added for explicit read detection

    // SDRAM direct Wishbone (0x40000000 region, 32-bit)
    output        sdram_cyc,
    output        sdram_stb,
    output        sdram_we,
    output [22:0] sdram_adr,   // 32-bit word offset from 0x40000000
    output [31:0] sdram_dat_w,
    output  [3:0] sdram_sel,
    input         sdram_ack,
    input  [31:0] sdram_dat_r,

    // litedram CSR Wishbone (0xC0000000, wb_ctrl)
    output        csr_cyc,
    output        csr_stb,
    output        csr_we,
    output [11:0] csr_adr,
    output [31:0] csr_dat_w,
    output  [3:0] csr_sel,
    input         csr_ack,
    input  [31:0] csr_dat_r
);

    assign ndmreset = 1'b0;
    assign jtag_tdo = 1'b1;

    // Power-On Reset: 255 사이클 동안 리셋 유지
    reg [7:0] por_cnt = 8'hFF;
    wire por_rst = (por_cnt != 8'h00);
    always @(posedge clk) begin
        if (por_cnt != 8'h00) por_cnt <= por_cnt - 1;
    end

    wire sys_rst = reset | debugReset | por_rst;

    // iBus Wishbone
    wire        ibus_cyc, ibus_stb;
    wire [29:0] ibus_adr;

    // dBus Wishbone
    wire        dbus_cyc, dbus_stb, dbus_we;
    wire [29:0] dbus_adr;
    wire [31:0] dbus_dat_mosi;
    wire [ 3:0] dbus_sel;

    // Wishbone 30-bit word address -> 32-bit byte address
    wire [31:0] ibus_addr = {ibus_adr, 2'b00};
    wire [31:0] dbus_addr = {dbus_adr, 2'b00};
    wire        ibus_valid = ibus_cyc & ibus_stb;
    wire        dbus_valid = dbus_cyc & dbus_stb;

    // Address decode:
    //   bit31=0, bit30=0 -> BRAM  (0x00000000)
    //   bit31=0, bit30=1 -> SDRAM (0x40000000)
    //   bit31=1, bit30=0 -> peripheral (0x80000000)
    //   bit31=1, bit30=1 -> litedram CSR / wb_ctrl (0xC0000000)
    wire dbus_to_sdram  = dbus_valid & ~dbus_addr[31] &  dbus_addr[30];
    wire dbus_to_ram    = dbus_valid & ~dbus_addr[31] & ~dbus_addr[30];
    wire dbus_to_csr    = dbus_valid &  dbus_addr[31] &  dbus_addr[30];
    wire dbus_to_periph = dbus_valid &  dbus_addr[31] & ~dbus_addr[30];
    // iBus gets RAM only when dBus doesn't need it (dBus priority)
    wire ibus_to_ram    = ibus_valid & ~dbus_to_ram;

    // RAM address mux: dBus has priority
    wire [11:0] mem_adr = dbus_to_ram ? dbus_addr[13:2] : ibus_addr[13:2];
    wire [ 3:0] mem_wem = (dbus_to_ram & dbus_we) ? dbus_sel : 4'b0;
    wire        mem_we  = dbus_to_ram & dbus_we;
    wire [31:0] mem_do;

    // Peripheral bus
    assign ext_oe  = dbus_to_periph & dbus_we;
    assign ext_rd  = dbus_to_periph & ~dbus_we; // Read Enable
    assign ext_adr = dbus_addr[11:0];
    assign ext_do  = dbus_dat_mosi[7:0];

    // ACK: 1-cycle pulse per transaction
    reg ibus_ack_r;
    reg dbus_ack_r;
    reg last_dbus_to_periph;
    reg last_dbus_to_sdram;
    reg last_dbus_to_csr;

    always @(posedge clk) begin
        if (sys_rst) begin
            ibus_ack_r          <= 1'b0;
            dbus_ack_r          <= 1'b0;
            last_dbus_to_periph <= 1'b0;
            last_dbus_to_sdram  <= 1'b0;
            last_dbus_to_csr    <= 1'b0;
        end else begin
            ibus_ack_r          <= ibus_to_ram & ~ibus_ack_r;
            dbus_ack_r          <= ((dbus_to_ram | dbus_to_periph) & ~dbus_ack_r)
                                 | (dbus_to_sdram & sdram_ack & ~dbus_ack_r)
                                 | (dbus_to_csr & csr_ack & ~dbus_ack_r);
            last_dbus_to_periph <= dbus_to_periph;
            last_dbus_to_sdram  <= dbus_to_sdram;
            last_dbus_to_csr    <= dbus_to_csr;
        end
    end

    // SDRAM direct WB port (0x40000000)
    assign sdram_cyc   = dbus_cyc;
    assign sdram_stb   = dbus_to_sdram;
    assign sdram_we    = dbus_we;
    assign sdram_adr   = dbus_adr[22:0];
    assign sdram_dat_w = dbus_dat_mosi;
    assign sdram_sel   = dbus_sel;

    // litedram CSR WB port (0xC0000000) → wb_ctrl
    assign csr_cyc   = dbus_cyc;
    assign csr_stb   = dbus_to_csr;
    assign csr_we    = dbus_we;
    assign csr_adr   = dbus_adr[11:0];   // low 12 bits
    assign csr_dat_w = dbus_dat_mosi;
    assign csr_sel   = dbus_sel;

    // dBus read data mux
    wire [31:0] dbus_dat_miso = last_dbus_to_sdram  ? sdram_dat_r
                              : last_dbus_to_csr     ? csr_dat_r
                              : last_dbus_to_periph  ? {ext_di, ext_di, ext_di, ext_di}
                              : mem_do;

    VexRiscv u_cpu (
        .clk                    (clk),
        .reset                  (sys_rst),
        .externalResetVector    (32'h0000_0000),
        .timerInterrupt         (1'b0),
        .softwareInterrupt      (1'b0),
        .externalInterruptArray (32'b0),

        .iBusWishbone_CYC       (ibus_cyc),
        .iBusWishbone_STB       (ibus_stb),
        .iBusWishbone_ACK       (ibus_ack_r),
        .iBusWishbone_WE        (),
        .iBusWishbone_ADR       (ibus_adr),
        .iBusWishbone_DAT_MISO  (mem_do),
        .iBusWishbone_DAT_MOSI  (),
        .iBusWishbone_SEL       (),
        .iBusWishbone_ERR       (1'b0),
        .iBusWishbone_CTI       (),
        .iBusWishbone_BTE       (),

        .dBusWishbone_CYC       (dbus_cyc),
        .dBusWishbone_STB       (dbus_stb),
        .dBusWishbone_ACK       (dbus_ack_r),
        .dBusWishbone_WE        (dbus_we),
        .dBusWishbone_ADR       (dbus_adr),
        .dBusWishbone_DAT_MISO  (dbus_dat_miso),
        .dBusWishbone_DAT_MOSI  (dbus_dat_mosi),
        .dBusWishbone_SEL       (dbus_sel),
        .dBusWishbone_ERR       (1'b0),
        .dBusWishbone_CTI       (),
        .dBusWishbone_BTE       ()
    );

    RAM_4kx32 mem (
        .Q  (mem_do),
        .ADR(mem_adr),
        .D  (dbus_dat_mosi),
        .WEM(mem_wem),
        .WE (mem_we),
        .OE (1'b1),
        .ME (~sys_rst),
        .CLK(clk)
    );

endmodule
