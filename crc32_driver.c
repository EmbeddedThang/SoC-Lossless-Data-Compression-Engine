#include "crc32_driver.h"

void crc32_hw_reset(void)
{
    IOWR(CRC32_0_BASE, CRC32_REG_CONTROL, 1);
}

void crc32_hw_write_byte(uint8_t value)
{
    IOWR(CRC32_0_BASE, CRC32_REG_DATA, value);
}

void crc32_hw_write_buffer(const uint8_t *data, uint32_t length)
{
    uint32_t i;

    crc32_hw_reset();

    for (i = 0; i < length; i++) {
        crc32_hw_write_byte(data[i]);
    }
}

uint32_t crc32_hw_read_result(void)
{
    return IORD(CRC32_0_BASE, CRC32_REG_RESULT);
}

void crc32_hw_set_expected(uint32_t expected)
{
    IOWR(CRC32_0_BASE, CRC32_REG_EXPECTED, expected);
}

int crc32_hw_check(void)
{
    return (int)(IORD(CRC32_0_BASE, CRC32_REG_STATUS) & 0x1);
}
