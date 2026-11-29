# Run from the RLE repository directory: do run_all.do
onerror {quit -code 1 -force}
if {![file isdirectory work]} {vlib work}
vmap work work
vlog -sv rle_encoder.v rle_decoder.v tb_rle_encoder.v tb_rle_decoder.v tb_rle_roundtrip.v
file mkdir results
foreach top {tb_rle_encoder tb_rle_decoder tb_rle_roundtrip} {
    vsim -onfinish stop work.$top
    run -all
    quit -sim
}
