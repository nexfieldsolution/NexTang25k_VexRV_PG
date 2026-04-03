// wb32to16.v - 32-bit to 16-bit Wishbone width adapter
//
// VexRiscv 32-bit dBus → litedram 16-bit user port
// One 32-bit transaction = two 16-bit transactions (lo then hi)

module wb32to16 (
    input  wire        clk,
    input  wire        rst,

    // 32-bit master (VexRiscv dBus, SDRAM region)
    input  wire        m_cyc,
    input  wire        m_stb,
    input  wire        m_we,
    input  wire [22:0] m_adr,    // 32-bit word offset (byte addr >> 2, low 23 bits)
    input  wire [31:0] m_dat_w,
    input  wire  [3:0] m_sel,
    output wire        m_ack,
    output reg  [31:0] m_dat_r,

    // 16-bit slave (litedram user_port_wishbone_0)
    output wire        s_cyc,
    output wire        s_stb,
    output reg         s_we,
    output reg  [23:0] s_adr,
    output reg  [15:0] s_dat_w,
    output reg   [1:0] s_sel,
    input  wire        s_ack,
    input  wire [15:0] s_dat_r
);

localparam S_IDLE = 2'd0;
localparam S_LO   = 2'd1;
localparam S_HI   = 2'd2;
localparam S_DONE = 2'd3;  // hold one cycle while master sees ack

reg [1:0] state;
reg [15:0] lo_latch;

// Latch master inputs on transaction start
reg [22:0] m_adr_r;
reg [31:0] m_dat_w_r;
reg  [3:0] m_sel_r;
reg        m_we_r;

// s_cyc/s_stb are combinational: active while in S_LO or S_HI
assign s_cyc = (state == S_LO) || (state == S_HI);
assign s_stb = (state == S_LO) || (state == S_HI);

// m_ack: combinational, pulse when S_HI ack received
assign m_ack = (state == S_HI) && s_ack;

always @(posedge clk or posedge rst) begin
    if (rst) begin
        state    <= S_IDLE;
        s_we     <= 1'b0;
        s_adr    <= 24'd0;
        s_dat_w  <= 16'd0;
        s_sel    <= 2'd0;
        m_dat_r  <= 32'd0;
        lo_latch <= 16'd0;
        m_adr_r  <= 23'd0;
        m_dat_w_r<= 32'd0;
        m_sel_r  <= 4'd0;
        m_we_r   <= 1'b0;
    end else begin
        case (state)
            S_IDLE: begin
                if (m_cyc && m_stb) begin
                    // Latch all master inputs
                    m_adr_r   <= m_adr;
                    m_dat_w_r <= m_dat_w;
                    m_sel_r   <= m_sel;
                    m_we_r    <= m_we;
                    // Set up lo-word transaction
                    s_we    <= m_we;
                    s_adr   <= {m_adr, 1'b0};      // lo word
                    s_dat_w <= m_dat_w[15:0];
                    s_sel   <= m_sel[1:0];
                    state   <= S_LO;
                end
            end

            S_LO: begin
                if (s_ack) begin
                    lo_latch <= s_dat_r;
                    // Set up hi-word transaction
                    s_we    <= m_we_r;
                    s_adr   <= {m_adr_r, 1'b1};    // hi word
                    s_dat_w <= m_dat_w_r[31:16];
                    s_sel   <= m_sel_r[3:2];
                    state   <= S_HI;
                end
            end

            S_HI: begin
                if (s_ack) begin
                    m_dat_r <= {s_dat_r, lo_latch};
                    state   <= S_IDLE;
                end
            end

            default: state <= S_IDLE;
        endcase
    end
end

endmodule
