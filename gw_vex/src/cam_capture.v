// Camera capture: OV5640 DVP (1280x720 RGB565) → BRAM 160x120
// 수평: 1280 → 160 (8픽셀마다 1개 저장, col%8==0)
// 수직: 720 → 120 (Bresenham: 720 source, 120 dest)
// cam_active: vsync가 1회 이상 발생하면 1

module cam_capture (
    input             pclk,
    input             rst,

    input             vsync,
    input             href,
    input  [15:0]     pdata,
    input             pdata_valid,

    output reg        wr_en,
    output reg [14:0] wr_addr,   // 0..19199
    output reg [15:0] wr_data,

    output reg        cam_active
);

reg        vsync_prev;
//wire       vsync_rise = ~vsync_prev & vsync;   // 상승 엣지 (오류: blank 시작)
wire       vsync_rise = vsync_prev & ~vsync;    // 하강 엣지 = 프레임 데이터 시작

reg [10:0] col;        // source col counter (0..1279)
reg [8:0]  dst_row;    // dest row (0..119)
reg [10:0] vert_err;   // Bresenham vertical error
reg        row_valid;
reg [7:0]  dst_col;    // dest col (0..159)

always @(posedge pclk or posedge rst) begin
    if (rst) begin
        vsync_prev <= 0;
        col        <= 0;
        dst_row    <= 0;
        dst_col    <= 0;
        vert_err   <= 0;
        row_valid  <= 1;
        wr_en      <= 0;
        wr_addr    <= 0;
        wr_data    <= 0;
        cam_active <= 0;
    end else begin
        vsync_prev <= vsync;
        wr_en <= 0;

        if (vsync_rise) begin
            cam_active <= 1;
            dst_row    <= 0;
            dst_col    <= 0;
            col        <= 0;
            vert_err   <= 0;
            row_valid  <= 1;
        end else if (pdata_valid && href) begin
            // 수평: 8픽셀마다 1개 (col % 8 == 0)
            if (col[2:0] == 3'd0 && col[10:3] < 8'd160) begin
                if (row_valid && dst_col < 8'd160 && dst_row < 9'd120) begin
                    wr_en   <= 1;
                    wr_addr <= dst_row * 15'd160 + dst_col;
                    wr_data <= pdata;
                    dst_col <= dst_col + 1;
                end
            end
            col <= col + 1;
        end else if (!href && col > 0) begin
            // 행 끝
            col     <= 0;
            dst_col <= 0;

            // 수직 Bresenham: 720 → 120
            vert_err <= vert_err + 11'd120;
            if (vert_err + 11'd120 >= 11'd720) begin
                vert_err  <= vert_err + 11'd120 - 11'd720;
                dst_row   <= dst_row + 1;
                row_valid <= 1;
            end else begin
                row_valid <= 0;
            end
        end
    end
end

endmodule
