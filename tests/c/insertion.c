// insertion_sort.c
// Sorts 320 ints (1,280 bytes > 1 KB cache) in reverse order (worst-case shifts).

#define LEN 160

int main(void) {
    int arr[LEN];

    // Fill in descending order (worst case for insertion sort)
    for (int i = 0; i < LEN; i++) {
        arr[i] = LEN - i;
    }

    for (int i = 1; i < LEN; i++) {
        int key = arr[i];
        int j = i - 1;
        while (j >= 0 && arr[j] > key) {
            arr[j + 1] = arr[j];
            j--;
        }
        arr[j + 1] = key;
    }

    return arr[0] + arr[LEN - 1];
}