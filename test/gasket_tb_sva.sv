

/*
module gasket_tb_sva (
    input logic clk, rst_n,giv
    input axi_bus bus, 
    input pcie_bus pcie
);

// there are 1024 32-bit memory locations to address - assume
    as_read_addr_size: assume property(@(posedge clk) disable iff(~rst_n) ARADDR < 1024);
    as_wr_addr_size: assume property(@(posedge clk) disable iff(~rst_n) AWADDR < 1024);

// parallel reads and writes are allowed - cover (we want to see it at least once)

// on a valid read, we see the data within [4:$] cycles (safety)

// on a valid read, we see the ACK within [4:$] cycles (safety)

// on an invalid read, we do will not see an ACK before another valid read (liveness - could've worded this so that )

// on a valid write we see data valid, and address valid, then we will see an ACK within [4:$] cycles

// VALID signals may be raised for however many cycles

// Both Write Address and Write Data handshakes can occur independently or simultaneously and no order is enforced, only that both must occur to complete the transaction.
    // sequence: write_valid |=> [0:$] write_ready
    // sequence: data_valid |=> [0:$] data_ready

endmodule: gasket_tb_sva4

bind gasket_tb gasket_tb_sva u_sva (.*, .axi_bus(bus), .axi_bus(axi_bus));
*/
