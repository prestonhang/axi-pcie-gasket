#!/bin/bash
# Compile and run the testbench in QuestaSim. Outputs (work/, transcript, vsim.wlf, gasket_tb.vcd) go in SIM/.
clear

cd "$(dirname "$0")/SIM" || exit 1
rm -rf work transcript vsim.wlf gasket_tb.vcd

vsim -c -do run.do
