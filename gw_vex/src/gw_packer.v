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

// 133MHz for SDRAM via PLL
wire clk_133M, sdram_clk_p, aux_clk;

PLL100 sdram_pll(
    .clkout0(clk_133M),
    .clkout1(sdram_clk_p),
    .clkout2(aux_clk),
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
defparam sdram_clk_dly.C_STATIC_DLY = 64;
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


/* ===== SDRAM SINGLE-WORD BRIDGE @ 0x320-0x344 =====
 *
 * Register map (byte address, 4-byte stride):
 *   0x320: status (read)   {6'b0, busy, init_fin}
 *   0x324: adr[7:0]        (write)
 *   0x328: adr[15:8]       (write)
 *   0x32C: adr[23:16]      (write)
 *   0x330: adr[24]         (write)
 *   0x334: wr_data[7:0]    (write)
 *   0x338: wr_data[15:8]   (write)
 *   0x33C: cmd             (write: 0=write, 1=read — triggers single-word op)
 *   0x340: rd_data[7:0]    (read)
 *   0x344: rd_data[15:8]   (read)
 *
 * Hardware SM (133MHz) handles all SDRAM burst sequencing.
 * Firmware just: set addr + data, write CMD, poll busy, read result.
 */

// CPU-side staging registers (50MHz)
reg [24:0] sdram_cmd_adr_r;
reg [15:0] sdram_wr_data_r;
reg        sdram_wr_rd_r;
reg        cpu_req;        // set on CMD write, cleared on ack
reg [15:0] sdram_rd_latch; // captured read result

// SDRAM controller raw signals
wire        sdram_init_fin_wire;
wire        sdram_rd_av_wire;
wire [15:0] sdram_rd_data_wire;

// SM → SDRAM_CTRL control signals (133MHz)
reg cpu_sdram_wr_en, cpu_sdram_cmd_en, cpu_sdram_rd_en;
reg [15:0] sdram_rd_data_cap_r; // read data captured in 133MHz domain

// SM ack (133MHz) → synced to 50MHz for CPU handshake
reg        sm_ack_133;
reg [1:0]  ack_sync_r;
wire       cpu_ack_sync = ack_sync_r[1];

// init_fin synced to 50MHz
reg [1:0]  init_fin_sync_r;
wire       init_fin_cpu = init_fin_sync_r[1];

// CPU-side (50MHz): register writes + handshake
always@(posedge clk or posedge sys_rst) begin
    if(sys_rst) begin
        sdram_cmd_adr_r <= 25'd0;
        sdram_wr_data_r <= 16'd0;
        sdram_wr_rd_r   <= 1'b0;
        cpu_req         <= 1'b0;
        sdram_rd_latch  <= 16'd0;
        ack_sync_r      <= 2'b0;
        init_fin_sync_r <= 2'b0;
    end else begin
        ack_sync_r      <= {ack_sync_r[0],      sm_ack_133};
        init_fin_sync_r <= {init_fin_sync_r[0], sdram_init_fin_wire};

        // On ack: clear req, latch read result
        if(cpu_ack_sync) begin
            cpu_req        <= 1'b0;
            sdram_rd_latch <= sdram_rd_data_cap_r;
        end

        if(ext_oe) begin
            case(ext_adr)
                10'h324: sdram_cmd_adr_r[7:0]   <= ext_do;
                10'h328: sdram_cmd_adr_r[15:8]  <= ext_do;
                10'h32C: sdram_cmd_adr_r[23:16] <= ext_do;
                10'h330: sdram_cmd_adr_r[24]    <= ext_do[0];
                10'h334: sdram_wr_data_r[7:0]   <= ext_do;
                10'h338: sdram_wr_data_r[15:8]  <= ext_do;
                10'h33C: if(!cpu_req) begin   // trigger only when not busy
                    sdram_wr_rd_r <= ext_do[0]; // 0=write, 1=read
                    cpu_req       <= 1'b1;
                end
                default: ;
            endcase
        end
    end
end

// ===== 133MHz State Machine =====
// Handles all SDRAM burst sequencing for single-word access.
localparam SM_IDLE     = 3'd0;
localparam SM_WR_DATA  = 3'd1; // push 1 word to write FIFO
localparam SM_WR_CMD   = 3'd2; // issue write command (len=1)
localparam SM_RD_CMD   = 3'd3; // issue read command (len=1)
localparam SM_RD_WAIT  = 3'd4; // wait for rd_av
localparam SM_RD_LATCH = 3'd5; // consume read data
localparam SM_DONE     = 3'd6; // assert ack until CPU clears req

reg [2:0]  sm_state;
reg [1:0]  req_sync_r;
reg        req_prev;
// Params latched from CPU domain when req rises
reg [24:0] sm_adr;
reg [15:0] sm_wr_data;
reg        sm_wr_rd;

wire req_rise = req_sync_r[1] && !req_prev;

always@(posedge clk_133M or posedge sys_rst) begin
    if(sys_rst) begin
        sm_state         <= SM_IDLE;
        req_sync_r       <= 2'b0;
        req_prev         <= 1'b0;
        sm_adr           <= 25'd0;
        sm_wr_data       <= 16'd0;
        sm_wr_rd         <= 1'b0;
        cpu_sdram_wr_en  <= 1'b0;
        cpu_sdram_cmd_en <= 1'b0;
        cpu_sdram_rd_en  <= 1'b0;
        sdram_rd_data_cap_r <= 16'd0;
        sm_ack_133       <= 1'b0;
    end else begin
        req_sync_r <= {req_sync_r[0], cpu_req};
        req_prev   <= req_sync_r[1];

        // Default: single-cycle pulses
        cpu_sdram_wr_en  <= 1'b0;
        cpu_sdram_cmd_en <= 1'b0;
        cpu_sdram_rd_en  <= 1'b0;

        case(sm_state)
            SM_IDLE: begin
                sm_ack_133 <= 1'b0;
                if(req_rise) begin
                    // Latch CPU params (stable because CPU set them before req)
                    sm_adr     <= sdram_cmd_adr_r;
                    sm_wr_data <= sdram_wr_data_r;
                    sm_wr_rd   <= sdram_wr_rd_r;
                    if(!sdram_wr_rd_r)
                        sm_state <= SM_WR_DATA;
                    else
                        sm_state <= SM_RD_CMD;
                end
            end

            SM_WR_DATA: begin
                cpu_sdram_wr_en <= 1'b1; // push word to write FIFO
                sm_state        <= SM_WR_CMD;
            end

            SM_WR_CMD: begin
                cpu_sdram_cmd_en <= 1'b1; // issue write cmd, len=1
                sm_state         <= SM_DONE;
            end

            SM_RD_CMD: begin
                cpu_sdram_cmd_en <= 1'b1; // issue read cmd, len=1
                sm_state         <= SM_RD_WAIT;
            end

            SM_RD_WAIT: begin
                if(sdram_rd_av_wire)
                    sm_state <= SM_RD_LATCH;
            end

            SM_RD_LATCH: begin
                cpu_sdram_rd_en     <= 1'b1;        // consume from FIFO
                sdram_rd_data_cap_r <= sdram_rd_data_wire;
                sm_state            <= SM_DONE;
            end

            SM_DONE: begin
                sm_ack_133 <= 1'b1; // hold ack while req is still high
                if(!req_sync_r[1]) begin
                    sm_ack_133 <= 1'b0;
                    sm_state   <= SM_IDLE;
                end
            end

            default: sm_state <= SM_IDLE;
        endcase
    end
end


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
    // SDRAM bridge
    if(ext_adr == 10'h320)
        ext_di <= {6'b0, cpu_req, init_fin_cpu}; // bit1=busy, bit0=init_fin
    if(ext_adr == 10'h340)
        ext_di <= sdram_rd_latch[7:0];
    if(ext_adr == 10'h344)
        ext_di <= sdram_rd_latch[15:8];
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
    .ext_rd(ext_rd)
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


/* ===== SDRAM CONTROLLER ===== */

SDRAM_CTRL SDRAM(
    .clk(clk_133M),
    .aux_clk(aux_clk),
    .rst_n(~sys_rst),

    .cmd_en(cpu_sdram_cmd_en),
    .cmd_wr_rd(sm_wr_rd),
    .cmd_av(),
    .cmd_len(10'd1),        // always single-word burst
    .cmd_adr(sm_adr),

    .wr_remain_space(),
    .wr_en(cpu_sdram_wr_en),
    .wr_data(sm_wr_data),
    .wr_mask(2'b00),

    .rd_remain_space(),
    .rd_av(sdram_rd_av_wire),
    .rd_en(cpu_sdram_rd_en),
    .rd_data(sdram_rd_data_wire),

    .cs(sdram_cs),
    .ras(sdram_ras),
    .cas(sdram_cas),
    .we(sdram_we),
    .adr(sdram_adr),
    .ba(sdram_ba),
    .dqm(sdram_dqm),
    .dq(sdram_dq),

    .init_fin(sdram_init_fin_wire)
);

endmodule
