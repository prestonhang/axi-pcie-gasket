

module gasket_tb_sva (
    input logic clk,
    input logic rst_n,
    axi_if bus,
    pcie_if pcie
);
import gasket_pkg::*;

// there are 1024 32-bit memory locations to address - assertions, but for FPV could be assume. depends on the spec
    as_read_addr_size: assert property (@(posedge clk) disable iff (!rst_n)
        bus.ARVALID |-> bus.ARADDR < SRAM_DEPTH * byte_offset)
        else 
            $error("ARADDR outside of appropriate range: ARADDR=%h > %h", bus.ARADDR, SRAM_DEPTH*byte_offset);
    as_wr_addr_size: assert property (@(posedge clk) disable iff (!rst_n)
        bus.AWVALID |-> bus.AWADDR < SRAM_DEPTH * byte_offset)
    else 
        $error("AWADDR outside of appropriate range: AWADDR=%h > %h", bus.AWADDR, SRAM_DEPTH*byte_offset);

// handshake: READY already high when VALID rises
    c_ready_first: cover property (@(posedge clk) disable iff (!rst_n)
        (bus.ARREADY && !bus.ARVALID) ##1 (bus.ARVALID && bus.ARREADY));
    
// handshake: VALID waits for READY
    c_valid_first: cover property (@(posedge clk) disable iff (!rst_n)
        (bus.ARVALID && !bus.ARREADY) ##1 (bus.ARVALID && bus.ARREADY));
    
// handshake: both rise in the same cycle
    c_same_cycle: cover property (@(posedge clk) disable iff (!rst_n)
        (!bus.ARVALID && !bus.ARREADY) ##1 (bus.ARVALID && bus.ARREADY));

// if ARVALID rises, it is held until ARVALID and ARREADY handshake 
    a_arvalid_held_until_hs: assert property(@(posedge clk) disable iff(!rst_n)
        $rose(bus.ARVALID) |-> (bus.ARVALID s_until_with (bus.ARVALID && bus.ARREADY)))
    else
        $error("Assertion \"a_valid_rd_data_arrival\" failed. ARVALID:%d, ARREADY:%d", bus.ARVALID, bus.ARREADY);

// DUT: single outstanding read, so ARREADY must drop after accepting a request
    a_arready_drops_after_hs: assert property (@(posedge clk) disable iff (!rst_n)
        (bus.ARVALID && bus.ARREADY) |=> !bus.ARREADY)
    else
        $error("ARREADY stayed high after AR handshake");
    
// TB self-check: master deasserts ARVALID after the handshake
    a_tb_arvalid_drops_after_hs: assert property (@(posedge clk) disable iff (!rst_n)
        (bus.ARVALID && bus.ARREADY) |=> !bus.ARVALID)
    else
        $error("TB left ARVALID high after AR handshake");

// VALID held until handshake, with stable payload, on all five channels.

// BVALID only after both AW and W handshakes, and strictly after, not in the same cycle.

// RVALID only after the AR handshake. This is the outstanding-read check.

// Exactly one response per transaction. No extra B or R responses, which the counter approach also catches.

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
