

module gasket_tb_sva (
    input logic clk,
    input logic rst_n,
    axi_if bus,
    pcie_if pcie
);

// there are 1024 32-bit memory locations to address - assume
    as_read_addr_size: assume property(@(posedge clk) disable iff(~rst_n) bus.ARADDR < 1024);
    as_wr_addr_size: assume property(@(posedge clk) disable iff(~rst_n) bus.AWADDR < 1024);

// parallel reads and writes are allowed - cover (we want to see it at least once)
    c_parallel_r_w: cover property(@(posedge clk) disable iff(~rst_n) ($rose(bus.ARVALID && bus.RREADY)) && ($rose(bus.AWVALID && bus.WVALID && bus.RREADY))); 

// on a valid read, we see the data within [4:$] cycles (safety)
    a_valid_rd_data_arrival: assert property(@(posedge clk) disable iff(~rst_n)
        $rose(bus.ARVALID) |=> bus.ARVALID s_until_with $rose(bus.ARREADY)
    );

// on a valid read, we see the ACK within [0:$] cycles (safety)
    a_valid_rd_ack_arrival: assert property(@(posedge clk) disable iff(~rst_n)
        $rose(bus.ARVALID && bus.ARREADY) |=> $fell(bus.ARVALID && bus.ARREADY)
    );

// on an invalid read, we do will not see an ACK before another valid read (liveness - could've worded this so that )
    a_invalid_rd_no_ack: assert property(@(posedge clk) disable iff(~rst_n)
        ~bus.ARVALID && $rose(bus.ARREADY) |=> (bus.RDATA == '0) && (bus.RVALID == 0)
    );
// on a valid write we see data valid, and address valid, then we will see an ACK within [4:$] cycles

// VALID signals may be raised for however many cycles

// Both Write Address and Write Data handshakes can occur independently or simultaneously and no order is enforced, only that both must occur to complete the transaction.
    // sequence: write_valid |=> [0:$] write_ready
    // sequence: data_valid |=> [0:$] data_ready

endmodule: gasket_tb_sva

bind gasket_tb gasket_tb_sva u_sva (.bus(axi_bus), .pcie(pcie_bus), .*);

