typedef unsigned char      uint8_t;
typedef unsigned short     uint16_t;
typedef unsigned int       uint32_t;

#define NOP() __asm__("ADDI x0,x0,0")

#define UART_BASE  0x80000100
#define TIMER_BASE 0x80000200
#define LED_BASE   0x80000000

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
#define GPIO_LED (*(volatile uint8_t*)(LED_BASE+0x0))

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
#define SDRAM_STATUS (*(volatile uint8_t*)0x80000320)
#define SDRAM_INIT_DONE (1 << 0)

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
#define SDRAM_BASE 0x40000000UL

static void sdram_write32(uint32_t word_idx, uint32_t data) {
    *(volatile uint32_t*)(SDRAM_BASE + word_idx * 4) = data;
}
static uint32_t sdram_read32(uint32_t word_idx) {
    return *(volatile uint32_t*)(SDRAM_BASE + word_idx * 4);
}

int main(void) {
    uart_set_div(0x01B1);  // 50MHz / 115200 = 434
    timer_init_1ms();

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
        GPIO_LED = 1;
    } else {
        uart_puts("[FAIL] Errors: "); uart_puthex32(err_count); uart_puts("\r\n");
        GPIO_LED = 0;
    }

    for(;;) {}
}
