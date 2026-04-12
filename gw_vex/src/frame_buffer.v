// Dual-port frame buffer: 160x120 x 16bit RGB565
// 160x120 = 19,200 words x 16bit = 307,200 bits (~17x 18Kbit BSRAM)

module frame_buffer (
    input             wr_clk,
    input             wr_en,
    input  [14:0]     wr_addr,   // 0..19199
    input  [15:0]     wr_data,

    input             rd_clk,
    input  [14:0]     rd_addr,   // 0..19199
    output reg [15:0] rd_data
);

reg [15:0] mem [0:19199];

always @(posedge wr_clk) begin
    if (wr_en)
        mem[wr_addr] <= wr_data;
end

always @(posedge rd_clk) begin
    rd_data <= mem[rd_addr];
end

endmodule
