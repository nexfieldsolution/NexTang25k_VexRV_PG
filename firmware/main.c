typedef unsigned char      uint8_t;
typedef unsigned short     uint16_t;
typedef unsigned int       uint32_t;

#define NOP() __asm__("ADDI x0,x0,0")

#define LED_BASE    0x80000000
#define UART_BASE   0x80000100
#define TIMER_BASE  0x80000200
#define SDRAM_BASE  0x80000300
#define CAM_BASE    0x80000400  // vsync, pclk_cnt
#define I2C_BASE    0x80000500  // I2C read 인터페이스


#define REG_OFFESET(addr) ((addr<<2))

/* UART */
static inline void uart_set_div(uint16_t d) {
    *(volatile uint8_t*)(UART_BASE+REG_OFFESET(0)) = d & 0xFF;
    *(volatile uint8_t*)(UART_BASE+REG_OFFESET(1)) = d >> 8;
}
static uint8_t uart_busy(void) {
    return (*(volatile uint8_t*)(UART_BASE+REG_OFFESET(3))) != 0;
}
static void uart_putc(char c) {
    while (uart_busy()) {}
    *(volatile uint8_t*)(UART_BASE+REG_OFFESET(2)) = (uint8_t)c;
}
static void uart_puts(const char *s) {
    while (*s) uart_putc(*s++);
}
static void uart_puthex16(uint16_t v) {
    const char *h = "0123456789abcdef";
    uart_putc(h[(v >> 12) & 0xF]);
    uart_putc(h[(v >>  8) & 0xF]);
    uart_putc(h[(v >>  4) & 0xF]);
    uart_putc(h[(v >>  0) & 0xF]);
}
static void uart_puthex32(uint32_t v) {
    uart_puthex16((uint16_t)(v >> 16));
    uart_puthex16((uint16_t)(v & 0xFFFF));
}
static void uart_putdec32(uint32_t v) {
    char buf[10];
    uint8_t i = 0;
    if (v == 0) { uart_putc('0'); return; }
    while (v && i < 10) { buf[i++] = (char)('0' + (v % 10)); v /= 10; }
    while (i--) uart_putc(buf[i]);
}

/* GPIO */
#define LED_DONE (*(volatile uint8_t*)(LED_BASE+0x0))

/* Timer (1ms resolution @ 50MHz: pre_max=49999=0xC34F)
 *   TIMER_BASE+REG_OFFESET(4): write = reset (clkcnt←0)
 *   TIMER_BASE+REG_OFFESET(5): write = snapshot (clk_snapshot←clkcnt)
 *   TIMER_BASE+REG_OFFESET(6): write = pre_max[7:0]
 *   TIMER_BASE+REG_OFFESET(7): write = pre_max[15:8]
 *   TIMER_BASE+REG_OFFESET(0..3): read = clk_snapshot bytes
 */
static void timer_init_1ms(void) {
    *(volatile uint8_t*)(TIMER_BASE + REG_OFFESET(6)) = 0x4F;  // 49999[7:0]
    *(volatile uint8_t*)(TIMER_BASE + REG_OFFESET(7)) = 0xC3;  // 49999[15:8]
    *(volatile uint8_t*)(TIMER_BASE + REG_OFFESET(4)) = 0;     // reset
}
static void timer_reset(void) {
    *(volatile uint8_t*)(TIMER_BASE + REG_OFFESET(4)) = 0;
}
static void timer_capture(void) {
    *(volatile uint8_t*)(TIMER_BASE + REG_OFFESET(5)) = 0;
}
static uint32_t timer_get_ms(void) {
    uint32_t v;
    v  = (uint32_t)(*(volatile uint8_t*)(TIMER_BASE + REG_OFFESET(0)));
    v |= (uint32_t)(*(volatile uint8_t*)(TIMER_BASE + REG_OFFESET(1))) << 8;
    v |= (uint32_t)(*(volatile uint8_t*)(TIMER_BASE + REG_OFFESET(2))) << 16;
    v |= (uint32_t)(*(volatile uint8_t*)(TIMER_BASE + REG_OFFESET(3))) << 24;
    return v;
}
static void uart_print_time(uint32_t ms) {
    uart_putdec32(ms / 1000);
    uart_putc('.');
    uint32_t frac = ms % 1000;
    // always print 3 digits
    uart_putc((char)('0' + frac / 100));
    uart_putc((char)('0' + (frac / 10) % 10));
    uart_putc((char)('0' + frac % 10));
    uart_puts("s");
}

/* litedram init_done @ 0x80000320 bit0 */
#define SDRAM_STATUS    (*(volatile uint8_t*)(SDRAM_BASE+0x20))
#define SDRAM_INIT_DONE (1 << 0)

/* 카메라 상태 @ CAM_BASE+0x80 = 0x80000480 */
#define CAM_STATUS      (*(volatile uint8_t*)(CAM_BASE + 0x80))
#define CAM_VSYNC       (1 << 0)
#define CAM_I2C_DONE    (1 << 1)
#define CAM_I2C_ERROR   (1 << 2)

/* PCLK 에지 카운터 @ CAM_BASE+0x84/0x88 = 0x80000484/488 */
static uint16_t cam_pclk_cnt(void) {
    uint8_t lo = *(volatile uint8_t*)(CAM_BASE + 0x84);
    uint8_t hi = *(volatile uint8_t*)(CAM_BASE + 0x88);
    return (uint16_t)((hi << 8) | lo);
}

/* I2C read @ I2C_BASE = 0x80000500
 *   0x500: rd_addr[15:8]  (write)
 *   0x504: rd_addr[7:0]   (write)
 *   0x508: trigger=1      (write) / done=bit0 (read, 1=완료)
 *   0x50C: 결과 데이터     (read)
 * CAM_I2C_DONE=1 확인 후 사용할 것
 */
static uint8_t cam_i2c_read(uint16_t reg) {
    *(volatile uint8_t*)(I2C_BASE + 0x00) = (uint8_t)(reg >> 8);
    *(volatile uint8_t*)(I2C_BASE + 0x04) = (uint8_t)(reg & 0xFF);
    *(volatile uint8_t*)(I2C_BASE + 0x08) = 1;                     // trigger
    uint32_t timeout = 500000;
    while (!(*(volatile uint8_t*)(I2C_BASE + 0x08) & 1) && timeout--) {}
    return *(volatile uint8_t*)(I2C_BASE + 0x0C);
}

/* litedram CSR @ 0xC0000000
 * wb_ctrl offsets (byte address from 0xC0000000):
 *   0x000: ddrctrl_init_done
 *   0x004: ddrctrl_init_error
 *   0x800: dfii_control
 *   0x804: dfii_pi0_command
 *   0x808: dfii_pi0_command_issue
 *   0x80C: dfii_pi0_address
 *   0x810: dfii_pi0_baddress
 */
#define CSR_BASE       0xC0000000UL
#define csr_wr(off, v) (*(volatile uint32_t*)(CSR_BASE + (off)) = (v))
#define csr_rd(off)    (*(volatile uint32_t*)(CSR_BASE + (off)))

#define DFII_CONTROL_CKE     0x02
#define DFII_CONTROL_ODT     0x04
#define DFII_CONTROL_RESET_N 0x08
#define DFII_CONTROL_SEL     0x01
#define DFII_CMD_CS   0x01
#define DFII_CMD_WE   0x02
#define DFII_CMD_CAS  0x04
#define DFII_CMD_RAS  0x08

static void cdelay(uint32_t n) {
    while(n--) __asm__("nop");
}

static void dfii_command(uint32_t cmd) {
    csr_wr(0x804, cmd);
    csr_wr(0x808, 1);
}

static void sdram_hw_init(void) {
    /* Software control: CKE high */
    csr_wr(0x000, 0);   // init_done = 0
    csr_wr(0x80C, 0x0);
    csr_wr(0x810, 0);
    csr_wr(0x800, DFII_CONTROL_CKE | DFII_CONTROL_ODT | DFII_CONTROL_RESET_N);
    cdelay(20000);

    /* Precharge All */
    csr_wr(0x80C, 0x400);
    csr_wr(0x810, 0);
    dfii_command(DFII_CMD_RAS | DFII_CMD_WE | DFII_CMD_CS);

    /* Load Mode Register: Reset DLL, CL=2, BL=1 */
    csr_wr(0x80C, 0x120);
    csr_wr(0x810, 0);
    dfii_command(DFII_CMD_RAS | DFII_CMD_CAS | DFII_CMD_WE | DFII_CMD_CS);
    cdelay(200);

    /* Precharge All */
    csr_wr(0x80C, 0x400);
    csr_wr(0x810, 0);
    dfii_command(DFII_CMD_RAS | DFII_CMD_WE | DFII_CMD_CS);

    /* Auto Refresh x2 */
    csr_wr(0x80C, 0x0);
    csr_wr(0x810, 0);
    dfii_command(DFII_CMD_RAS | DFII_CMD_CAS | DFII_CMD_CS);
    cdelay(4);
    dfii_command(DFII_CMD_RAS | DFII_CMD_CAS | DFII_CMD_CS);
    cdelay(4);

    /* Load Mode Register: CL=2, BL=1 */
    csr_wr(0x80C, 0x20);
    csr_wr(0x810, 0);
    dfii_command(DFII_CMD_RAS | DFII_CMD_CAS | DFII_CMD_WE | DFII_CMD_CS);
    cdelay(200);

    /* Hand over to hardware controller */
    csr_wr(0x800, DFII_CONTROL_SEL);

    /* Signal init done */
    csr_wr(0x000, 1);
}

/* SDRAM direct memory-mapped access @ 0x40000000
 *   32-bit word at addr N → byte address 0x40000000 + N*4
 *   16-bit word at addr N → byte address 0x40000000 + N*2
 */
#define SDRAM_MEM 0x40000000UL

static void sdram_write32(uint32_t word_idx, uint32_t data) {
    *(volatile uint32_t*)(SDRAM_MEM + word_idx * 4) = data;
}
static uint32_t sdram_read32(uint32_t word_idx) {
    return *(volatile uint32_t*)(SDRAM_MEM + word_idx * 4);
}

int sdramTest(void) {
    // uart_set_div(0x01B1);  // 50MHz / 115200 = 434
    // timer_init_1ms();

    // Run litedram SDR init sequence via wb_ctrl CSR
    uart_puts("\r\nInitializing SDRAM...\r\n");
    sdram_hw_init();
    uart_puts("SDRAM init done.\r\n");
    uart_puts("SDRAM ready.\r\n\r\n");

    // === Test 1: Data line test ===
    uart_puts("=== Test 1: Data line test ===\r\n");
    {
        const uint32_t patterns[6] = {
            0x55555555, 0xAAAAAAAA, 0xCCCCCCCC,
            0x33333333, 0x00000000, 0xFFFFFFFF
        };
        uint8_t fail = 0;

        for(uint8_t i = 0; i < 6; i++)
            sdram_write32(i, patterns[i]);

        for(uint8_t i = 0; i < 6; i++) {
            uint32_t got = sdram_read32(i);
            uart_puts("  ["); uart_puthex16(i); uart_puts("] ");
            uart_puts("exp="); uart_puthex32(patterns[i]);
            uart_puts(" got="); uart_puthex32(got);
            if(got == patterns[i]) {
                uart_puts(" [OK]\r\n");
            } else {
                uart_puts(" [FAIL]\r\n");
                fail++;
            }
        }
        if(!fail) uart_puts("Data line test PASSED.\r\n\r\n");
        else      uart_puts("Data line test FAILED.\r\n\r\n");
    }

    // === Test 2: Address line test (32-bit) ===
    // 32MB SDRAM = 8M 32-bit words
    const uint32_t SDRAM_WORDS    = 0x800000UL;  // 8M words = 32MB
    const uint32_t MARK_INTERVAL  = 0x8000UL;    // ~128KB
    const uint32_t MAX_ERRORS     = 16;

    uint32_t err_count = 0;
    uint32_t i;

    uart_puts("=== Test 2: Address line test ===\r\n");

    uart_puts("Writing (each * = 128KB):\r\n");
    timer_reset();
    for(i = 0; i < SDRAM_WORDS; i++) {
        sdram_write32(i, i);
        if((i & (MARK_INTERVAL - 1)) == (MARK_INTERVAL - 1))
            uart_putc('*');
    }
    timer_capture();
    {
        uint32_t write_ms = timer_get_ms();
        uart_puts("\r\nWrite done. Time: ");
        uart_print_time(write_ms);
        uart_puts("  (prev: 186.000s)\r\n\r\n");
    }

    uart_puts("Verifying (each * = 128KB):\r\n");
    timer_reset();
    for(i = 0; i < SDRAM_WORDS; i++) {
        uint32_t got = sdram_read32(i);
        if(got != i) {
            err_count++;
            if(err_count <= MAX_ERRORS) {
                uart_puts("\r\nError: addr="); uart_puthex32(i);
                uart_puts(" exp="); uart_puthex32(i);
                uart_puts(" got="); uart_puthex32(got);
                uart_puts("\r\n");
            }
        }
        if((i & (MARK_INTERVAL - 1)) == (MARK_INTERVAL - 1))
            uart_putc('*');
    }
    timer_capture();
    {
        uint32_t verify_ms = timer_get_ms();
        uart_puts("\r\nVerify done. Time: ");
        uart_print_time(verify_ms);
        uart_puts("\r\n\r\n");
    }

    if(err_count == 0) {
        uart_puts("[OK] All addresses passed!\r\n");
        LED_DONE = 1;
    } else {
        uart_puts("[FAIL] Errors: "); uart_puthex32(err_count); uart_puts("\r\n");
        LED_DONE = 0;
    }
    return err_count;
}
int ov5640Test(void) {
    uint32_t t, i;
    uint8_t cam;

    /* 1. SDRAM 초기화 완료 대기 */
    uart_puts("Waiting for SDRAM init");
    sdram_hw_init();
    for (i = 0; i < 5000; i++) {
        if (SDRAM_STATUS & SDRAM_INIT_DONE) break;
        cdelay(10000);
        if ((i & 0xFF) == 0xFF) uart_putc('.');
    }
    if (SDRAM_STATUS & SDRAM_INIT_DONE)
        uart_puts(" OK\r\n");
    else
        uart_puts(" TIMEOUT\r\n");

    /* 2. OV5640 I2C 초기화 완료 대기 (최대 5초) */
    uart_puts("Waiting for I2C init");
    timer_reset();
    for (;;) {
        cam = CAM_STATUS;
        if (cam & CAM_I2C_ERROR) { uart_puts("\r\nI2C ERROR\r\n"); break; }
        if (cam & CAM_I2C_DONE)  { uart_puts("\r\nI2C DONE\r\n");  break; }
        timer_capture();
        t = timer_get_ms();
        if (t >= 5000) { uart_puts("\r\nI2C TIMEOUT (5s)\r\n"); break; }
        if ((t & 0x1FF) < 10) uart_putc('.');
        cdelay(50000);
    }

    /* 3. I2C read: Chip ID + 핵심 레지스터 확인 */
    if (cam & CAM_I2C_DONE) {
        uint8_t pid = cam_i2c_read(0x300A);
        uint8_t ver = cam_i2c_read(0x300B);
        uart_puts("Chip ID: 0x");
        uart_puthex16((uint16_t)((pid << 8) | ver));
        uart_puts(" (expect 0x5640)\r\n");

        uint8_t r3008 = cam_i2c_read(0x3008);
        uint8_t r4202 = cam_i2c_read(0x4202);
        uint8_t r3035 = cam_i2c_read(0x3035);
        uart_puts("0x3008(standby)=0x"); uart_puthex16(r3008);
        uart_puts(" 0x4202(dvp_gate)=0x"); uart_puthex16(r4202);
        uart_puts(" 0x3035(pll)=0x"); uart_puthex16(r3035);
        uart_puts("\r\n");
    }

    /* 4. VSYNC 대기 (최대 3초) */
    uart_puts("Waiting for VSYNC");
    timer_reset();
    for (;;) {
        cam = CAM_STATUS;
        if (cam & CAM_VSYNC) { uart_puts("\r\nVSYNC OK! Camera is active.\r\n"); break; }
        timer_capture();
        t = timer_get_ms();
        if (t >= 3000) { uart_puts("\r\nVSYNC TIMEOUT (3s) - no signal\r\n"); break; }
        if ((t & 0xFF) < 10) uart_putc('.');
        cdelay(50000);
    }

    /* 5. 루프: 5초마다 상태 + 레지스터 출력 */
    uart_puts("\r\n--- Status loop ---\r\n");
    timer_reset();
    uint32_t last_print = 0;
    for (;;) {
        timer_capture();
        t = timer_get_ms();
        if (t - last_print >= 5000) {
            last_print = t;
            cam = CAM_STATUS;
            uart_puts("t=");
            uart_putdec32(t / 1000);
            uart_puts("s  vsync=");
            uart_putc((cam & CAM_VSYNC) ? '1' : '0');
            uart_puts("  pclk_cnt=");
            uart_puthex16(cam_pclk_cnt());
            uart_puts("\r\n");
            // 핵심 레지스터 덤프
            uart_puts("  3008="); uart_puthex16(cam_i2c_read(0x3008));
            uart_puts(" 4202=");  uart_puthex16(cam_i2c_read(0x4202));
            uart_puts(" 3017=");  uart_puthex16(cam_i2c_read(0x3017));
            uart_puts(" 3018=");  uart_puthex16(cam_i2c_read(0x3018));
            uart_puts("\r\n");
        }
    }
    return 0;
}
//-----------------------------------------------------------------------------------

int main(void) {
    uart_set_div(0x01B1);  // 50MHz / 115200 = 434
    timer_init_1ms();
    LED_DONE = 0;
    uart_puts("\r\n=== NexTang25k Camera Debug ===\r\n");

    ov5640Test();

    for(;;) {}
}
