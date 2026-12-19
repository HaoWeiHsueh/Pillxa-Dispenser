#include "stall_report.h"

extern void capture(const char *line, uint8_t length);
static bool output(const char *line, uint8_t length) {
    capture(line, length);
    return true;
}
static bool busy(const char *line, uint8_t length) {
    (void)line;
    (void)length;
    return false;
}
#define CHECK(predicate) do { if (!(predicate)) return __LINE__; } while (0)

int test(void) {
    StallReport a, b;
    CHECK(!stall_init(&a, 4, 0));
    CHECK(stall_init(&a, 2, 100) && stall_init(&b, 3, 204));
    CHECK(!stall_begin(&a, 100) && !stall_begin(&b, 0));
    CHECK(stall_begin(&a, 101) && stall_begin(&b, 205));
    CHECK(!stall_flush(&a, busy) && stall_flush(&a, output));
    CHECK(stall_flush(&b, output));
    CHECK(!stall_verify(&a, 101, true));
    CHECK(stall_button(&a, 101) && !stall_button(&a, 101));
    CHECK(stall_flush(&a, output));
    CHECK(!stall_verify(&a, 99, true));
    CHECK(stall_verify(&a, 101, false) && stall_flush(&a, output));
    CHECK(!stall_verify(&a, 101, true));
    CHECK(stall_button(&a, 101) && stall_verify(&a, 101, true));
    CHECK(!stall_flush(&a, busy) && stall_flush(&a, output));
    CHECK(stall_flush(&a, output) && !stall_verify(&a, 101, true));
    CHECK(stall_button(&b, 205) && stall_verify(&b, 205, true));
    CHECK(stall_flush(&b, output));
    stall_resync(&b);
    CHECK(stall_flush(&b, output));
    CHECK(stall_begin(&b, 206) && stall_button(&b, 206));
    CHECK(stall_verify(&b, 206, true) && stall_begin(&b, UINT32_MAX));
    CHECK(!stall_verify(&b, 206, true) && !stall_begin(&b, 1));
    CHECK(stall_flush(&b, output));
    return 0;
}
