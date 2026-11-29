

vlog -lint ../hdl/shared/gasket_pkg.sv \
           ../hdl/shared/*_if.sv \
           ../hdl/submodules/*.sv \
           ../hdl/*.sv \
           ../test/*.sv \

vsim -voptargs="+acc" work.gasket_tb

log -r /*

run -all
quit -f