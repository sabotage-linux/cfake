#ifdef SAYHI
#else
#endif
.globl gethi
gethi:
    mov $42, %eax
    ret
