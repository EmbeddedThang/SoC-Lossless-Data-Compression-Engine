# ModelSim/Questa GUI: do run_decoder_wave.do
if {![file isdirectory work]} {vlib work}
vlog -sv rle_decoder.v tb_rle_decoder.v
vsim -onfinish stop work.tb_rle_decoder
add wave -radix unsigned sim:/tb_rle_decoder/dut/*
run 20 us
wave zoom full
