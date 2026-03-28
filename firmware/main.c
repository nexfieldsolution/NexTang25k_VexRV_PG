typedef unsigned char      uint8_t;
typedef unsigned short     uint16_t;
typedef unsigned int       uint32_t;

#define NOP() __asm__("ADDI x0,x0,0")

/* Timer registers @ 0x80000000 */
static inline void timer_rst(void)          { *(volatile uint8_t*)0x80000004 = 1; }
static inline void timer_snap(void)         { *(volatile uint8_t*)0x80000005 = 1; }
static inline void timer_setdiv(uint16_t d) {
    *(volatile uint8_t*)0x80000006 = d & 0xFF;
    *(volatile uint8_t*)0x80000007 = d >> 8;
}
static uint32_t timer_read(void) {
    uint8_t r; uint32_t v = 0;
    timer_snap();
    r = *(volatile uint8_t*)0x80000000; NOP(); r = *(volatile uint8_t*)0x80000000; v  = r;
    r = *(volatile uint8_t*)0x80000001; NOP(); r = *(volatile uint8_t*)0x80000001; v |= (uint32_t)r << 8;
    r = *(volatile uint8_t*)0x80000002; NOP(); r = *(volatile uint8_t*)0x80000002; v |= (uint32_t)r << 16;
    r = *(volatile uint8_t*)0x80000003; NOP(); r = *(volatile uint8_t*)0x80000003; v |= (uint32_t)r << 24;
    return v;
}

/* UART registers @ 0x80000010 */
static inline void uart_set_div(uint16_t d) {
    *(volatile uint8_t*)0x80000010 = d & 0xFF;
    *(volatile uint8_t*)0x80000011 = d >> 8;
}
static inline uint8_t uart_busy(void) {
    uint8_t r;
    r = *(volatile uint8_t*)0x80000013; NOP(); r = *(volatile uint8_t*)0x80000013;
    return r != 0;
}
static void uart_putc(char c) {
    while (uart_busy()) {}
    *(volatile uint8_t*)0x80000012 = (uint8_t)c;
}
static void uart_puts(const char *s) {
    while (*s) uart_putc(*s++);
}
static void uart_putu(uint32_t v) {
    char buf[11];
    int i = 10;
    buf[i] = '\0';
    if (v == 0) { uart_putc('0'); return; }
    while (v && i > 0) { buf[--i] = '0' + (v % 10); v /= 10; }
    uart_puts(&buf[i]);
}


/* GPIO @ 0x80000020 - bit0 = led_done */
#define GPIO_LED (*(volatile uint8_t*)0x80000020)

static void delay(uint32_t n) {
    while (n--) __asm__("nop");
}

int main(void) {
    uint32_t i = 0;
    /* 50MHz / 115200 = 434 */
    uart_set_div(434);
    for (;;) {
        GPIO_LED = 1;
        uart_puts("Hello FPGA! #:");
        uart_putu(i);
        uart_puts("\r\n");
        delay(500000);
        GPIO_LED = 0;
        delay(500000);
        i++;
    }
}
