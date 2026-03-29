module gw_packer(
    input clk,
    input rst,

    input debug_rst,

    input jtag_tms,
    input jtag_tdi,
    output jtag_tdo,
    input jtag_tck,

    output tx_p,
    output led_ready,
    output led_done
);

wire debug_rst_out;
wire sys_rst;

assign sys_rst = rst || debug_rst_out;


wire [9:0] ext_adr;
wire [7:0] ext_do;
reg [7:0] ext_di;
wire ext_oe;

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



/* UART TX - firmware sets char, FPGA sends it every 1 second 
 *           디버깅용으로 1초마다 'A'를 보내도록 구현, 실제로는 UART TX 모듈에 쓰기 인터페이스를 만들어서 원하는 데이터를 보낼 수 있도록 확장할 예정
  */
reg [7:0] uart_data_reg;
reg       uart_valid_reg;
wire      uart_ready;
reg [31:0] uart_wait_count;
reg        uart_state; // 0=SEND, 1=WAIT


// always@(posedge clk or posedge sys_rst) begin
//     if(sys_rst) begin

//         uart_wait_count <= 32'd0;
//         uart_state      <= 1'b0;
//         uart_data_reg   <= 8'd0;
//         uart_valid_reg  <= 1'b0;
//     end else begin
//         if(ext_oe && ext_adr == 10'h108) begin
//             uart_data_reg <= ext_do;
//         end

//         case(uart_state)
//             1'b0: begin // SEND
//                 // uart_data_reg <= 8'h41; // 'A' - main.c에서 받아오므로 주석 처리
//                 if(uart_valid_reg && uart_ready) begin
//                     uart_valid_reg <= 1'b0;
//                     uart_state     <= 1'b1;
//                 end else if(!uart_valid_reg) begin
//                     uart_valid_reg <= 1'b1;
//                 end
//             end
//             1'b1: begin // WAIT 1 second
//                 uart_wait_count <= uart_wait_count + 32'd1;
//                 if(uart_wait_count >= 32'd50_000_000) begin
//                     uart_wait_count  <= 32'd0;
//                     uart_state <= 1'b0;
//                 end
//             end
//         endcase
//     end
// end

/* 펌웨어(main.c)에서 글자를 보낼 때 한 번만 전송을 시작하는 로직 */
always@(posedge clk or posedge sys_rst) begin
    if(sys_rst) begin
        uart_data_reg  <= 8'd0;
        uart_valid_reg <= 1'b0;
    end else begin
        // UART 전송 모듈이 문자를 가져가면 valid를 내림
        if(uart_valid_reg && uart_ready)
            uart_valid_reg <= 1'b0;
            
        // main.c에서 글자가 들어오고 & 현재 전송중이 아닐 때만 값을 덮어씀
        // (VexRiscv 버스 특성상 중복으로 문자가 써지는 버그 방지용)
        if(ext_oe && ext_adr == 10'h108 && uart_valid_reg == 1'b0) begin
            uart_data_reg  <= ext_do;
            uart_valid_reg <= 1'b1;
        end
    end
end



wire [2:0] timer_adr;
wire [7:0] timer_din;
wire [7:0] timer_dout;
wire timer_wr_en;

/* Timer @ 0x80000200-0x8000021C (8 regs x 4 bytes)
 * adr[4:2]: 000=cnt[7:0], 001=cnt[15:8], 010=cnt[23:16], 011=cnt[31:24]
 *           100=rst,       101=snap,       110=div[7:0],   111=div[15:8] */
assign timer_adr = ext_adr[4:2];
assign timer_din = ext_do;
assign timer_wr_en = ext_oe && (ext_adr >= 10'h200 && ext_adr <= 10'h21C);

always@(*)begin
    ext_di <= 8'hXX;
    if(ext_adr >= 10'h200 && ext_adr <= 10'h21C)begin
        ext_di <= timer_dout;
    end
    if(ext_adr >= 10'h100 && ext_adr <= 10'h10C)begin
        ext_di <= {7'b0, uart_valid_reg | ~uart_ready};  // 1=busy, 0=ready
    end
end

LAKKA_pack cpu(
    .clk(clk),
    .reset(sys_rst),
    .debugReset(debug_rst),
    .ndmreset(debug_rst_out),

    .jtag_tms(jtag_tms),
    .jtag_tdi(jtag_tdi),
    .jtag_tdo(jtag_tdo),
    .jtag_tck(jtag_tck),

    .ext_adr(ext_adr),
    .ext_do(ext_do),
    .ext_di(ext_di),
    .ext_oe(ext_oe)
);

/* uart_tx_simp_bus: preserved for future use, not active */
// wire [1:0] uart_tx_adr  = 2'b00;
// wire [7:0] uart_tx_din  = 8'h00;
// wire       uart_tx_wr_en = 1'b0;
// wire [0:0] uart_tx_dout;
// wire       tx_p_unused;
// uart_tx_simp_bus uart_tx_simp(
//     .clk(clk),
//     .rst(sys_rst),
//     .adr(uart_tx_adr),
//     .din(uart_tx_din),
//     .wr_en(uart_tx_wr_en),
//     .tx_busy(uart_tx_dout),
//     .tx_p(tx_p_unused)
// );

uart_tx #(
    .CLK_FRE(50),
    .BAUD_RATE(115200)
) uart_tx_inst (
    .clk           (clk),
    .rst_n         (~sys_rst),
    .tx_data       (uart_data_reg),
    .tx_data_valid (uart_valid_reg),
    .tx_data_ready (uart_ready),
    .tx_pin        (tx_p)
);


timer_simp_bus timer(
    .clk(clk),
    .adr(timer_adr),
    .din(timer_din),
    .dout(timer_dout),
    .wr_en(timer_wr_en)
);

endmodule
