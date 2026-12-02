/********************************
* axi_lite_subordinate.sv
*
* Read/Writes can occur simultaneously
*
* AXI4-Lite
*   Unable to perform burst transactions
*   No Out-Of-Order
Contributors: Preston Hang
*********************************/
module axi_lite_subordinate(
    axi_if.slave bus,
    pcie_if.TX pcie_tx,
    pcie_if.RX pcie_rx
);

    typedef enum logic [1:0] {
        IDLE,
        READ,
        WRITE
    } arbiter_state;

    arbiter_state current_state, next_state;

    logic read_enable;
    logic write_pending;
    logic write_collision;

    arbiter_if read_tx();
    arbiter_if write_tx();

    axi_fsm_read read(.bus(bus), .tx(read_tx), .pcie(pcie_rx), .*);
    axi_fsm_write write(.bus(bus), .tx(write_tx), .*);

    // Read backpressure
    assign write_collision = (bus.AWVALID && bus.AWREADY) ||
                             (bus.WVALID && bus.WREADY);

    assign read_enable = !write_pending && !write_collision;

    // PCIe handshake logic
    assign read_tx.done = (current_state == READ) &&
                          read_tx.req &&
                          pcie_tx.tx_ready;

    assign write_tx.done = (current_state == WRITE) &&
                           write_tx.req &&
                           pcie_tx.tx_ready;

    // State register
    always_ff @(posedge bus.clk or negedge bus.rst_n) begin
        if (!bus.rst_n)
            current_state <= IDLE;
        else
            current_state <= next_state;
    end

    // Next-state logic
    always_comb begin
        next_state = current_state;

        unique case (current_state)
            IDLE: begin
                if (read_tx.req)
                    next_state = READ;
                else if (write_tx.req)
                    next_state = WRITE;
            end

            READ: begin
                if (read_tx.done)
                    next_state = IDLE;
            end

            WRITE: begin
                if (write_tx.done)
                    next_state = IDLE;
            end

            default:
                next_state = IDLE;
        endcase
    end

    // Output logic
    always_comb begin
        pcie_tx.tx_valid = 0;
        pcie_tx.tx_data  = '0;
        pcie_tx.tx_last  = 0;

        unique case (current_state)
            READ: begin
                pcie_tx.tx_valid = read_tx.req;
                pcie_tx.tx_data  = read_tx.packet.tlp_packet;
                pcie_tx.tx_last  = 1;
            end

            WRITE: begin
                pcie_tx.tx_valid = write_tx.req;
                pcie_tx.tx_data  = write_tx.packet.tlp_packet;
                pcie_tx.tx_last  = 1;
            end

            default: begin
            end
        endcase
    end

endmodule