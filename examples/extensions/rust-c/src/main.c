#include <stdio.h>

int rust_add(int a, int b);

int main(void) {
    printf("%d\n", rust_add(20, 22));
    return 0;
}
