/********************************
* axi_fsm_read.sv
* 
* Accept and latch the AXI read address.
* Request an MRd transmission from the PCIe module.
* Wait for confirmation that the MRd was transmitted.
* Wait for a matching PCIe completion.
* Capture the returned data and completion status.
* Return the data/status through AXI R.
* Hold the AXI response stable until RREADY is asserted.
    Contributors: Preston Hang
*********************************/
module axi_fsm_read (
    axi_if.slave bus,               // AXI signals
    arbiter_if.fsm tx,              // Arbiter handles traffic for R/W 
    pcie_if.RX pcie,                // PCIe packets returned
    input logic read_enable         // Stalling/Backpressure
);

import gasket_pkg::*;

typedef enum logic [1:0] {
    IDLE,       // Awaiting action
    TX_MRD,     // Transmit Memory Read
    WAIT_CPLD,  // Wait for Completion w/ Data
    DRIVE_DATA  // Drive Data back to AXI Manager
} READ_STATE;

READ_STATE current_state, next_state;

logic [DWORD_WIDTH-1:0]     araddr_latched;
logic [7:0]                 tag_latched;

logic [DWORD_WIDTH-1:0]     rdata;
axi_resp_t                  rresp;
tlp_packet_128b_u           rx_packet;

assign rx_packet = pcie.rx_data;

always_ff @(posedge bus.clk or negedge bus.rst_n) begin
    if (!bus.rst_n) begin
        current_state <= IDLE;
        araddr_latched <= '0;
        tag_latched <= 0;
        rdata <= '0;
        rresp <= AXI_OKAY;
    end
    else begin
        // Process handshake on clk cycle
        if (current_state == IDLE && bus.ARVALID && bus.ARREADY) begin
            // Handshake, create tag and store address
            araddr_latched <= bus.ARADDR;
            tag_latched <= 8'h01;
        end

        // Process handshake and check for correct packet
        else if (current_state == WAIT_CPLD && pcie.rx_valid && pcie.rx_ready && pcie.rx_last) begin                  
            // Confirm correct response - type and tag
            if (rx_packet.payload.dw0.tlp_type == TYPE_CPL && rx_packet.payload.dw2.cpl.tag == tag_latched) begin
                // Check response success or fail - status and format
                if (rx_packet.payload.dw1.cpl.status == 3'b000 && rx_packet.payload.dw0.fmt == FMT_3DW_DATA) begin            
                    rdata <= rx_packet.payload.dw3.raw_data;
                    rresp <= AXI_OKAY;
                end
                else begin
                    rdata <= 0;
                    rresp <= AXI_SLVERR;
                end
            end
        end

        current_state <= next_state;
    end
end

always_comb begin
    next_state = current_state;

    case (current_state)
        IDLE: begin
            if (bus.ARVALID && bus.ARREADY)
                next_state = TX_MRD;
        end

        TX_MRD: begin
            if (tx.done)
                next_state = WAIT_CPLD;
        end

        WAIT_CPLD: begin
            if (pcie.rx_valid && pcie.rx_ready && pcie.rx_last) begin
                if (rx_packet.payload.dw0.tlp_type == TYPE_CPL &&
                    rx_packet.payload.dw2.cpl.tag == tag_latched)
                    next_state = DRIVE_DATA;
            end
        end

        DRIVE_DATA: begin
            if (bus.RREADY)
                next_state = IDLE;
        end

        default:
            next_state = IDLE;
    endcase
end

always_comb begin
    tx.req = 0;
    tx.packet = '0;
    pcie.rx_ready = 0;

    bus.ARREADY = 0;
    bus.RVALID = 0;
    bus.RDATA = '0;
    bus.RRESP = AXI_OKAY;

    case (current_state)
        IDLE: begin
            bus.ARREADY = read_enable;
        end

        TX_MRD: begin
            tx.req = 1;

            // Packet Header
            tx.packet.payload.dw0.fmt = FMT_3DW_NO_DATA;
            tx.packet.payload.dw0.tlp_type = TYPE_MEM;
            tx.packet.payload.dw0.length = 10'd1;

            // Packet Request
            tx.packet.payload.dw1.mem_req.tag = tag_latched;
            tx.packet.payload.dw1.mem_req.first_dw_be = 4'hF;
            tx.packet.payload.dw1.mem_req.last_dw_be = 4'h0;

            // Packet Address
            tx.packet.payload.dw2.mem_req.address = araddr_latched[31:2];
        end

        WAIT_CPLD: begin
            pcie.rx_ready = 1;
        end

        DRIVE_DATA: begin
            bus.RDATA = rdata;
            bus.RRESP = rresp;
            bus.RVALID = 1;
        end

        default: begin
        end
    endcase
end

endmodule