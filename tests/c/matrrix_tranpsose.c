// matrix_transpose.c
// 2 KB total working set (two 16x16 int matrices) overflowing a 1 KB cache.

#define N 16

int main(void) {
    int src[N][N];
    int dst[N][N];

    // Initialize matrix using shifts/adds (no multiply instruction)
    for (int i = 0; i < N; i++) {
        for (int j = 0; j < N; j++) {
            src[i][j] = (i << 4) + j;
        }
    }

    // Transpose: row-major reads (high spatial locality) + column-major writes (strided)
    for (int pass = 0; pass < 4; pass++) {
        for (int i = 0; i < N; i++) {
            for (int j = 0; j < N; j++) {
                dst[j][i] = src[i][j] + pass;
            }
        }
    }

    return dst[N - 1][N - 1];
}