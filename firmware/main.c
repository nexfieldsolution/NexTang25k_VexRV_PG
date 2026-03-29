typedef unsigned char      uint8_t;
typedef unsigned short     uint16_t;
typedef unsigned int       uint32_t;

#define NOP() __asm__("ADDI x0,x0,0")

#define UART_BASE  0x80000100
#define TIMER_BASE 0x80000200
#define LED_BASE   0x80000000

#define REG_OFFESET(addr) ((addr<<2) ) // 4-byte word aligned, so lower 4 bits are the offset

/* Timer registers @ 0x80000200 - 4-byte word aligned */
/* REG(0)=count[7:0], REG(1)=count[15:8], REG(2)=count[23:16], REG(3)=count[31:24] */
/* REG(4)=rst,        REG(5)=snap,         REG(6)=div[7:0],     REG(7)=div[15:8]   */
static inline void timer_rst(void)          { *(volatile uint8_t*)(TIMER_BASE+REG_OFFESET(4)) = 1; }
static inline void timer_snap(void)         { *(volatile uint8_t*)(TIMER_BASE+REG_OFFESET(5)) = 1; }
static inline void timer_setdiv(uint16_t d) {
    *(volatile uint8_t*)(TIMER_BASE+REG_OFFESET(6)) = d & 0xFF;
    *(volatile uint8_t*)(TIMER_BASE+REG_OFFESET(7)) = d >> 8;
}
static uint32_t timer_read(void) {
    uint8_t r; uint32_t v = 0;
    timer_snap();
    r = *(volatile uint8_t*)(TIMER_BASE+REG_OFFESET(0)); NOP(); r = *(volatile uint8_t*)(TIMER_BASE+REG_OFFESET(0)); v  = r;
    r = *(volatile uint8_t*)(TIMER_BASE+REG_OFFESET(1)); NOP(); r = *(volatile uint8_t*)(TIMER_BASE+REG_OFFESET(1)); v |= (uint32_t)r << 8;
    r = *(volatile uint8_t*)(TIMER_BASE+REG_OFFESET(2)); NOP(); r = *(volatile uint8_t*)(TIMER_BASE+REG_OFFESET(2)); v |= (uint32_t)r << 16;
    r = *(volatile uint8_t*)(TIMER_BASE+REG_OFFESET(3)); NOP(); r = *(volatile uint8_t*)(TIMER_BASE+REG_OFFESET(3)); v |= (uint32_t)r << 24;
    return v;
}

/* UART registers @ 0x80000100 - 4-byte word aligned */
/* REG(0)=div[7:0], REG(1)=div[15:8], REG(2)=data, REG(3)=busy */
static inline void uart_set_div(uint16_t d) {
    *(volatile uint8_t*)(UART_BASE+REG_OFFESET(0)) = d & 0xFF;
    *(volatile uint8_t*)(UART_BASE+REG_OFFESET(1)) = d >> 8;
}
static uint8_t uart_busy(void) {
    return (*(volatile uint8_t*)(UART_BASE+REG_OFFESET(3))) != 0;
}
static uint8_t uart_rx_ready(void) {
    return (*(volatile uint8_t*)(UART_BASE+REG_OFFESET(5))) != 0;
}
static char uart_getc(void) {
    while (!uart_rx_ready()) {}
    char c = *(volatile uint8_t*)(UART_BASE+REG_OFFESET(4));
    return c;
}
static void uart_putc(char c) {
    while (uart_busy()) {}
    *(volatile uint8_t*)(UART_BASE+REG_OFFESET(2)) = (uint8_t)c;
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


/* GPIO @ 0x80000000 - bit0 = led_done */
#define GPIO_LED (*(volatile uint8_t*)(LED_BASE+0x0))

static void delay(uint32_t n) {
    while (n--) __asm__("nop");
}

int main(void) {
    uint32_t i = 0;

    // UART 보레이트 설정 (50MHz / 115200 = 434 => 0x01B1)
    uart_set_div(0x01B1);

    uart_puts("UART echo test, Enter characters on terminal...\r\n");
    for (;;) {
        GPIO_LED = 1;

        // 한 글자를 입력받을 때까지 대기
        char c = uart_getc();
        
        // 입력받은 글자를 다시 출력 (에코)
        uart_putc(c);

        GPIO_LED = 0;
        i++;
    }
}
