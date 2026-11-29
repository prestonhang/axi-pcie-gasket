/********************************
* axi_lite_subordinate.sv
*
* Read/Writes can occur simultaneously

* AXI4-Lite
*   Unable to perform burst transactions
*   No Out-Of-Order
*********************************/
module axi_lite_subordinate(
    axi_if.slave bus,   // Input
    pcie_if.TX pcie_tx,     // Output
    pcie_if.RX pcie_rx     // Output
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

    assign write_collision = (bus.AWVALID && bus.AWREADY) || (bus.WVALID && bus.WREADY);
    assign read_enable = (!write_pending && !write_collision);

    always_ff @(posedge bus.clk or negedge bus.rst_n) begin
        if (!bus.rst_n) begin
            current_state <= IDLE;
        end
        else begin
            current_state <= next_state;
        end
    end

    always_comb begin
        next_state = current_state;
        pcie_tx.tx_valid = 0;
        pcie_tx.tx_data = '0;
        pcie_tx.tx_last = 0;

        read_tx.done = 0;
        write_tx.done = 0;

        unique case (current_state)
            IDLE: begin
                if (read_tx.req)        next_state = READ;
                else if (write_tx.req)  next_state = WRITE;
                else                    next_state = IDLE;
            end
            READ: begin
                pcie_tx.tx_valid    = read_tx.req;
                pcie_tx.tx_data     = read_tx.packet.tlp_packet;
                pcie_tx.tx_last     = 1;
                read_tx.done        = pcie_tx.tx_valid && pcie_tx.tx_ready;

                next_state = (read_tx.done) ? IDLE : READ;
            end
            WRITE: begin
                pcie_tx.tx_valid    = write_tx.req;
                pcie_tx.tx_data     = write_tx.packet.tlp_packet;
                pcie_tx.tx_last     = 1;
                write_tx.done       = pcie_tx.tx_valid && pcie_tx.tx_ready;

                next_state = (write_tx.done) ? IDLE : WRITE;
            end
        default:
            next_state = IDLE;
        endcase

    end


endmodule