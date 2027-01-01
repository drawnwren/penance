#include "local.h"

#ifdef __APPLE__
#define SYMBOL _from_asm
#else
#define SYMBOL from_asm
#endif

    .text
    .globl SYMBOL
SYMBOL:
#if defined(__x86_64__)
    movl $(LOCAL + ASM_OPTION), %eax
#elif defined(__aarch64__)
    mov w0, #(LOCAL + ASM_OPTION)
#endif
    ret

#ifdef __ELF__
    .section .note.GNU-stack, "", %progbits
#endif
