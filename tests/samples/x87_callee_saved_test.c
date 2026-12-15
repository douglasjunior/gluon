/*
 * x87 callee-saved register sample. Runs x87 instructions one at a time with every callee-saved general register of the
 * Windows ABI (rbx, rbp, rsi, rdi, r12-r15 on x86-64; ebx, ebp, esi, edi on i386) loaded with a known value, and checks
 * that each value is still there afterwards. An emulator that computes an instruction out of line, as FEX does for the
 * transcendental and comparison instructions at full x87 precision, must give every register back. Built as 64-bit and
 * 32-bit. Prints "x87_callee_saved: OK" and exits 0 on success; otherwise the last line names each instruction and
 * register that changed, and the exit code is 1.
 */
#include <stdio.h>
#include <string.h>

#ifdef __x86_64__
#define NREGS 8
static const char *const reg_names[NREGS] = {"rbx", "rbp", "rsi", "rdi", "r12", "r13", "r14", "r15"};
static const unsigned long long expected[NREGS] = {
    0x1111111111111111ULL, 0x2222222222222222ULL, 0x3333333333333333ULL, 0x4444444444444444ULL,
    0x5555555555555555ULL, 0x6666666666666666ULL, 0x7777777777777777ULL, 0x0888888888888888ULL,
};
#define SYM(name) #name "(%%rip)"
/* The registers are saved on the stack, loaded, the x87 code runs, and their values are stored before the restore. */
#define LOAD_REGS                                                                                                      \
    "pushq %%rbx\n pushq %%rbp\n pushq %%rsi\n pushq %%rdi\n pushq %%r12\n pushq %%r13\n pushq %%r14\n pushq %%r15\n"   \
    "movabsq $0x1111111111111111, %%rbx\n movabsq $0x2222222222222222, %%rbp\n"                                       \
    "movabsq $0x3333333333333333, %%rsi\n movabsq $0x4444444444444444, %%rdi\n"                                       \
    "movabsq $0x5555555555555555, %%r12\n movabsq $0x6666666666666666, %%r13\n"                                       \
    "movabsq $0x7777777777777777, %%r14\n movabsq $0x0888888888888888, %%r15\n"
#define STORE_REGS                                                                                                     \
    "movq %%rbx, regs+0(%%rip)\n movq %%rbp, regs+8(%%rip)\n movq %%rsi, regs+16(%%rip)\n"                             \
    "movq %%rdi, regs+24(%%rip)\n movq %%r12, regs+32(%%rip)\n movq %%r13, regs+40(%%rip)\n"                           \
    "movq %%r14, regs+48(%%rip)\n movq %%r15, regs+56(%%rip)\n"                                                        \
    "popq %%r15\n popq %%r14\n popq %%r13\n popq %%r12\n popq %%rdi\n popq %%rsi\n popq %%rbp\n popq %%rbx\n"
#else
#define NREGS 4
static const char *const reg_names[NREGS] = {"ebx", "ebp", "esi", "edi"};
static const unsigned long long expected[NREGS] = {0x11111111ULL, 0x22222222ULL, 0x33333333ULL, 0x44444444ULL};
#define SYM(name) "_" #name
#define LOAD_REGS                                                                                                      \
    "pushl %%ebx\n pushl %%ebp\n pushl %%esi\n pushl %%edi\n"                                                         \
    "movl $0x11111111, %%ebx\n movl $0x22222222, %%ebp\n movl $0x33333333, %%esi\n movl $0x44444444, %%edi\n"
#define STORE_REGS                                                                                                     \
    "movl %%ebx, _regs+0\n movl $0, _regs+4\n movl %%ebp, _regs+8\n movl $0, _regs+12\n"                              \
    "movl %%esi, _regs+16\n movl $0, _regs+20\n movl %%edi, _regs+24\n movl $0, _regs+28\n"                           \
    "popl %%edi\n popl %%esi\n popl %%ebp\n popl %%ebx\n"
#endif

/* Read by name from the assembly, so not static. */
unsigned long long regs[NREGS];
double result;
long double result80;
long long int64_value = 1234;
float one = 1.0f;

static char failures[2048];
static int failed;

/* check: compares the registers stored by the last block. */
static void check(const char *instruction) {
    int i;
    for (i = 0; i < NREGS; i++) {
        if (regs[i] == expected[i]) continue;
        printf("%s changed %s to 0x%llx\n", instruction, reg_names[i], regs[i]);
        if (strlen(failures) + 64 < sizeof(failures)) {
            snprintf(failures + strlen(failures), sizeof(failures) - strlen(failures), " %s:%s", instruction,
                     reg_names[i]);
        }
        failed = 1;
    }
}

/* X87(name, code): runs code, which must leave the x87 stack as it found it, between LOAD_REGS and STORE_REGS. */
#define X87(name, code)                                                                                                \
    do {                                                                                                               \
        __asm__ volatile(LOAD_REGS code STORE_REGS ::: "memory", "cc", "st", "st(1)");                                \
        check(name);                                                                                                   \
    } while (0)

int main(void) {
    X87("fild/fadd", "fildq " SYM(int64_value) "\n fadds " SYM(one) "\n fstpl " SYM(result) "\n");
    X87("fdiv", "fildq " SYM(int64_value) "\n fld1\n fdivrp\n fstpt " SYM(result80) "\n");
    X87("fsqrt", "fldt " SYM(result80) "\n fsqrt\n fistpq " SYM(int64_value) "\n");
    X87("f2xm1", "fld1\n fldl2e\n fmulp\n f2xm1\n fstpl " SYM(result) "\n");
    X87("fsin", "fldpi\n fsin\n fstpl " SYM(result) "\n");
    X87("fcos", "fldpi\n fcos\n fstpl " SYM(result) "\n");
    X87("fsincos", "fldpi\n fsincos\n fstpl " SYM(result) "\n fstpl " SYM(result) "\n");
    X87("fptan", "fldpi\n fptan\n fstpl " SYM(result) "\n fstpl " SYM(result) "\n");
    X87("fpatan", "fld1\n fldpi\n fpatan\n fstpl " SYM(result) "\n");
    X87("fyl2x", "fld1\n fldpi\n fyl2x\n fstpl " SYM(result) "\n");
    X87("fyl2xp1", "fld1\n fldl2e\n fyl2xp1\n fstpl " SYM(result) "\n");
    X87("fprem", "fld1\n fldpi\n fprem\n fstpl " SYM(result) "\n fstpl " SYM(result) "\n");
    X87("fprem1", "fld1\n fldpi\n fprem1\n fstpl " SYM(result) "\n fstpl " SYM(result) "\n");
    X87("frndint", "fldpi\n frndint\n fstpl " SYM(result) "\n");
    X87("fscale", "fldpi\n fld1\n fscale\n fstp %%st(1)\n fstpl " SYM(result) "\n");
    X87("fxtract", "fldpi\n fxtract\n fstpl " SYM(result) "\n fstpl " SYM(result) "\n");
    X87("fcomip", "fldpi\n fld1\n fcomip %%st(1)\n fstp %%st(0)\n");
    X87("fucomip", "fldpi\n fld1\n fucomip %%st(1)\n fstp %%st(0)\n");
    X87("fcompp", "fldpi\n fld1\n fcompp\n");

    if (failed) {
        printf("x87_callee_saved: changed%s\n", failures);
        return 1;
    }
    printf("x87_callee_saved: OK\n");
    return 0;
}
