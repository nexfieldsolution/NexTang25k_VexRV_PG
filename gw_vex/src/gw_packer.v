module gw_packer(
    input clk,        // 50MHz
    input rst,

    input debug_rst,

    output tx_p,
    input  rx_p,
    output led_ready,
    output led_done,

    // VGA (PmodVGA: j5=R/B, j6=G/HS/VS)
    output       vga_hs,
    output       vga_vs,
    output [3:0] vga_r,
    output [3:0] vga_g,
    output [3:0] vga_b,

    // SDRAM (40-pin expansion connector)
    output        sdram_clk,
    output        sdram_cs,
    output        sdram_ras,
    output        sdram_cas,
    output        sdram_we,
    output [12:0] sdram_adr,
    output [1:0]  sdram_ba,
    output [1:0]  sdram_dqm,
    inout  [15:0] sdram_dq
);

wire debug_rst_out;
wire sys_rst;

assign sys_rst = rst || debug_rst_out;


wire [9:0] ext_adr;
wire [7:0] ext_do;
reg [7:0] ext_di;
wire ext_oe;
wire ext_rd;

/* GPIO @ 0x80000000 - bit0 = led_done */
reg gpio_led;
always@(posedge clk or posedge sys_rst) begin
    if(sys_rst) gpio_led <= 1'b0;
    else if(ext_oe && ext_adr == 10'h000)
        gpio_led <= ext_do[0];
end
assign led_done = gpio_led;

reg [25:0] blink_cnt;
always@(posedge clk) blink_cnt <= blink_cnt + 1;
assign led_ready = ~blink_cnt[25]; // active-LOW


/* ===== CLOCKS ===== */

// 25MHz pixel clock for VGA (50MHz / 2)
reg clk_25;
always @(posedge clk) clk_25 <= ~clk_25;

// 50MHz @ 90° phase for SDRAM clock (PLL clkout1, ODIV=16)
// clk_133M / aux_clk removed — litedram runs at 50MHz (same as sys clk)
wire sdram_clk_p;

PLL100 sdram_pll(
    .clkout0(),           // unused
    .clkout1(sdram_clk_p), // 50MHz @ 90° phase
    .clkout2(),           // unused
    .clkin(clk)
);

IODELAY sdram_clk_dly(
    .DO(sdram_clk),
    .DF(),
    .DI(sdram_clk_p),
    .SDTAP(1'b0),
    .VALUE(1'b0),
    .DLYSTEP(8'b0)
);
defparam sdram_clk_dly.C_STATIC_DLY = 0;   // was 64; phase now set by PLL
defparam sdram_clk_dly.DYN_DLY_EN   = "FALSE";
defparam sdram_clk_dly.ADAPT_EN     = "FALSE";


/* ===== VGA MODE REGISTERS @ 0x80000300-0x30C ===== *
 * 0x300: vga_mode[2:0]  000=colorbar 001=grid 010=gray 011=single
 * 0x304: single_r[7:0]
 * 0x308: single_g[7:0]
 * 0x30C: single_b[7:0]
 */
reg [2:0] vga_mode;
reg [7:0] vga_r_val, vga_g_val, vga_b_val;

always@(posedge clk or posedge sys_rst) begin
    if(sys_rst) begin
        vga_mode  <= 3'b000; // default: color bar
        vga_r_val <= 8'hFF;
        vga_g_val <= 8'hFF;
        vga_b_val <= 8'hFF;
    end else begin
        if(ext_oe && ext_adr == 10'h300) vga_mode  <= ext_do[2:0];
        if(ext_oe && ext_adr == 10'h304) vga_r_val <= ext_do;
        if(ext_oe && ext_adr == 10'h308) vga_g_val <= ext_do;
        if(ext_oe && ext_adr == 10'h30C) vga_b_val <= ext_do;
    end
end


/* ===== UART TX/RX ===== */

wire       uart_tx_dout;
wire [7:0] uart_rx_dout;

wire [2:0] timer_adr;
wire [7:0] timer_din;
wire [7:0] timer_dout;
wire timer_wr_en;

/* Timer @ 0x80000200-0x8000021C */
assign timer_adr   = ext_adr[4:2];
assign timer_din   = ext_do;
assign timer_wr_en = ext_oe && (ext_adr >= 10'h200 && ext_adr <= 10'h21C);


/* ===== SDRAM init_done readable @ 0x80000320 bit0 =====
 * Firmware can poll this to wait for litedram init completion.
 * (MMIO write bridge removed — use 0x40000000 direct access instead)
 */
wire litedram_init_done;

/* ===== wb32to16 adapter: VexRiscv 32-bit → litedram 16-bit ===== */
wire        cpu_sdram_cyc, cpu_sdram_stb, cpu_sdram_we;
wire [22:0] cpu_sdram_adr;
wire [31:0] cpu_sdram_dat_w;
wire  [3:0] cpu_sdram_sel;
wire        cpu_sdram_ack;
wire [31:0] cpu_sdram_dat_r;

// litedram CSR WB port (0xC0000000)
wire        cpu_csr_cyc, cpu_csr_stb, cpu_csr_we;
wire [11:0] cpu_csr_adr;
wire [31:0] cpu_csr_dat_w;
wire  [3:0] cpu_csr_sel;
wire        cpu_csr_ack;
wire [31:0] cpu_csr_dat_r;

wire        wb_cyc_r, wb_stb_r, wb_we_r;
wire [23:0] wb_adr_r;
wire [15:0] wb_dat_w_r;
wire  [1:0] wb_sel_r;
wire        wb_ack;
wire [15:0] wb_dat_r;

wb32to16 u_wb32to16 (
    .clk      (clk),
    .rst      (sys_rst),
    // 32-bit master (from LAKKA_pack)
    .m_cyc    (cpu_sdram_cyc),
    .m_stb    (cpu_sdram_stb),
    .m_we     (cpu_sdram_we),
    .m_adr    (cpu_sdram_adr),
    .m_dat_w  (cpu_sdram_dat_w),
    .m_sel    (cpu_sdram_sel),
    .m_ack    (cpu_sdram_ack),
    .m_dat_r  (cpu_sdram_dat_r),
    // 16-bit slave (to litedram)
    .s_cyc    (wb_cyc_r),
    .s_stb    (wb_stb_r),
    .s_we     (wb_we_r),
    .s_adr    (wb_adr_r),
    .s_dat_w  (wb_dat_w_r),
    .s_sel    (wb_sel_r),
    .s_ack    (wb_ack),
    .s_dat_r  (wb_dat_r)
);


/* ===== ext_di MUX ===== */
always@(*)begin
    ext_di <= 8'hXX;
    if(ext_adr >= 10'h200 && ext_adr <= 10'h21C)
        ext_di <= timer_dout;
    if(ext_adr == 10'h10C)
        ext_di <= {7'b0, uart_tx_dout};
    if(ext_adr >= 10'h110 && ext_adr <= 10'h114)
        ext_di <= uart_rx_dout;
    if(ext_adr >= 10'h300 && ext_adr <= 10'h30C)
        ext_di <= {5'b0, vga_mode};
    // litedram init_done (bit0): firmware polls to wait for SDRAM ready
    if(ext_adr == 10'h320)
        ext_di <= {7'b0, litedram_init_done};
end

// JTAG tied off (pins used by VGA PMOD)
LAKKA_pack cpu(
    .clk(clk),
    .reset(sys_rst),
    .debugReset(debug_rst),
    .ndmreset(debug_rst_out),

    .jtag_tms(1'b1),
    .jtag_tdi(1'b1),
    .jtag_tdo(),
    .jtag_tck(1'b0),

    .ext_adr(ext_adr),
    .ext_do(ext_do),
    .ext_di(ext_di),
    .ext_oe(ext_oe),
    .ext_rd(ext_rd),

    // SDRAM direct Wishbone (0x40000000)
    .sdram_cyc   (cpu_sdram_cyc),
    .sdram_stb   (cpu_sdram_stb),
    .sdram_we    (cpu_sdram_we),
    .sdram_adr   (cpu_sdram_adr),
    .sdram_dat_w (cpu_sdram_dat_w),
    .sdram_sel   (cpu_sdram_sel),
    .sdram_ack   (cpu_sdram_ack),
    .sdram_dat_r (cpu_sdram_dat_r),

    // litedram CSR Wishbone (0xC0000000)
    .csr_cyc     (cpu_csr_cyc),
    .csr_stb     (cpu_csr_stb),
    .csr_we      (cpu_csr_we),
    .csr_adr     (cpu_csr_adr),
    .csr_dat_w   (cpu_csr_dat_w),
    .csr_sel     (cpu_csr_sel),
    .csr_ack     (cpu_csr_ack),
    .csr_dat_r   (cpu_csr_dat_r)
);

/* uart_tx_simp_bus: TX @ 0x80000100-0x108 */
wire [1:0] uart_tx_adr   = ext_adr[3:2];
wire [7:0] uart_tx_din   = ext_do;
wire       uart_tx_wr_en = ext_oe && (ext_adr >= 10'h100 && ext_adr <= 10'h108);

uart_tx_simp_bus uart_tx_simp(
    .clk(clk),
    .rst(sys_rst),
    .adr(uart_tx_adr),
    .din(uart_tx_din),
    .wr_en(uart_tx_wr_en),
    .tx_busy(uart_tx_dout),
    .tx_p(tx_p)
);

/* uart_rx_simp_bus: RX @ 0x80000110-0x114 */
wire [1:0] uart_rx_adr = (ext_adr >= 10'h110) ? {1'b1, ext_adr[2]} : ext_adr[3:2];

uart_rx_simp_bus uart_rx_simp(
    .clk(clk),
    .rst(sys_rst),
    .adr(uart_rx_adr),
    .din(uart_tx_din),
    .wr_en(uart_tx_wr_en),
    .rd_en(ext_rd),
    .dout(uart_rx_dout),
    .rx_ready(),
    .rx_p(rx_p)
);

timer_simp_bus timer(
    .clk(clk),
    .adr(timer_adr),
    .din(timer_din),
    .dout(timer_dout),
    .wr_en(timer_wr_en)
);


/* ===== VGA TESTPATTERN ===== */

localparam H_TOTAL  = 12'd800;
localparam H_SYNC   = 12'd96;
localparam H_BPORCH = 12'd48;
localparam H_RES    = 12'd640;
localparam V_TOTAL  = 12'd525;
localparam V_SYNC   = 12'd2;
localparam V_BPORCH = 12'd33;
localparam V_RES    = 12'd480;

wire       vga_de;
wire [7:0] tp_r, tp_g, tp_b;

testpattern u_testpattern(
    .I_pxl_clk  (clk_25),
    .I_rst_n    (~sys_rst),
    .I_mode     (vga_mode),
    .I_single_r (vga_r_val),
    .I_single_g (vga_g_val),
    .I_single_b (vga_b_val),
    .I_h_total  (H_TOTAL),
    .I_h_sync   (H_SYNC),
    .I_h_bporch (H_BPORCH),
    .I_h_res    (H_RES),
    .I_v_total  (V_TOTAL),
    .I_v_sync   (V_SYNC),
    .I_v_bporch (V_BPORCH),
    .I_v_res    (V_RES),
    .I_hs_pol   (1'b0),
    .I_vs_pol   (1'b0),
    .O_de       (vga_de),
    .O_hs       (vga_hs),
    .O_vs       (vga_vs),
    .O_data_r   (tp_r),
    .O_data_g   (tp_g),
    .O_data_b   (tp_b)
);

assign vga_r = vga_de ? tp_r[7:4] : 4'b0;
assign vga_g = vga_de ? tp_g[7:4] : 4'b0;
assign vga_b = vga_de ? tp_b[7:4] : 4'b0;


/* ===== LITEDRAM SDRAM CONTROLLER ===== */
litedram_sdram litedram(
    .clk                        (clk),
    .rst                        (sys_rst),

    // Status
    .init_done                  (litedram_init_done),
    .init_error                 (),

    // SDRAM pins
    .sdram_a                    (sdram_adr),
    .sdram_ba                   (sdram_ba),
    .sdram_cas_n                (sdram_cas),
    .sdram_cke                  (),          // not on sipeed SDRAM PMOD
    .sdram_cs_n                 (sdram_cs),
    .sdram_dm                   (sdram_dqm),
    .sdram_dq                   (sdram_dq),
    .sdram_ras_n                (sdram_ras),
    .sdram_we_n                 (sdram_we),

    // User Wishbone port (from wb32to16 adapter ← VexRiscv 0x40000000)
    .user_port_wishbone_0_cyc   (wb_cyc_r),
    .user_port_wishbone_0_stb   (wb_stb_r),
    .user_port_wishbone_0_we    (wb_we_r),
    .user_port_wishbone_0_adr   (wb_adr_r),
    .user_port_wishbone_0_dat_w (wb_dat_w_r),
    .user_port_wishbone_0_sel   (wb_sel_r),
    .user_port_wishbone_0_ack   (wb_ack),
    .user_port_wishbone_0_dat_r (wb_dat_r),
    .user_port_wishbone_0_err   (),

    // Control Wishbone (CSR) — connected to CPU 0xC0000000
    .wb_ctrl_cyc                (cpu_csr_cyc),
    .wb_ctrl_stb                (cpu_csr_stb),
    .wb_ctrl_we                 (cpu_csr_we),
    .wb_ctrl_adr                ({18'd0, cpu_csr_adr}),
    .wb_ctrl_dat_w              (cpu_csr_dat_w),
    .wb_ctrl_sel                (cpu_csr_sel),
    .wb_ctrl_cti                (3'd0),
    .wb_ctrl_bte                (2'd0),
    .wb_ctrl_ack                (cpu_csr_ack),
    .wb_ctrl_dat_r              (cpu_csr_dat_r),
    .wb_ctrl_err                (),

    // User domain clock/rst outputs (ignored — same as clk/rst)
    .user_clk                   (),
    .user_rst                   ()
);

endmodule
