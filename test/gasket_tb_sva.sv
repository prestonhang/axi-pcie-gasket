

module gasket_tb_sva (
    input logic clk,
    input logic rst_n,
    axi_if bus,
    pcie_if pcie
);
import gasket_pkg::*;

// there are 1024 32-bit memory locations to address - assertions, but for FPV could be assume. depends on the spec
    as_read_addr_size: assert property (@(posedge clk) disable iff (!rst_n)
        bus.ARVALID |-> bus.ARADDR < SRAM_DEPTH * byte_offset);
    as_wr_addr_size: assert property (@(posedge clk) disable iff (!rst_n)
        bus.AWVALID |-> bus.AWADDR < SRAM_DEPTH * byte_offset);

// parallel reads and writes are allowed - cover (we want to see it at least once)
    c_parallel_r_w: cover property(@(posedge clk) disable iff(!rst_n) ($rose(bus.ARVALID && bus.RREADY)) && ($rose(bus.AWVALID && bus.WVALID && bus.RREADY))); 

// on a valid read, we see the ack within [4:$] cycles (safety)
    a_valid_rd_data_arrival: assert property(@(posedge clk) disable iff(!rst_n)
        $rose(bus.ARVALID) |-> bus.ARVALID s_until_with $rose(bus.ARREADY)
    );

// on a valid read handshake, we will see the signals drive low on the next clk cycle
    a_valid_rd_ack_arrival: assert property(@(posedge clk) disable iff(!rst_n)
        $rose(bus.ARVALID && bus.ARREADY) |=> $fell(bus.ARVALID && bus.ARREADY)
    );

    // assert property(@(posedge clk) disable iff(!rst_n) bus.ARVALID == 1'b1)
    //     else $error("ERROR: bus.ARVALID != 1");


// on an invalid read, we do will not see an ACK before another valid read (liveness - could've worded this so that )
    /*
    a_invalid_rd_no_ack: assert property(@(posedge clk) disable iff(!rst_n)
        !bus.ARVALID && $rose(bus.ARREADY) |=> (bus.RDATA == '0) && (bus.RVALID == 0)
    );
    */

// on a valid write we see data valid, and address valid, then we will see an ACK within [4:$] cycles


// VALID signals may be raised for however many cycles


// Both Write Address and Write Data handshakes can occur independently or simultaneously and no order is enforced, only that both must occur to complete the transaction.
    // sequence: write_valid |=> [0:$] write_ready
    // sequence: data_valid |=> [0:$] data_ready

endmodule: gasket_tb_sva

module sva_binds;
    bind gasket_tb gasket_tb_sva u_sva (.bus(axi_bus), .pcie(pcie_bus), .*);
endmodule: sva_binds
