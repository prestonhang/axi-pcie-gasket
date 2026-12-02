/*
Contributor: Tyler Henderson
*/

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

// VALID held until handshake, with stable payload, on all five channels. You only have ARVALID, and no payload stability. Payload means ARADDR/ARPROT, AWADDR/AWPROT, WDATA/WSTRB, RDATA/RRESP and BRESP.

// BVALID only after both AW and W handshakes, and strictly after, not in the same cycle.
    int aw_cnt, w_cnt;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin aw_cnt <= 0; w_cnt <= 0; end
        else begin
            aw_cnt <= aw_cnt + (bus.AWVALID && bus.AWREADY) - (bus.BVALID && bus.BREADY);
            w_cnt  <= w_cnt  + (bus.WVALID  && bus.WREADY)  - (bus.BVALID && bus.BREADY);
        end
    end
    
    a_bvalid_after_aw_w_hs: assert property (@(posedge clk) disable iff (!rst_n)
        bus.BVALID |-> (aw_cnt > 0 && w_cnt > 0))
    else $error("BVALID without both AW and W handshakes (aw=%0d w=%0d)", aw_cnt, w_cnt);

// RVALID only after the AR handshake.
    int rd_outstanding;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) rd_outstanding <= 0;
        else        rd_outstanding <= rd_outstanding
                                    + (bus.ARVALID && bus.ARREADY)
                                    - (bus.RVALID  && bus.RREADY);
    end

    a_no_rvalid_without_req: assert property (@(posedge clk) disable iff (!rst_n)
        bus.RVALID |-> (rd_outstanding > 0));

// Exactly one response per transaction. No extra B or R responses, which the counter approach also catches.

// No EXOKAY. BRESP and RRESP must never be 2'b01 in AXI4-Lite.

// Reset behavior. During reset, the master's VALIDs and the slave's BVALID/RVALID must be low. Your current assertions all use disable iff (!rst_n), so reset behavior is entirely unchecked right now.
    //a_reset_m_read_valid: assert property(@(posedge clk) );

// No X/Z. The control signals (VALIDs and READYs) after reset, and payload and response whenever their VALID is high.
    a_no_x_values: assert property(@(posedge clk) disable iff(!rst_n) 
        rst_n == 0 |=> (!$isunknown(bus.ARADDR) && !$isunknown(bus.ARVALID) && !$isunknown(bus.ARREADY) && !$isunknown(bus.RDATA) && !$isunknown(bus.RRESP) && !$isunknown(bus.RVALID) && !$isunknown(bus.RREADY) && !$isunknown(bus.AWADDR) && !$isunknown(bus.AWVALID) && !$isunknown(bus.AWREADY) && !$isunknown(bus.WDATA) && !$isunknown(bus.WREADY) && !$isunknown(bus.WVALID) && !$isunknown(bus.BRESP) && !$isunknown(bus.BVALID) && !$isunknown(bus.BREADY))
    );


endmodule: gasket_tb_sva
