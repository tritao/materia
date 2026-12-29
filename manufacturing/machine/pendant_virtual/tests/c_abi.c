/* The library through its C header, as the editor links it: every export is present, handles pass by value, and each error code
 * reaches the caller. What the pendant does with its inputs is tested in src/lib.rs. */
#include "pendant_virtual.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(condition) \
    do { \
        if (!(condition)) { \
            fprintf(stderr, "%s:%d: check failed: %s\n", __FILE__, __LINE__, #condition); \
            exit(1); \
        } \
    } while (0)

static void frames(pendant_virtual_handle pendant) {
    uint8_t frame[PENDANT_VIRTUAL_STATE_BYTES] = {0};
    uint32_t size = 0;
    CHECK(pendant_virtual_tick(pendant, 10, 0, 3, 1, 0, 1, 1) == 1);
    CHECK(pendant_virtual_tick(pendant, 11, 0, 3, 1, 0, 1, 1) == 0);
    CHECK(pendant_virtual_frame(pendant, NULL, &size) == 0 && size == PENDANT_VIRTUAL_STATE_BYTES);
    CHECK(pendant_virtual_frame(pendant, frame, &size) == 0 && size == PENDANT_VIRTUAL_STATE_BYTES);
    const uint8_t empty[PENDANT_VIRTUAL_STATE_BYTES] = {0};
    CHECK(memcmp(frame, empty, sizeof(frame)) != 0);
    CHECK(pendant_virtual_frame(pendant, frame, NULL) == PENDANT_VIRTUAL_ERROR_ARGUMENT);
}

static void display(pendant_virtual_handle pendant) {
    uint8_t *pixels = malloc(PENDANT_VIRTUAL_PIXELS);
    CHECK(pixels != NULL);
    memset(pixels, 7, PENDANT_VIRTUAL_PIXELS);
    uint32_t size = PENDANT_VIRTUAL_PIXELS - 1;
    CHECK(pendant_virtual_pixels(pendant, 20, pixels, &size) == 0 && size == PENDANT_VIRTUAL_PIXELS);
    CHECK(pixels[0] == 7);
    CHECK(pendant_virtual_pixels(pendant, 20, pixels, &size) == 0 && size == PENDANT_VIRTUAL_PIXELS);
    uint32_t lit = 0;
    for (uint32_t i = 0; i < PENDANT_VIRTUAL_PIXELS; i++) {
        CHECK(pixels[i] == 0 || pixels[i] == 255);
        lit += pixels[i] != 0;
    }
    CHECK(lit > 0);
    free(pixels);

    uint8_t power = 9, leds = 9;
    CHECK(pendant_virtual_display_power(pendant, 20, &power) == 0 && power == PENDANT_VIRTUAL_POWER_ON);
    CHECK(pendant_virtual_display_power(pendant, 100000, &power) == 0 && power == PENDANT_VIRTUAL_POWER_OFF);
    CHECK(pendant_virtual_leds(pendant, 20, &leds) == 0 && leds == 0);
    uint32_t first = 0, second = 1;
    CHECK(pendant_virtual_checksum(pendant, 20, &first) == 0);
    CHECK(pendant_virtual_checksum(pendant, 20, &second) == 0 && first == second);
}

static void refusals(pendant_virtual_handle pendant) {
    const uint8_t junk[3] = {1, 2, 3};
    uint8_t axis = 0;
    int32_t distance = 0;
    CHECK(pendant_virtual_create(0, NULL) == PENDANT_VIRTUAL_ERROR_ARGUMENT);
    CHECK(pendant_virtual_on_frame(pendant, 30, 0x7ff, junk, 0) == 0
        || pendant_virtual_on_frame(pendant, 30, 0x7ff, junk, 0) == PENDANT_VIRTUAL_ERROR_FRAME);
    CHECK(pendant_virtual_on_frame(pendant, 30, 0x7ff, NULL, 1) == PENDANT_VIRTUAL_ERROR_ARGUMENT);
    CHECK(pendant_virtual_attach_controller(pendant, 30, junk, sizeof(junk), NULL, 0, NULL, 0)
        == PENDANT_VIRTUAL_ERROR_ARGUMENT);
    CHECK(pendant_virtual_attach_controller(pendant, 30, NULL, 3, NULL, 0, NULL, 0) == PENDANT_VIRTUAL_ERROR_ARGUMENT);
    CHECK(pendant_virtual_set_conditions(pendant, 0) == PENDANT_VIRTUAL_ERROR_ARGUMENT);
    CHECK(pendant_virtual_take_jog(pendant, &axis, &distance) == PENDANT_VIRTUAL_ERROR_ARGUMENT);
}

int main(void) {
    pendant_virtual_handle pendant = {0}, other = {0};
    CHECK(pendant_virtual_create(0, &pendant) == 0 && pendant.id != 0);
    CHECK(pendant_virtual_create(0, &other) == 0 && other.id != pendant.id);
    frames(pendant);
    display(pendant);
    refusals(pendant);

    uint8_t leds = 0;
    pendant_virtual_destroy(pendant);
    CHECK(pendant_virtual_leds(pendant, 40, &leds) == PENDANT_VIRTUAL_ERROR_HANDLE);
    CHECK(pendant_virtual_leds(other, 40, &leds) == 0);
    pendant_virtual_destroy(other);
    pendant_virtual_destroy(other);
    return 0;
}
