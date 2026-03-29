// bram_dp.v - Dual-Port BRAM for VexRiscv_Lite (Gowin GW5A-25)
// Port A : iBusWishbone (instruction fetch, read-only)
// Port B : dBusWishbone (data read/write)
// 4096 x 32-bit = 16KB

module bram_dp #(
    parameter WORDS    = 4096,
    parameter HEX_FILE = "Hello_world.hex"
) (
    input  wire        clk,

    // Port A - instruction fetch (read-only)
    input  wire        a_valid,
    input  wire [31:0] a_addr,
    output wire        a_ready,
    output wire [31:0] a_rdata,

    // Port B - data read/write
    input  wire        b_valid,
    input  wire [ 3:0] b_wstrb,
    input  wire [31:0] b_addr,
    input  wire [31:0] b_wdata,
    output wire        b_ready,
    output wire [31:0] b_rdata
);

    reg [31:0] mem [0:WORDS-1];
    initial $readmemh(HEX_FILE, mem);

    // Port A - 1-cycle pulse ACK
    reg [31:0] a_rdata_r;
    reg        a_ready_r;

    always @(posedge clk) begin
        a_ready_r <= 1'b0;
        if (a_valid && !a_ready_r) begin
            a_ready_r <= 1'b1;
            a_rdata_r <= mem[a_addr[13:2]];
        end
    end

    assign a_ready = a_ready_r;
    assign a_rdata = a_rdata_r;

    // Port B - read/write, 1-cycle pulse ACK
    reg [31:0] b_rdata_r;
    reg        b_ready_r;

    always @(posedge clk) begin
        b_ready_r <= 1'b0;
        if (b_valid && !b_ready_r) begin
            b_ready_r <= 1'b1;
            if (|b_wstrb) begin
                // write only (no-change mode - no read during write)
                if (b_wstrb[0]) mem[b_addr[13:2]][ 7: 0] <= b_wdata[ 7: 0];
                if (b_wstrb[1]) mem[b_addr[13:2]][15: 8] <= b_wdata[15: 8];
                if (b_wstrb[2]) mem[b_addr[13:2]][23:16] <= b_wdata[23:16];
                if (b_wstrb[3]) mem[b_addr[13:2]][31:24] <= b_wdata[31:24];
            end else begin
                b_rdata_r <= mem[b_addr[13:2]];
            end
        end
    end

    assign b_ready = b_ready_r;
    assign b_rdata = b_rdata_r;

endmodule
