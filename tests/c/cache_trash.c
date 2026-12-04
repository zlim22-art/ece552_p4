// cache_thrash.c
// Stresses set-associativity & victim cache by striding across 512-byte set aliases.

#define STRIDE 128  // 128 * 4 bytes = 512 bytes (aliases to Set 0 in a 32-set cache)
#define WAYS   4    // 4 competing lines > 2 L1 ways -> thrashes 2-way, fits in 2-way + 2-way victim

int main(void) {
    volatile int buf[WAYS * STRIDE];
    int sum = 0;

    // Cold initialization
    for (int w = 0; w < WAYS; w++) {
        buf[w * STRIDE] = w + 1;
    }

    // Repeated access to 4 aliased lines in Set 0
    for (int iter = 0; iter < 40; iter++) {
        for (int w = 0; w < WAYS; w++) {
            sum += buf[w * STRIDE];
            buf[w * STRIDE] = sum & 0xFF;
        }
    }

    return sum;
}
