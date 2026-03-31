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

/* GPIO */
#define GPIO_LED (*(volatile uint8_t*)(LED_BASE+0x0))

/* SDRAM bridge @ 0x80000320 (transparent single-word access)
 *
 *   0x320: status  {6'b0, busy, init_fin}  — bit0=init_fin, bit1=busy
 *   0x324: adr[7:0]       (write before CMD)
 *   0x328: adr[15:8]      (write before CMD)
 *   0x32C: adr[23:16]     (write before CMD)
 *   0x330: adr[24]        (write before CMD)
 *   0x334: wr_data[7:0]   (write before CMD, write ops only)
 *   0x338: wr_data[15:8]  (write before CMD, write ops only)
 *   0x33C: cmd            (0=write, 1=read — triggers operation)
 *   0x340: rd_data[7:0]   (read after busy clears)
 *   0x344: rd_data[15:8]  (read after busy clears)
 */
#define SDRAM_STATUS  (*(volatile uint8_t*)0x80000320)
#define SDRAM_ADR0    (*(volatile uint8_t*)0x80000324)
#define SDRAM_ADR1    (*(volatile uint8_t*)0x80000328)
#define SDRAM_ADR2    (*(volatile uint8_t*)0x8000032C)
#define SDRAM_ADR3    (*(volatile uint8_t*)0x80000330)
#define SDRAM_WR_LO   (*(volatile uint8_t*)0x80000334)
#define SDRAM_WR_HI   (*(volatile uint8_t*)0x80000338)
#define SDRAM_CMD     (*(volatile uint8_t*)0x8000033C)
#define SDRAM_RD_LO   (*(volatile uint8_t*)0x80000340)
#define SDRAM_RD_HI   (*(volatile uint8_t*)0x80000344)

#define SDRAM_INIT_FIN (1 << 0)
#define SDRAM_BUSY     (1 << 1)

static void sdram_write_uint16(uint32_t addr, uint16_t data) {
    while(SDRAM_STATUS & SDRAM_BUSY) {}
    SDRAM_ADR0 = addr & 0xFF;
    SDRAM_ADR1 = (addr >>  8) & 0xFF;
    SDRAM_ADR2 = (addr >> 16) & 0xFF;
    SDRAM_ADR3 = (addr >> 24) & 0x01;
    SDRAM_WR_LO = data & 0xFF;
    SDRAM_WR_HI = data >> 8;
    SDRAM_CMD = 0;  // 0=write, triggers single-word write operation
    while(SDRAM_STATUS & SDRAM_BUSY) {}
}

static uint16_t sdram_read_uint16(uint32_t addr) {
    while(SDRAM_STATUS & SDRAM_BUSY) {}
    SDRAM_ADR0 = addr & 0xFF;
    SDRAM_ADR1 = (addr >>  8) & 0xFF;
    SDRAM_ADR2 = (addr >> 16) & 0xFF;
    SDRAM_ADR3 = (addr >> 24) & 0x01;
    SDRAM_CMD = 1;  // 1=read, triggers single-word read operation
    while(SDRAM_STATUS & SDRAM_BUSY) {}
    return ((uint16_t)SDRAM_RD_HI << 8) | SDRAM_RD_LO;
}

// addr: word address of the low 16-bit half (high half at addr+1)
static void sdram_write(uint32_t addr, uint32_t data) {
    sdram_write_uint16(addr,     (uint16_t)(data & 0xFFFF));
    sdram_write_uint16(addr + 1, (uint16_t)(data >> 16));
}

static uint32_t sdram_read(uint32_t addr) {
    uint32_t lo = sdram_read_uint16(addr);
    uint32_t hi = sdram_read_uint16(addr + 1);
    return (hi << 16) | lo;
}

static void uart_puthex32(uint32_t v) {
    uart_puthex16((uint16_t)(v >> 16));
    uart_puthex16((uint16_t)(v & 0xFFFF));
}

int main(void) {
    uart_set_div(0x01B1);  // 50MHz / 115200 = 434

    // Wait for SDRAM init
    uart_puts("\r\nWaiting for SDRAM init...\r\n");
    while(!(SDRAM_STATUS & SDRAM_INIT_FIN)) {}
    uart_puts("SDRAM ready.\r\n\r\n");

    // === Test 1: Data line test ===
    // 32-bit alternating patterns to catch stuck/crossed data lines
    uart_puts("=== Test 1: Data line test ===\r\n");
    {
        const uint32_t patterns[6] = {
            0x55555555, 0xAAAAAAAA, 0xCCCCCCCC,
            0x33333333, 0x00000000, 0xFFFFFFFF
        };
        uint8_t fail = 0;

        // Write all patterns (each 32-bit uses 2 consecutive word addresses)
        for(uint8_t i = 0; i < 6; i++)
            sdram_write(i * 2, patterns[i]);

        // Read back and verify
        for(uint8_t i = 0; i < 6; i++) {
            uint32_t got = sdram_read(i * 2);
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

        if(!fail)
            uart_puts("Data line test PASSED.\r\n\r\n");
        else
            uart_puts("Data line test FAILED.\r\n\r\n");
    }

    // === Test 2: Address line test ===
    // Write addr value to each 32-bit location, read back and verify.
    // Each entry occupies 2 word addresses; total 16M entries for 64MB SDRAM.
    // Print '*' every 128KB, report up to MAX_ERRORS mismatches.

    const uint32_t SDRAM_COUNT   = 0x1000000UL; // 16M 32-bit entries (64MB)
    const uint32_t MARK_INTERVAL = 0x8000UL;    // 128KB = 32K 32-bit entries
    const uint32_t MAX_ERRORS    = 16;

    uint32_t err_count = 0;
    uint32_t i;

    uart_puts("=== Test 2: Address line test ===\r\n");

    // --- Write phase ---
    uart_puts("Writing (each * = 128KB):\r\n");
    for(i = 0; i < SDRAM_COUNT; i++) {
        sdram_write(i * 2, i);
        if((i & (MARK_INTERVAL - 1)) == (MARK_INTERVAL - 1))
            uart_putc('*');
    }
    uart_puts("\r\nWrite done.\r\n\r\n");

    // --- Verify phase ---
    uart_puts("Verifying (each * = 128KB):\r\n");
    for(i = 0; i < SDRAM_COUNT; i++) {
        uint32_t got = sdram_read(i * 2);
        if(got != i) {
            err_count++;
            if(err_count <= MAX_ERRORS) {
                uart_puts("\r\nError: addr=");
                uart_puthex32(i);
                uart_puts(" exp=");
                uart_puthex32(i);
                uart_puts(" got=");
                uart_puthex32(got);
                uart_puts("\r\n");
            }
        }
        if((i & (MARK_INTERVAL - 1)) == (MARK_INTERVAL - 1))
            uart_putc('*');
    }
    uart_puts("\r\n\r\n");

    // --- Result ---
    if(err_count == 0) {
        uart_puts("[OK] All addresses passed!\r\n");
        GPIO_LED = 1;
    } else {
        uart_puts("[FAIL] Errors: ");
        uart_puthex32(err_count);
        uart_puts("\r\n");
        GPIO_LED = 0;
    }

    for(;;) {}
}
