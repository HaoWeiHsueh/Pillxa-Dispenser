#ifndef PILLXA_STALL_REPORT_H
#define PILLXA_STALL_REPORT_H
#include <stdbool.h>
#include <stdint.h>

typedef enum {
    STALL_IDLE, STALL_BLOCKED, STALL_BUTTON_PRESSED, STALL_VERIFIED_CLEAR
} StallPhase;

typedef struct {
    uint32_t incident;
    uint8_t motor;
    StallPhase phase;
    bool send_alarm;
    bool send_clear;
} StallReport;

// Called on one serialized event loop. The sender must copy or queue the
// complete line before returning true. No GPIO, motor or transport ownership.
typedef bool (*StallEnqueue)(const char *line, uint8_t length);
bool stall_init(StallReport *s, uint8_t motor, uint32_t last_reserved);
bool stall_begin(StallReport *s, uint32_t reserved_id);
bool stall_button(StallReport *s, uint32_t incident);
bool stall_verify(StallReport *s, uint32_t incident, bool physically_clear);
void stall_resync(StallReport *s);
bool stall_flush(StallReport *s, StallEnqueue enqueue);
#endif
