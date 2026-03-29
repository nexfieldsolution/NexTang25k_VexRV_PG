module uart_rx_simp_bus(
    input wire clk,
    input wire rst,
    input wire [1:0] adr,
    input wire wr_en,
    input wire rd_en,
    input wire [7:0] din,
    output wire [7:0] dout, // Changed to wire
    output reg rx_ready,
    input wire rx_p
);

localparam STATE_IDLE  = 2'b00;
localparam STATE_START = 2'b01;
localparam STATE_DATA  = 2'b10;
localparam STATE_STOP  = 2'b11;

reg [15:0] TX_CLK_MAX;
reg [15:0] rx_clkcnt;
reg [1:0] state;
reg [2:0] bitpos;
reg [7:0] rx_data_reg;

// Sync RX pin to avoid metastability (2-stage)
reg [1:0] rx_p_resync;
always @(posedge clk) rx_p_resync <= {rx_p_resync[0], rx_p};
wire rx_p_sync = rx_p_resync[1];

// Combined Output Logic (MUST BE COMBINATIONAL for zero-latency bus)
assign dout = (adr == 2'b10) ? rx_data_reg :
              (adr == 2'b11) ? {7'b0, rx_ready} : 8'h00;

// Baud rate configuration
always @(posedge clk or posedge rst) begin
    if (rst) begin
        TX_CLK_MAX <= 16'hffff;
    end else if (wr_en) begin
        if (adr == 2'b00) TX_CLK_MAX[7:0] <= din;
        if (adr == 2'b01) TX_CLK_MAX[15:8] <= din;
    end
end

// RX Logic
always @(posedge clk or posedge rst) begin
    if (rst) begin
        state <= STATE_IDLE;
        rx_ready <= 1'b0;
        rx_clkcnt <= 0;
        rx_data_reg <= 8'h00;
        bitpos <= 3'd0;
    end else begin
        // Clear ready flag when the CPU ACTUALLY reads the data register (0x110)
        // This is now safe from ghost reads because rd_en is from dbus_valid.
        if (rd_en && adr == 2'b10) begin
            rx_ready <= 1'b0;
        end

        case (state)
            STATE_IDLE: begin
                rx_clkcnt <= 0;
                if (rx_p_sync == 1'b0) begin 
                    state <= STATE_START;
                end
            end

            STATE_START: begin
                if (rx_clkcnt >= (TX_CLK_MAX >> 1)) begin
                    rx_clkcnt <= 0;
                    bitpos <= 3'd0;
                    state <= STATE_DATA;
                end else begin
                    rx_clkcnt <= rx_clkcnt + 1;
                end
            end

            STATE_DATA: begin
                if (rx_clkcnt >= TX_CLK_MAX) begin
                    rx_clkcnt <= 0;
                    rx_data_reg[bitpos] <= rx_p_sync;
                    if (bitpos == 3'd7)
                        state <= STATE_STOP;
                    else
                        bitpos <= bitpos + 3'd1;
                end else begin
                    rx_clkcnt <= rx_clkcnt + 1;
                end
            end

            STATE_STOP: begin
                if (rx_clkcnt >= TX_CLK_MAX) begin
                    rx_clkcnt <= 0;
                    rx_ready <= 1'b1;
                    state <= STATE_IDLE;
                end else begin
                    rx_clkcnt <= rx_clkcnt + 1;
                end
            end
            default: state <= STATE_IDLE;
        endcase
    end
end

endmodule
