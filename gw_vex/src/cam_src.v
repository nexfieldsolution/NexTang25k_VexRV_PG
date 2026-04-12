// cam_src: svo_tcard 대체
// cam_active=0: 컬러바 테스트 패턴
// cam_active=1: BRAM 160x120 → 1920x1080 중앙에 8배 확대 (1280x960)
//   표시 영역: x=[320..1599], y=[60..1019]

`timescale 1ns / 1ps
`include "hdmi/svo_defines.vh"

module cam_src #( `SVO_DEFAULT_PARAMS ) (
    input  clk,
    input  resetn,

    input         cam_active,
    output [14:0] bram_addr,
    input  [15:0] bram_data,   // RGB565, 1클럭 지연

    output reg        out_axis_tvalid,
    input             out_axis_tready,
    output reg [SVO_BITS_PER_PIXEL-1:0] out_axis_tdata,
    output reg [0:0]  out_axis_tuser
);
    `SVO_DECLS

    // 픽셀 카운터 (svo_tcard와 동일 구조)
    reg [15:0] x;
    reg [15:0] y;

    always @(posedge clk) begin
        if (!resetn) begin
            x <= 0;
            y <= 0;
            out_axis_tvalid <= 0;
            out_axis_tuser  <= 1;
        end else begin
            out_axis_tvalid <= 1;
            if (out_axis_tready) begin
                out_axis_tuser <= 0;
                if (x == SVO_HOR_PIXELS - 1) begin
                    x <= 0;
                    if (y == SVO_VER_PIXELS - 1) begin
                        y              <= 0;
                        out_axis_tuser <= 1;
                    end else
                        y <= y + 1;
                end else
                    x <= x + 1;
            end
        end
    end

    // 카메라 표시 영역
    wire in_cam_x = (x >= 16'd320) && (x < 16'd1600);
    wire in_cam_y = (y >= 16'd60)  && (y < 16'd1020);
    wire in_cam   = in_cam_x && in_cam_y && cam_active;

    wire [7:0] bx = (x - 16'd320) >> 3;  // /8 → 0..159
    wire [6:0] by = (y - 16'd60)  >> 3;  // /8 → 0..119

    // BRAM 주소: 1클럭 미리 요청
    assign bram_addr = in_cam ? (by * 15'd160 + bx) : 15'd0;

    // 컬러바
    wire [2:0] bar = x[9:7];
    reg [23:0] tcard_pix;
    always @(*) begin
        case (bar)
            3'd0: tcard_pix = 24'hFFFFFF;
            3'd1: tcard_pix = 24'hFFFF00;
            3'd2: tcard_pix = 24'h00FFFF;
            3'd3: tcard_pix = 24'h00FF00;
            3'd4: tcard_pix = 24'hFF00FF;
            3'd5: tcard_pix = 24'hFF0000;
            3'd6: tcard_pix = 24'h0000FF;
            default: tcard_pix = 24'h000000;
        endcase
    end

    // BRAM 1클럭 지연 보상: in_cam을 1클럭 지연
    reg in_cam_d;
    always @(posedge clk) in_cam_d <= in_cam;

    // RGB565 → RGB888
    wire [7:0] cam_r = {bram_data[15:11], bram_data[13:11]};
    wire [7:0] cam_g = {bram_data[10:5],  bram_data[6:5]  };
    wire [7:0] cam_b = {bram_data[4:0],   bram_data[2:0]  };

    always @(posedge clk) begin
        if (in_cam_d)
            out_axis_tdata <= {cam_r, cam_g, cam_b};
        else if (cam_active)
            out_axis_tdata <= 24'h000000;  // 카메라 모드, 영역 밖 = 검정
        else
            out_axis_tdata <= tcard_pix;
    end

endmodule
