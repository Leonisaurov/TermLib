#include "mathlib.h"

#include <stdio.h>

int helper_print(int value);

int main(void) {
    int sum = arm_add(20, 22);
    printf("ARM64 C: %d + %d = %d\n", 20, 22, sum);
    printf("pointer size: %d bytes\n", (int)sizeof(void *));
    helper_print(sum);
    return sum == 42 ? 0 : 1;
}
