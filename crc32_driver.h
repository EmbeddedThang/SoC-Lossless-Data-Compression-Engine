#ifndef CRC32_DRIVER_H
#define CRC32_DRIVER_H

#include <stdint.h>
#include "system.h"
#include "io.h"

// In Platform Designer, name the peripheral instance crc32_0.
// The generated system.h should then define CRC32_0_BASE.
#ifndef CRC32_0_BASE
#error "CRC32_0_BASE is missing. Add the crc32_0 peripheral to the Nios II system and regenerate BSP."
#endif

#define CRC32_REG_DATA      0
#define CRC32_REG_CONTROL   1
#define CRC32_REG_RESULT    2
#define CRC32_REG_EXPECTED  3
#define CRC32_REG_STATUS    4

void crc32_hw_reset(void);
void crc32_hw_write_byte(uint8_t value);
void crc32_hw_write_buffer(const uint8_t *data, uint32_t length);
uint32_t crc32_hw_read_result(void);
void crc32_hw_set_expected(uint32_t expected);
int crc32_hw_check(void);

#endif
