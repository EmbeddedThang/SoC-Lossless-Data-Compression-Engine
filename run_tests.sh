#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build results
for top in tb_rle_encoder tb_rle_decoder tb_rle_roundtrip; do
    iverilog -g2012 -Wall -s "$top" -o "build/$top.vvp" rle_encoder.v rle_decoder.v "$top.v"
    (cd results && vvp "../build/$top.vvp" > "$top.log")
    cat "results/$top.log"
done
