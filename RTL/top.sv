/* 
Portland State University ECE 571 FA26
Top level module for final project 
Contributors: Gally Huang
*/

import gasket_pkg::*;

module top (
    input logic clk,
    input logic rst_n,
    axi_if.slave axi_slv
);

pcie_if pcie_if(
    .clk(clk),
    .rst_n(rst_n)
);

axi_lite_subordinate I_axi_pcie(
    .bus(axi_slv),
    .pcie_tx(pcie_if),
    .pcie_rx(pcie_if)
);

pcie_sram I_pcie_sram(
    .clk(clk), .rst_n(rst_n),
    .pcie_sramEP_if(pcie_if)
);


endmodule: top