CRC-32 SoC source package
=========================

Target:
- Intel DE10-Lite
- Quartus Prime / Platform Designer (Qsys)
- Nios II
- Verilog HDL
- Avalon-MM memory-mapped peripheral

Files:
- crc32.v           : CRC-32/ISO-HDLC byte-at-a-time core
- crc32_checker.v   : standalone CRC comparison wrapper
- crc32_avalon.v    : Avalon-MM peripheral
- crc32_tb.v        : testbench for CRC core
- crc32_driver.h    : Nios II C driver declarations and register map
- crc32_driver.c    : Nios II C driver
- main.c            : standard test using "123456789"

Register map (word addresses):
0 DATA      write: append writedata[7:0]
1 CONTROL   write bit 0 = 1: reset CRC accumulator
2 RESULT    read: finalized CRC-32
3 EXPECTED  write/read: expected CRC value
4 STATUS    read bit 0: 1 if RESULT equals EXPECTED

Important integration notes:
1. Add crc32_avalon.v as a custom component in Platform Designer.
2. Export clk, reset_n, address[2:0], read, write, writedata[31:0],
   and readdata[31:0] as an Avalon-MM slave interface.
3. Configure the slave for a 32-bit data width and a 3-bit word address.
   The HDL address is a word address, so do not add byte-address shifting
   inside the Verilog module.
4. Connect the slave to the Nios II data master and clock/reset.
5. Name the component instance crc32_0, generate the system, then regenerate
   the Nios II BSP so system.h contains CRC32_0_BASE.
6. Add crc32_driver.c and main.c to the Nios II application project.
7. The testbench can be simulated with crc32.v and crc32_tb.v.

CRC convention:
CRC-32/ISO-HDLC (often called IEEE CRC-32):
width=32, poly=0x04C11DB7, reflected poly=0xEDB88320,
init=0xFFFFFFFF, refin=true, refout=true, xorout=0xFFFFFFFF.
For ASCII "123456789", expected result is 0xCBF43926.

Design note:
The Avalon peripheral accepts one DATA write per bus transaction. The core
updates its CRC register on the clock edge after the DATA write is decoded.
Normal sequential Avalon writes from the Nios II CPU preserve byte order.
This simple peripheral does not implement waitrequest, interrupts, or DMA.
