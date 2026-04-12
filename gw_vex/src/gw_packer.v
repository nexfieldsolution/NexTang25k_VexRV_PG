module gw_packer(
    input clk,        // 50MHz
    input rst,

    input debug_rst,

    output tx_p,
    input  rx_p,
    output led_ready,
    output led_done,

    // VGA (PmodVGA: j5=R/B, j6=G/HS/VS) — 주석: j5/j6 = OV5640 카메라 PMOD와 핀 충돌
    // output       vga_hs,
    // output       vga_vs,
    // output [3:0] vga_r,
    // output [3:0] vga_g,
    // output [3:0] vga_b,

    // OV5640 카메라 (j5/j6 PMOD)
    inout         cmos_scl,
    inout         cmos_sda,
    input         cmos_vsync,
    input         cmos_href,
    input         cmos_pclk,
    output        cmos_xclk,
    input  [7:0]  cmos_db,
    output        cmos_rst_n,
    output        cmos_pwdn,

    // HDMI 출력 (j3 PMOD)
    output        tmds_clk_p,
    output        tmds_clk_n,
    output [2:0]  tmds_d_p,
    output [2:0]  tmds_d_n,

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


wire [11:0] ext_adr;
wire [7:0] ext_do;
reg [7:0] ext_di;
wire ext_oe;
wire ext_rd;

/* ===== MMIO 주소 맵 (firmware의 #define과 1:1 대응) =====
 * LED_BASE   0x000  bit0=led_done
 * UART_BASE  0x100  TX/RX
 * TIMER_BASE 0x200  Timer
 * SDRAM_BASE 0x300  litedram init_done
 * CAM_BASE   0x400  vsync, pclk_cnt
 * I2C_BASE   0x500  I2C read interface
 */
localparam [11:0] LED_BASE   = 12'h000;
localparam [11:0] UART_BASE  = 12'h100;
localparam [11:0] TIMER_BASE = 12'h200;
localparam [11:0] SDRAM_BASE = 12'h300;
localparam [11:0] CAM_BASE   = 12'h400;
localparam [11:0] I2C_BASE   = 12'h500;

/* GPIO @ LED_BASE - bit0 = led_done */
reg gpio_led;
always@(posedge clk or posedge sys_rst) begin
    if(sys_rst) gpio_led <= 1'b0;
    else if(ext_oe && ext_adr == LED_BASE)
        gpio_led <= ext_do[0];
end
assign led_done = gpio_led;

reg [25:0] blink_cnt;
always@(posedge clk) blink_cnt <= blink_cnt + 1;
assign led_ready = ~blink_cnt[25]; // active-LOW


/* ===== CLOCKS ===== */

// 25MHz pixel clock for VGA (50MHz / 2) — 주석: VGA 비활성화
// reg clk_25;
// always @(posedge clk) clk_25 <= ~clk_25;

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


/* ===== HDMI PLL (742.5MHz → ÷5 = 148.5MHz pixel clock) ===== */
wire hdmi_pll_lock;
wire clk_p5;   // 742.5MHz TMDS 직렬화 클럭
wire clk_p;    // 148.5MHz 픽셀 클럭

Gowin_PLL u_hdmi_pll (
    .lock   (hdmi_pll_lock),
    .clkout0(clk_p5),
    .clkin  (clk)
);

Gowin_CLKDIV u_hdmi_clkdiv (
    .clkout (clk_p),
    .hclkin (clk_p5),
    .resetn (hdmi_pll_lock)
);

/* ===== 카메라 리셋 시퀀스 ===== */
// PWDN: active HIGH (0=정상 동작, 1=power-down)
assign cmos_pwdn = 1'b0;

reg [24:0] cam_rst_cnt;
reg        cmos_rst_n_r;
reg        i2c_start;

always @(posedge clk) begin
    if (sys_rst) begin
        cam_rst_cnt  <= 0;
        cmos_rst_n_r <= 0;
        i2c_start    <= 0;
    end else if (!cmos_rst_n_r) begin
        // phase0: 42ms RST_N=0 (50MHz × 0x1FFFFFF ≈ 671ms, 충분히 대기)
        if (cam_rst_cnt == 25'h1FFFFFF) begin
            cmos_rst_n_r <= 1;
            cam_rst_cnt  <= 0;
        end else
            cam_rst_cnt <= cam_rst_cnt + 1;
    end else if (!i2c_start) begin
        // phase1: 5ms 대기 (50MHz × 250000)
        if (cam_rst_cnt == 22'd250000)
            i2c_start <= 1;
        else
            cam_rst_cnt <= cam_rst_cnt + 1;
    end
end
assign cmos_rst_n = cmos_rst_n_r;

// XCLK: 25MHz (50MHz ÷ 2)
reg clk_25m = 1'b0;
always @(posedge clk) clk_25m <= ~clk_25m;
assign cmos_xclk = clk_25m;

/* ===== I2C 설정 ===== */
wire [9:0]  lut_index;
wire [31:0] lut_data;
wire        i2c_done;
wire        i2c_error;

// I2C read interface (MMIO @ CAM_BASE+0x90~0x9C = 0x80000490~0x49C)
reg  [15:0] i2c_rd_addr_reg;  // 레지스터 주소 (firmware가 씀)
reg         i2c_rd_req_reg;   // 트리거 (firmware가 1로 셋, ack시 자동 클리어)
reg         i2c_rd_done_reg;  // 완료 플래그 (firmware가 폴링)
wire        i2c_rd_ack;       // i2c_config에서 1-cycle 펄스
wire [7:0]  i2c_rd_data;      // 읽기 결과

always @(posedge clk) begin
    if (sys_rst) begin
        i2c_rd_addr_reg <= 16'h0;
        i2c_rd_req_reg  <= 1'b0;
        i2c_rd_done_reg <= 1'b0;
    end else begin
        if (ext_oe && ext_adr == I2C_BASE + 12'h000) i2c_rd_addr_reg[15:8] <= ext_do;
        if (ext_oe && ext_adr == I2C_BASE + 12'h004) i2c_rd_addr_reg[7:0]  <= ext_do;
        if (ext_oe && ext_adr == I2C_BASE + 12'h008) begin
            i2c_rd_req_reg  <= ext_do[0];  // 1: 트리거
            i2c_rd_done_reg <= 1'b0;       // 트리거 시 done 클리어
        end
        if (i2c_rd_ack) begin
            i2c_rd_req_reg  <= 1'b0;   // 완료 시 자동 클리어
            i2c_rd_done_reg <= 1'b1;   // 완료 플래그 셋
        end
    end
end

i2c_config u_i2c_config (
    .rst           (~i2c_start),
    .clk           (clk),
    .clk_div_cnt   (16'd250),       // 50MHz / 250 / 2 = 100KHz SCL
    .i2c_addr_2byte(1'b1),
    .lut_index     (lut_index),
    .lut_dev_addr  (lut_data[31:24]),
    .lut_reg_addr  (lut_data[23:8]),
    .lut_reg_data  (lut_data[7:0]),
    .error         (i2c_error),
    .done          (i2c_done),
    .i2c_scl       (cmos_scl),
    .i2c_sda       (cmos_sda),
    .ext_rd_req    (i2c_rd_req_reg),
    .ext_rd_addr   (i2c_rd_addr_reg),
    .ext_rd_ack    (i2c_rd_ack),
    .ext_rd_data   (i2c_rd_data)
);

lut_ov5640_rgb565_1280_720 u_lut (
    .lut_index(lut_index),
    .lut_data (lut_data)
);

/* ===== 카메라 캡처 → BRAM 프레임버퍼 ===== */
wire [15:0] cmos_16bit_data;
wire        cmos_16bit_wr;

cmos_8_16bit u_cmos_8_16bit (
    .rst     (sys_rst),
    .pclk    (cmos_pclk),
    .pdata_i (cmos_db),
    .de_i    (cmos_href),
    .pdata_o (cmos_16bit_data),
    .hblank  (),
    .de_o    (cmos_16bit_wr)
);

wire        fb_wr_en;
wire [14:0] fb_wr_addr;
wire [15:0] fb_wr_data;
wire [14:0] fb_rd_addr;
wire [15:0] fb_rd_data;
wire        cam_active_hw;

cam_capture u_cam_capture (
    .pclk       (cmos_pclk),
    .rst        (sys_rst),
    .vsync      (cmos_vsync),
    .href       (cmos_href),
    .pdata      (cmos_16bit_data),
    .pdata_valid(cmos_16bit_wr),
    .wr_en      (fb_wr_en),
    .wr_addr    (fb_wr_addr),
    .wr_data    (fb_wr_data),
    .cam_active (cam_active_hw)
);

frame_buffer u_frame_buffer (
    .wr_clk  (cmos_pclk),
    .wr_en   (fb_wr_en),
    .wr_addr (fb_wr_addr),
    .wr_data (fb_wr_data),
    .rd_clk  (clk_p),
    .rd_addr (fb_rd_addr),
    .rd_data (fb_rd_data)
);

/* ===== PCLK 에지 카운터 (50MHz 도메인, firmware 폴링용) ===== */
reg pclk_s1, pclk_s2, pclk_s3;
always @(posedge clk) begin
    pclk_s1 <= cmos_pclk;
    pclk_s2 <= pclk_s1;
    pclk_s3 <= pclk_s2;
end
wire pclk_edge = pclk_s2 ^ pclk_s3;

reg [15:0] pclk_cnt;
always @(posedge clk) begin
    if (sys_rst) pclk_cnt <= 0;
    else if (pclk_edge) pclk_cnt <= pclk_cnt + 1;
end

/* ===== VSYNC watchdog (50MHz 도메인) ===== */
reg vsync_s1, vsync_s2, vsync_s3;
always @(posedge clk) begin
    vsync_s1 <= cmos_vsync;
    vsync_s2 <= vsync_s1;
    vsync_s3 <= vsync_s2;
end
wire vsync_edge_sync = (vsync_s2 & ~vsync_s3) | (~vsync_s2 & vsync_s3);

reg [24:0] vsync_wdog;
reg        vsync_present;
always @(posedge clk) begin
    if (~hdmi_pll_lock) begin
        vsync_wdog    <= 0;
        vsync_present <= 0;
    end else begin
        if (vsync_edge_sync) begin
            vsync_wdog    <= 0;
            vsync_present <= 1;
        end else begin
            if (vsync_wdog == 25'h1FFFFFF)
                vsync_present <= 0;
            else
                vsync_wdog <= vsync_wdog + 1;
        end
    end
end

/* ===== HDMI 출력 ===== */
svo_hdmi u_svo_hdmi (
    .clk         (clk_p),
    .resetn      (~sys_rst),
    .clk_pixel   (clk_p),
    .clk_5x_pixel(clk_p5),
    .locked      (hdmi_pll_lock),
    .cam_active  (vsync_present),
    .bram_addr   (fb_rd_addr),
    .bram_data   (fb_rd_data),
    .tmds_clk_n  (tmds_clk_n),
    .tmds_clk_p  (tmds_clk_p),
    .tmds_d_n    (tmds_d_n),
    .tmds_d_p    (tmds_d_p)
);

/* ===== VGA MODE REGISTERS @ 0x80000300-0x30C ===== *
 * 0x300: vga_mode[2:0]  000=colorbar 001=grid 010=gray 011=single
 * 0x304: single_r[7:0]
 * 0x308: single_g[7:0]
 * 0x30C: single_b[7:0]
 * 주석: VGA 비활성화 — j5/j6 핀을 OV5640 카메라로 사용
 */
// reg [2:0] vga_mode;
// reg [7:0] vga_r_val, vga_g_val, vga_b_val;
//
// always@(posedge clk or posedge sys_rst) begin
//     if(sys_rst) begin
//         vga_mode  <= 3'b000; // default: color bar
//         vga_r_val <= 8'hFF;
//         vga_g_val <= 8'hFF;
//         vga_b_val <= 8'hFF;
//     end else begin
//         if(ext_oe && ext_adr == 12'h300) vga_mode  <= ext_do[2:0];
//         if(ext_oe && ext_adr == 12'h304) vga_r_val <= ext_do;
//         if(ext_oe && ext_adr == 12'h308) vga_g_val <= ext_do;
//         if(ext_oe && ext_adr == 12'h30C) vga_b_val <= ext_do;
//     end
// end


/* ===== UART TX/RX ===== */

wire       uart_tx_dout;
wire [7:0] uart_rx_dout;

wire [2:0] timer_adr;
wire [7:0] timer_din;
wire [7:0] timer_dout;
wire timer_wr_en;

/* Timer @ TIMER_BASE ~ TIMER_BASE+0x1C */
assign timer_adr   = ext_adr[4:2];
assign timer_din   = ext_do;
assign timer_wr_en = ext_oe && (ext_adr >= TIMER_BASE && ext_adr <= TIMER_BASE + 12'h01C);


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

    // UART_BASE (0x100)
    if(ext_adr == UART_BASE + 12'h00C)
        ext_di <= {7'b0, uart_tx_dout};         // TX busy
    if(ext_adr >= UART_BASE + 12'h010 && ext_adr <= UART_BASE + 12'h014)
        ext_di <= uart_rx_dout;                 // RX data/status

    // TIMER_BASE (0x200)
    if(ext_adr >= TIMER_BASE && ext_adr <= TIMER_BASE + 12'h01C)
        ext_di <= timer_dout;

    // SDRAM_BASE (0x300)
    if(ext_adr == SDRAM_BASE + 12'h020)
        ext_di <= {7'b0, litedram_init_done};   // bit0=init_done

    // CAM_BASE (0x400)
    if(ext_adr == CAM_BASE + 12'h080)
        ext_di <= {5'b0, i2c_error, i2c_done, vsync_present};  // bit0=vsync, bit1=i2c_done, bit2=i2c_err
    if(ext_adr == CAM_BASE + 12'h084)
        ext_di <= pclk_cnt[7:0];                // pclk_cnt lo
    if(ext_adr == CAM_BASE + 12'h088)
        ext_di <= pclk_cnt[15:8];               // pclk_cnt hi

    // I2C_BASE (0x500)
    if(ext_adr == I2C_BASE + 12'h000) ext_di <= i2c_rd_addr_reg[15:8]; // rd_addr hi
    if(ext_adr == I2C_BASE + 12'h004) ext_di <= i2c_rd_addr_reg[7:0];  // rd_addr lo
    if(ext_adr == I2C_BASE + 12'h008) ext_di <= {7'b0, i2c_rd_done_reg}; // done flag
    if(ext_adr == I2C_BASE + 12'h00C) ext_di <= i2c_rd_data;           // result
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

/* uart_tx_simp_bus: TX @ UART_BASE ~ UART_BASE+0x008 */
wire [1:0] uart_tx_adr   = ext_adr[3:2];
wire [7:0] uart_tx_din   = ext_do;
wire       uart_tx_wr_en = ext_oe && (ext_adr >= UART_BASE && ext_adr <= UART_BASE + 12'h008);

uart_tx_simp_bus uart_tx_simp(
    .clk(clk),
    .rst(sys_rst),
    .adr(uart_tx_adr),
    .din(uart_tx_din),
    .wr_en(uart_tx_wr_en),
    .tx_busy(uart_tx_dout),
    .tx_p(tx_p)
);

/* uart_rx_simp_bus: RX @ UART_BASE+0x010 ~ UART_BASE+0x014 */
wire [1:0] uart_rx_adr = (ext_adr >= UART_BASE + 12'h010) ? {1'b1, ext_adr[2]} : ext_adr[3:2];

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
// 주석: VGA 비활성화 — j5/j6 핀을 OV5640 카메라 PMOD로 사용
// localparam H_TOTAL  = 12'd800;
// localparam H_SYNC   = 12'd96;
// localparam H_BPORCH = 12'd48;
// localparam H_RES    = 12'd640;
// localparam V_TOTAL  = 12'd525;
// localparam V_SYNC   = 12'd2;
// localparam V_BPORCH = 12'd33;
// localparam V_RES    = 12'd480;
//
// wire       vga_de;
// wire [7:0] tp_r, tp_g, tp_b;
//
// testpattern u_testpattern(
//     .I_pxl_clk  (clk_25),
//     .I_rst_n    (~sys_rst),
//     .I_mode     (vga_mode),
//     .I_single_r (vga_r_val),
//     .I_single_g (vga_g_val),
//     .I_single_b (vga_b_val),
//     .I_h_total  (H_TOTAL),
//     .I_h_sync   (H_SYNC),
//     .I_h_bporch (H_BPORCH),
//     .I_h_res    (H_RES),
//     .I_v_total  (V_TOTAL),
//     .I_v_sync   (V_SYNC),
//     .I_v_bporch (V_BPORCH),
//     .I_v_res    (V_RES),
//     .I_hs_pol   (1'b0),
//     .I_vs_pol   (1'b0),
//     .O_de       (vga_de),
//     .O_hs       (vga_hs),
//     .O_vs       (vga_vs),
//     .O_data_r   (tp_r),
//     .O_data_g   (tp_g),
//     .O_data_b   (tp_b)
// );
//
// assign vga_r = vga_de ? tp_r[7:4] : 4'b0;
// assign vga_g = vga_de ? tp_g[7:4] : 4'b0;
// assign vga_b = vga_de ? tp_b[7:4] : 4'b0;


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
