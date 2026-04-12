// Pure Verilog HDMI TMDS output module for Gowin GW5A-25
// Uses svo_tmds for TMDS encoding, OSER10 for serialization, ELVDS_OBUF for differential output
// Input: pixel clock (25MHz), 5x clock (125MHz), RGB888, de/hs/vs timing
// Output: TMDS differential pairs (HDMI/DVI)

`timescale 1ns / 1ps

module tmds_hdmi (
    input             clk_pixel,    // pixel clock (e.g. 25.2MHz)
    input             clk_5x,       // 5x pixel clock (e.g. 126MHz)
    input             resetn,       // active-low reset (sync to clk_pixel)
    input  [7:0]      r,            // red   8-bit
    input  [7:0]      g,            // green 8-bit
    input  [7:0]      b,            // blue  8-bit
    input             de,           // data enable (active during visible area)
    input             hs,           // hsync
    input             vs,           // vsync
    output            tmds_clk_p,
    output            tmds_clk_n,
    output [2:0]      tmds_d_p,
    output [2:0]      tmds_d_n
);

// TMDS encoded 10-bit words per channel
wire [9:0] tmds_ch0, tmds_ch1, tmds_ch2;

// Channel 0: Blue, ctrl = {vs, hs}
svo_tmds svo_tmds_ch0 (
    .clk    (clk_pixel    ),
    .resetn (resetn       ),
    .de     (de           ),
    .ctrl   ({vs, hs}     ),
    .din    (b            ),
    .dout   (tmds_ch0     )
);

// Channel 1: Green, ctrl = 2'b00
svo_tmds svo_tmds_ch1 (
    .clk    (clk_pixel    ),
    .resetn (resetn       ),
    .de     (de           ),
    .ctrl   (2'b00        ),
    .din    (g            ),
    .dout   (tmds_ch1     )
);

// Channel 2: Red, ctrl = 2'b00
svo_tmds svo_tmds_ch2 (
    .clk    (clk_pixel    ),
    .resetn (resetn       ),
    .de     (de           ),
    .ctrl   (2'b00        ),
    .din    (r            ),
    .dout   (tmds_ch2     )
);

// OSER10 serialization: 10-bit parallel -> 1-bit serial
// svo_tmds dout[9] = first bit transmitted, dout[0] = last
// OSER10 D0 is transmitted first -> D0=dout[9], D9=dout[0]
wire [2:0] tmds_serial;

OSER10 oser10_ch0 (
    .Q    (tmds_serial[0] ),
    .D0   (tmds_ch0[9]    ),
    .D1   (tmds_ch0[8]    ),
    .D2   (tmds_ch0[7]    ),
    .D3   (tmds_ch0[6]    ),
    .D4   (tmds_ch0[5]    ),
    .D5   (tmds_ch0[4]    ),
    .D6   (tmds_ch0[3]    ),
    .D7   (tmds_ch0[2]    ),
    .D8   (tmds_ch0[1]    ),
    .D9   (tmds_ch0[0]    ),
    .PCLK (clk_pixel      ),
    .FCLK (clk_5x         ),
    .RESET(~resetn        )
);

OSER10 oser10_ch1 (
    .Q    (tmds_serial[1] ),
    .D0   (tmds_ch1[9]    ),
    .D1   (tmds_ch1[8]    ),
    .D2   (tmds_ch1[7]    ),
    .D3   (tmds_ch1[6]    ),
    .D4   (tmds_ch1[5]    ),
    .D5   (tmds_ch1[4]    ),
    .D6   (tmds_ch1[3]    ),
    .D7   (tmds_ch1[2]    ),
    .D8   (tmds_ch1[1]    ),
    .D9   (tmds_ch1[0]    ),
    .PCLK (clk_pixel      ),
    .FCLK (clk_5x         ),
    .RESET(~resetn        )
);

OSER10 oser10_ch2 (
    .Q    (tmds_serial[2] ),
    .D0   (tmds_ch2[9]    ),
    .D1   (tmds_ch2[8]    ),
    .D2   (tmds_ch2[7]    ),
    .D3   (tmds_ch2[6]    ),
    .D4   (tmds_ch2[5]    ),
    .D5   (tmds_ch2[4]    ),
    .D6   (tmds_ch2[3]    ),
    .D7   (tmds_ch2[2]    ),
    .D8   (tmds_ch2[1]    ),
    .D9   (tmds_ch2[0]    ),
    .PCLK (clk_pixel      ),
    .FCLK (clk_5x         ),
    .RESET(~resetn        )
);

// Differential output buffers
ELVDS_OBUF tmds_bufds [3:0] (
    .I  ({clk_pixel,   tmds_serial  }),
    .O  ({tmds_clk_p,  tmds_d_p     }),
    .OB ({tmds_clk_n,  tmds_d_n     })
);

endmodule
