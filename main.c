#include <stdio.h>
#include <stdint.h>
#include "system.h"
#include "crc32_driver.h"

int main(void)
{
    // CRC-32 standard test vector: ASCII "123456789"
    const uint8_t message[] = "123456789";
    const uint32_t expected = 0xCBF43926;
    uint32_t result;

    printf("CRC-32 hardware test\r\n");

    crc32_hw_write_buffer(message, 9);
    result = crc32_hw_read_result();

    printf("Calculated CRC: 0x%08lX\r\n", (unsigned long)result);
    printf("Expected CRC:   0x%08lX\r\n", (unsigned long)expected);

    crc32_hw_set_expected(expected);

    if (crc32_hw_check()) {
        printf("CRC PASS\r\n");
    } else {
        printf("CRC FAIL\r\n");
    }

    while (1) {
        // Keep program running.
    }

    return 0;
}
