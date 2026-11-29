# ModelSim/Questa GUI: do run_encoder_wave.do
if {![file isdirectory work]} {vlib work}
vlog -sv rle_encoder.v tb_rle_encoder.v
vsim -onfinish stop work.tb_rle_encoder
add wave -radix unsigned sim:/tb_rle_encoder/dut/*
run 20 us
wave zoom full
