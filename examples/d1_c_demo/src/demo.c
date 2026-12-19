/*
 * D1 oracle guest: freestanding 32-bit x86 integer workload for xianli32.
 * No libc, no compiler runtime calls intended. Pure integer C plus byte-wide
 * port-I/O helpers for the 16550 COM1 at 0x3F8 (the baseline SoC has no MMIO
 * UART). Every run-time input is volatile so the compiler must emit real code.
 */
typedef unsigned char u8;
typedef unsigned short u16;
typedef signed short i16;
typedef unsigned int u32;
typedef signed int i32;
typedef unsigned long long u64;
typedef signed long long i64;

/* ------------------------------------------------------------------ */
/* 16550 COM1 on port I/O: poll LSR.THRE before THR writes, LSR.TEMT   */
/* before returning so the final HLT cannot cut off the stop bit.      */
/* ------------------------------------------------------------------ */
#define COM1 0x3F8u

static __inline__ u8 inb(u16 port)
{
    u8 v;
    __asm__ __volatile__("inb %1, %0" : "=a"(v) : "Nd"(port));
    return v;
}

static __inline__ void outb(u16 port, u8 v)
{
    __asm__ __volatile__("outb %0, %1" : : "a"(v), "Nd"(port));
}

static void uart_putc(u8 c)
{
    /* LSR bit5 = THRE. With FIFO disabled a write while THRE=0 is dropped. */
    while ((inb((u16)(COM1 + 5u)) & 0x20u) == 0u)
        ;
    outb((u16)COM1, c);
}

static void uart_puts(const char *s)
{
    while (*s)
        uart_putc((u8)*s++);
}

static void uart_hex(u32 v)
{
    int i;
    for (i = 28; i >= 0; i -= 4) {
        u32 d = (v >> i) & 15u;
        uart_putc((u8)(d < 10u ? d + '0' : d - 10u + 'A'));
    }
}

static void uart_flush(void)
{
    /* LSR bit6 = TEMT: transmitter shift register and FIFO both empty. */
    while ((inb((u16)(COM1 + 5u)) & 0x40u) == 0u)
        ;
}

/* ------------------------------------------------------------------ */
/* FNV-1a fold over 32-bit result words                                */
/* ------------------------------------------------------------------ */
static u32 fnv(u32 h, u32 v)
{
    h ^= v;
    h *= 16777619u;
    return h;
}

/* ------------------------------------------------------------------ */
/* 1. recursive Fibonacci                                              */
/* ------------------------------------------------------------------ */
static volatile u32 g_fib_n = 16u;

static __attribute__((noinline)) u32 fib(u32 n)
{
    if (n < 2u)
        return n;
    return fib(n - 1u) + fib(n - 2u);
}

/* ------------------------------------------------------------------ */
/* 2. sieve of Eratosthenes, stack byte array                          */
/* ------------------------------------------------------------------ */
static volatile u32 g_sieve_n = 200u;

static __attribute__((noinline)) void sieve(u32 n, u32 *count, u32 *sum)
{
    u8 comp[201];
    u32 i, j, c = 0u, s = 0u;
    for (i = 0u; i <= n; i++)
        comp[i] = 0u;
    for (i = 2u; i <= n; i++) {
        if (comp[i] == 0u) {
            c++;
            s += i;
            if (i * i <= n) {
                for (j = i * i; j <= n; j += i)
                    comp[j] = 1u;
            }
        }
    }
    *count = c;
    *sum = s;
}

/* ------------------------------------------------------------------ */
/* 3. LCG fill + signed insertion sort of 24 words                     */
/* ------------------------------------------------------------------ */
#define NARR 24
static volatile u32 g_seed = 0x12345678u;

static __attribute__((noinline)) void fill_and_sort(i32 *a, u32 n, u32 seed)
{
    u32 i, j;
    for (i = 0u; i < n; i++) {
        seed = seed * 1664525u + 1013904223u;
        a[i] = (i32)seed;
    }
    for (i = 1u; i < n; i++) {
        i32 key = a[i];
        j = i;
        while (j > 0u && a[j - 1u] > key) {
            a[j] = a[j - 1u];
            j--;
        }
        a[j] = key;
    }
}

/* ------------------------------------------------------------------ */
/* 4. multiply / divide / remainder, volatile operands                 */
/* ------------------------------------------------------------------ */
static volatile i32 g_sa = -123456;
static volatile i32 g_sb = 9973;
static volatile u32 g_ua = 0xDEADBEEFu;
static volatile u32 g_ub = 0x12345677u;
static volatile i32 g_sdvd = -1000003;
static volatile i32 g_sdvs = 97;
static volatile i32 g_ndvd = 1000003;
static volatile i32 g_ndvs = -97;
static volatile u32 g_udvd = 4000000000u;
static volatile u32 g_udvs = 12345u;

/* ------------------------------------------------------------------ */
/* 5. switch: dense cases, runtime index                               */
/* ------------------------------------------------------------------ */
static volatile u32 g_sw_top = 13u;

static __attribute__((noinline)) u32 switch_mix(u32 x)
{
    switch (x) {
    case 0: return 0x00000011u;
    case 1: return x * 3u + 0x101u;
    case 2: return (x << 5) ^ 0x220u;
    case 3: return (x >> 1) + 0x330u;
    case 4: return 0x440u - x;
    case 5: return (x | 0x500u) + 7u;
    case 6: return (x & 0x0FFu) * 0x61u;
    case 7: return 0x700u + (x ^ 0x5Au);
    case 8: return (x * 9u) | 0x800u;
    case 9: return 0x900u - (x << 3);
    case 10: return 0xA00u + (x ^ (x >> 2));
    case 11: return 0xB00u + x * 11u;
    default: return x * 13u + 0xD00u;
    }
}

/* ------------------------------------------------------------------ */
/* 6. function pointers through a read-only table                      */
/* ------------------------------------------------------------------ */
typedef u32 (*binop)(u32, u32);

static __attribute__((noinline)) u32 op_add(u32 a, u32 b) { return a + b; }
static __attribute__((noinline)) u32 op_xor(u32 a, u32 b) { return a ^ b; }
static __attribute__((noinline)) u32 op_sub(u32 a, u32 b) { return a - b; }
static __attribute__((noinline)) u32 op_mul(u32 a, u32 b) { return a * (b | 1u); }
static __attribute__((noinline)) u32 op_rot(u32 a, u32 b)
{
    u32 r = b & 31u;
    if (r == 0u)
        return a;
    return (a << r) | (a >> (32u - r));
}

static binop const g_ops[5] = { op_add, op_xor, op_sub, op_mul, op_rot };
static volatile u32 g_fp_sel = 0u;

static __attribute__((noinline)) u32 fp_dispatch(u32 sel, u32 a, u32 b)
{
    binop f = g_ops[sel % 5u];
    return f(a, b);
}

/* ------------------------------------------------------------------ */
/* 7. struct with mixed widths: read, mutate, checksum                 */
/* ------------------------------------------------------------------ */
typedef struct {
    i32 key;
    u32 weight;
    u16 tag;
    i16 delta;
} Item;

static Item g_items[6] = {
    { -5000, 3u, 0x1201u, -7 },
    {  9000, 5u, 0x3302u,  4 },
    {     7, 11u, 0x7F03u, -9 },
    {  -128, 2u, 0x0004u,  1 },
    { 32000, 7u, 0xFE05u,  3 },
    {  -129, 13u, 0x1006u, -2 },
};

static volatile u32 g_item_n = 6u;

static __attribute__((noinline)) u32 struct_score(Item *it, u32 n)
{
    u32 acc = 2166136261u;
    u32 i;
    for (i = 0u; i < n; i++) {
        it[i].key += (i32)it[i].delta;
        it[i].tag = (u16)(it[i].tag + (u16)(i * 3u + 1u));
        it[i].weight ^= (u32)(u16)it[i].tag;
        acc = fnv(acc, (u32)it[i].key);
        acc = fnv(acc, it[i].weight + (u32)it[i].delta);
        acc = fnv(acc, (u32)it[i].tag);
    }
    return acc;
}

/* ------------------------------------------------------------------ */
/* main workload                                                       */
/* ------------------------------------------------------------------ */
#define NRES 21

static u32 g_res[NRES];

static __attribute__((noinline)) void workload(void)
{
    u32 i;
    u32 count = 0u, sum = 0u;
    i32 arr[NARR];
    u32 sort_cs, sw_acc, fp_acc;
    u32 a0, a1, b0, b1, seed;
    u64 up;
    i64 sp;

    g_res[0] = fib(g_fib_n);
    g_res[1] = fib(10u);

    sieve(g_sieve_n, &count, &sum);
    g_res[2] = count;
    g_res[3] = sum;

    seed = g_seed;
    fill_and_sort(arr, NARR, seed);
    sort_cs = 2166136261u;
    for (i = 0u; i < NARR; i++)
        sort_cs = fnv(sort_cs, (u32)arr[i]);
    g_res[4] = sort_cs;
    g_res[5] = (u32)arr[0];
    g_res[6] = (u32)arr[NARR - 1];

    a0 = (u32)g_sa;
    a1 = (u32)g_sb;
    g_res[7] = a0 * a1; /* signed imul low 32, bit pattern */
    up = (u64)g_ua * (u64)g_ub;
    g_res[8] = (u32)up;
    g_res[9] = (u32)(up >> 32);
    sp = (i64)g_sa * (i64)g_sb;
    g_res[10] = (u32)sp;
    g_res[11] = (u32)((u64)sp >> 32);

    g_res[12] = (u32)(g_sdvd / g_sdvs);
    g_res[13] = (u32)(g_sdvd % g_sdvs);
    g_res[14] = (u32)(g_ndvd / g_ndvs);
    g_res[15] = (u32)(g_ndvd % g_ndvs);
    g_res[16] = g_udvd / g_udvs;
    g_res[17] = g_udvd % g_udvs;

    sw_acc = 2166136261u;
    for (i = 0u; i < g_sw_top; i++)
        sw_acc = fnv(sw_acc, switch_mix(i));
    g_res[18] = sw_acc;

    fp_acc = 2166136261u;
    b0 = g_ua;
    b1 = 13u;
    for (i = 0u; i < 10u; i++) {
        u32 sel = (i + g_fp_sel) % 5u;
        fp_acc = fnv(fp_acc, fp_dispatch(sel, b0 + i * 0x01010101u, b1 + i));
    }
    g_res[19] = fp_acc;

    g_res[20] = struct_score(g_items, g_item_n);
}

void c_main(void)
{
    u32 i, cs = 2166136261u;
    static const char *const names[NRES] = {
        "FIB16", "FIB10", "PRIME_CNT", "PRIME_SUM", "SORT_CS", "SORT_MIN",
        "SORT_MAX", "SMUL32_LO", "UMUL_LO", "UMUL_HI", "SMUL64_LO", "SMUL64_HI",
        "SDIV_Q", "SDIV_R", "SDIV_NEG_Q", "SDIV_NEG_R", "UDIV_Q", "UDIV_R",
        "SWITCH_CS", "FUNCPTR_CS", "STRUCT_CS"
    };
    workload();
    for (i = 0u; i < NRES; i++) {
        cs = fnv(cs, g_res[i]);
        uart_puts(names[i]);
        uart_putc('=');
        uart_hex(g_res[i]);
        uart_putc('\n');
    }
    uart_puts("CHECKSUM=");
    uart_hex(cs);
    uart_putc('\n');
    uart_puts("XIANLI32 C DEMO PASS\n");
    uart_flush();
}
