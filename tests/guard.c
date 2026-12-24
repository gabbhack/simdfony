/* An exact end address catches tail overreads that result checks cannot. */
#include <sys/mman.h>
#include <unistd.h>
#include <stdint.h>
#include <stdlib.h>

uint8_t *sf_guard_alloc(void) {
    size_t n = (size_t)sysconf(_SC_PAGESIZE);
    uint8_t *p = mmap(NULL, n*2, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (p == MAP_FAILED || mprotect(p + n, n, PROT_NONE)) abort();
    return p + n - 256;
}
void sf_guard_free(uint8_t *a) {
    size_t n = (size_t)sysconf(_SC_PAGESIZE);
    if (munmap(a + 256 - n, n*2)) abort();
}
