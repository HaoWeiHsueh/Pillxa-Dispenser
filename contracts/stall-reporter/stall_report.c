#include "stall_report.h"

static bool valid(const StallReport *s) {
    return s && (s->motor == 2 || s->motor == 3);
}

bool stall_init(StallReport *s, uint8_t motor, uint32_t last_reserved) {
    if (!s) return false;
    *s = (StallReport){.incident = last_reserved, .motor = motor};
    return valid(s);
}

bool stall_begin(StallReport *s, uint32_t reserved_id) {
    if (!valid(s) || reserved_id <= s->incident) return false;
    s->incident = reserved_id;
    s->phase = STALL_BLOCKED;
    s->send_alarm = true;
    s->send_clear = false;
    return true;
}

bool stall_button(StallReport *s, uint32_t id) {
    if (!valid(s) || s->incident != id || s->phase != STALL_BLOCKED) return false;
    s->phase = STALL_BUTTON_PRESSED;
    return true;
}

bool stall_verify(StallReport *s, uint32_t id, bool physically_clear) {
    if (!valid(s) || s->incident != id || s->phase != STALL_BUTTON_PRESSED)
        return false;
    s->phase = physically_clear ? STALL_VERIFIED_CLEAR : STALL_BLOCKED;
    s->send_clear = physically_clear;
    if (!physically_clear) s->send_alarm = true;
    return true;
}

void stall_resync(StallReport *s) {
    if (!valid(s) || s->phase == STALL_IDLE) return;
    s->send_alarm = true;
    s->send_clear = s->phase == STALL_VERIFIED_CLEAR;
}

static bool emit(const StallReport *s, bool cleared, StallEnqueue enqueue) {
    char line[32], digits[10];
    const char *prefix = cleared ? "stall_cleared:" : "stalled:";
    uint8_t n = 0, used = 0;
    while (*prefix) line[n++] = *prefix++;
    line[n++] = (char)('0' + s->motor);
    line[n++] = ':';
    uint32_t id = s->incident;
    do {
        digits[used++] = (char)('0' + id % 10u);
        id /= 10u;
    } while (id);
    while (used) line[n++] = digits[--used];
    line[n++] = '\r';
    line[n++] = '\n';
    return enqueue(line, n);
}

bool stall_flush(StallReport *s, StallEnqueue enqueue) {
    if (!valid(s) || !enqueue) return false;
    if (s->send_alarm) {
        if (!emit(s, false, enqueue)) return false;
        s->send_alarm = false;
    }
    if (s->send_clear) {
        if (s->phase != STALL_VERIFIED_CLEAR || !emit(s, true, enqueue))
            return false;
        s->send_clear = false;
    }
    return true;
}
