/* An exact end address catches tail overreads that result checks cannot. */
#include <sys/mman.h>
#include <unistd.h>
#include <stdint.h>
#include <stdlib.h>

static size_t page_size(void) {
    long n = sysconf(_SC_PAGESIZE);
    if (n <= 0) abort();
    return (size_t)n;
}

uint8_t *sf_guard_alloc(size_t bytes) {
    size_t page = page_size();
    size_t data = (bytes + page - 1) / page * page;
    uint8_t *p = mmap(NULL, data + page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (p == MAP_FAILED || mprotect(p + data, page, PROT_NONE)) abort();
    return p + data - bytes;
}

void sf_guard_free(uint8_t *a, size_t bytes) {
    size_t page = page_size();
    size_t data = (bytes + page - 1) / page * page;
    if (munmap(a + bytes - data, data + page)) abort();
}
