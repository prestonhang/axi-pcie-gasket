# axi4-lite
Final Project for ECE 571: Intro To SystemVerilog

This is a AXI - PCIE - SRAM adapter.

# Team
- Gally Huang
- Nathan Habtemariam
- Tyler Henderson
- Preston Hang
# Layout
- `RTL/` - design: `top.sv`, the AXI4-Lite subordinate, the PCIe SRAM endpoint, the SRAM, and the shared package and interfaces
- `SIM/` - testbench (`gasket_tb.sv`, `gasket_tb_sva.sv`), `run.do`, and the simulation outputs (transcript, waveforms)
- `docs/` - diagrams and reference material
- `run_sim.sh` - runs the simulation in QuestaSim: `./run_sim.sh`
