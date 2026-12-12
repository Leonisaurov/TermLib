#include "mathlib.h"

#include <cstdio>

extern "C" int helper_double(int value) { return arm_mul(value, 2); }

extern "C" int helper_print(int value) {
    std::printf("C++ helper: %d doubled is %d\n", value, helper_double(value));
    return helper_double(value);
}
