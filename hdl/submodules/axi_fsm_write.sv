module axi_fsm_write (
    axi_if.slave    bus,
    arbiter_if.fsm  tx,
    output logic    write_pending
);
    
import gasket_pkg::*;

typedef enum logic [1:0] {
    W_CAPTURE,      // latch both AW and W, since they can arrive separate
    W_SEND_MWR,
    W_DRIVE_BRESP
} WRITE_STATE;

WRITE_STATE current_state, next_state;

logic [DWORD_WIDTH-1:0]     awaddr_latched;
logic [DWORD_WIDTH-1:0]     wdata_latched;
logic [3:0]                 wstrb_latched;

logic                       aw_received;
logic                       w_received;

always_ff @(posedge bus.clk or negedge bus.rst_n) begin
    if (!bus.rst_n) begin
        current_state <= W_CAPTURE;
        awaddr_latched <= '0;
        wdata_latched <= '0;
        wstrb_latched <= '0;
        aw_received <= 0;
        w_received <= 0;
    end
    else begin
        // Process AW Handshake on Rising Edge
        if (current_state == W_CAPTURE && bus.AWVALID && bus.AWREADY) begin
            awaddr_latched <= bus.AWADDR;
            aw_received <= 1;
        end
        // Process W Handshake on Rising Edge
        if (current_state == W_CAPTURE && bus.WVALID && bus.WREADY) begin
            wdata_latched <= bus.WDATA;
            wstrb_latched <= bus.WSTRB;
            w_received <= 1;
        end
        // Process B Handshake on Rising Edge
        if (bus.BVALID && bus.BREADY) begin
            // Accept new Write
            aw_received <= 0;
            w_received <= 0;
        end
        current_state <= next_state;

    end
end

always_comb begin
    next_state = current_state;
    tx.req = 0;
    tx.packet = '0;
    write_pending = 0;

    bus.AWREADY = 0;
    bus.WREADY = 0;
    bus.BVALID = 0;
    bus.BRESP = AXI_OKAY;

    unique case (current_state)
        W_CAPTURE: begin
            // Fully capture a write, in possibility that a Read occurs in between AW and W
            
            // Capture if we are in the middle of a write transaction
            write_pending = aw_received || w_received;
            
            bus.AWREADY = !aw_received;
            bus.WREADY = !w_received;
            next_state = (aw_received && w_received) ? W_SEND_MWR : W_CAPTURE;
        end
        W_SEND_MWR: begin
            tx.req = 1;
            write_pending = 1;
            // Construct MWr TLP
            // Packet Header
            tx.packet.payload.dw0.fmt = FMT_3DW_DATA;
            tx.packet.payload.dw0.tlp_type = TYPE_MEM;
            tx.packet.payload.dw0.length = 10'd1;

            // Packet Request
            tx.packet.payload.dw1.mem_req.tag = 8'h00;
            tx.packet.payload.dw1.mem_req.first_dw_be = wstrb_latched;  // WSTRB determines the bytes to use in WDATA
            tx.packet.payload.dw1.mem_req.last_dw_be = 4'h0;

            // Packet address
            tx.packet.payload.dw2.mem_req.address = awaddr_latched[31:2];

            // Packet Data
            tx.packet.payload.dw3.raw_data = wdata_latched;

            next_state = (tx.done) ? W_DRIVE_BRESP : W_SEND_MWR;
        end
        W_DRIVE_BRESP: begin
            write_pending = 0;
            bus.BVALID = 1;
            bus.BRESP = AXI_OKAY;
            next_state = (bus.BREADY) ? W_CAPTURE : W_DRIVE_BRESP;
        end
        default:
            next_state = W_CAPTURE;
    endcase
end

endmodule