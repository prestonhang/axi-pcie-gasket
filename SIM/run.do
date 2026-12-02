vlog -lint ../RTL/shared/gasket_pkg.sv \
           ../RTL/shared/*_if.sv \
           ../RTL/submodules/*.sv \
           ../RTL/*.sv \
           gasket_tb.sv \
           gasket_tb_sva.sv

vsim -voptargs="+acc" work.gasket_tb

log -r /*

run -all
quit -f
