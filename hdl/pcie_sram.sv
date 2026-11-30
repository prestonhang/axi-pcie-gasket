/*
PCIe-to-SRAM endpoint (completer)

Receives request TLPs from the gasket, carries them out on the SRAM,
and returns completion TLPs for reads.

Contributors: Gally Huang
*/

import gasket_pkg::*;

module pcie_sram ( 
    input logic clk, rst_n,

    // connection to AXI-PCIE read engine
    pcie_if.SRAM_EP pcie_sramEP_if

);
    
    localparam DEPTH  = 1024;
    localparam DATA_W = DWORD_WIDTH;
    localparam ADDR_W = $clog2(DEPTH);

    tlp_packet_dw0_t  pcie_packet_dw0;
    tlp_packet_dw1_u  pcie_packet_dw1;
    tlp_packet_dw2_u  pcie_packet_dw2;
    tlp_packet_DW3    pcie_packet_dw3;
    
    tlp_payload_t full_pcie_packet_tx;
    tlp_payload_t full_pcie_packet_rx;



    logic                     rnw;
    logic [DWORD_WIDTH - 1:0] sram_wdata, sram_rdata;
    logic [3:0]               sram_we;
    logic                     sram_en;
    logic [ADDR_W - 1:0]      sram_addr;

    logic [3:0]               first_be;

    logic [15:0]              saved_req_id;
    logic [7:0]               saved_tag;
    logic [3:0]               saved_first_be;
    logic [6:0]               saved_lower_addr;
    logic                     saved_in_bar0;
    logic [DWORD_WIDTH - 1:0] saved_rd_data;

    logic                     in_bar0;



    assign in_bar0 = (full_pcie_packet_tx.dw2.mem_req.address[29 : 2 + ADDR_W] == BAR0_BASE[31 : 2 + ADDR_W]);

    sram #(
        .DEPTH(DEPTH),
        .DATA_W(DATA_W)
    ) I_sram(
        .clk(clk),
        .rst_n(rst_n),
        .en(sram_en),
        .we(sram_we),
        .addr(sram_addr),
        .wdata(sram_wdata),
        .rdata(sram_rdata)
    );

    pcie_sram_state_t curr_state, next_state;

    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            curr_state <= IDLE;
        end
        else begin
            curr_state <= next_state;
        end
    end

    assign first_be = full_pcie_packet_tx.dw1.mem_req.first_dw_be;

    // transmit data FROM upstream TO sram
    assign full_pcie_packet_tx = pcie_sramEP_if.tx_data;
    always_comb begin


        // receive data TO upstream FROM sram
        pcie_sramEP_if.rx_data  = full_pcie_packet_rx;

        pcie_sramEP_if.rx_valid = 1'b0;
        pcie_sramEP_if.rx_last  = 1'b0;

        pcie_sramEP_if.tx_ready = 1'b0;
        sram_en                 = 1'b0;
        sram_we                 = 1'b0;
        sram_addr               = '0;

        next_state = curr_state;

        unique case(curr_state)
            IDLE: begin
                pcie_sramEP_if.tx_ready = 1'b1;
                // rx valid stays 0
                // rx last stays 0

                // only set the write enable for writes.
                sram_we = !rnw ? first_be : 4'b0;
                
                if(pcie_sramEP_if.tx_valid) begin
                    sram_en   = in_bar0 && 
                                (rnw || (!rnw && |(first_be)));
                    sram_addr = full_pcie_packet_tx.dw2.mem_req.address[(2 + ADDR_W) - 1:2];


                // PCIE WRITES are POSTED.
                    if(rnw)
                        next_state = REQ_WAIT;
                end
            end

            REQ_WAIT: begin
                // just a filler state to fill in the sram
                next_state = SEND;

            end

            SEND: begin
                // tx_ready is 0
                pcie_sramEP_if.rx_valid = 1'b1;
                pcie_sramEP_if.rx_last  = 1'b1; // for now -- TODO if we add more data payloads
                
                // once master recieves data
                if(pcie_sramEP_if.rx_ready) begin
                    next_state = IDLE;
                end

            end
            default: begin
                next_state = IDLE;
            end

        endcase
    end


    always_comb begin : decoding
    
        unique case(full_pcie_packet_tx.dw0.fmt)
            // reads
            FMT_3DW_NO_DATA,FMT_4DW_NO_DATA:
                rnw = 1'b1;

            // writes
            FMT_3DW_DATA, FMT_4DW_DATA:
                rnw = 1'b0;

            default:
                rnw = 1'b0;
        endcase 

        sram_wdata = full_pcie_packet_tx.dw3;

    end
    
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            saved_req_id     <= '0;
            saved_tag        <= '0;
            saved_first_be   <= '0;
            saved_lower_addr <= '0;
            saved_in_bar0    <= 1'b0;
            saved_rd_data    <= '0;
        end 
        else begin

            if (curr_state == IDLE && pcie_sramEP_if.tx_valid && pcie_sramEP_if.tx_ready && rnw) begin
                saved_req_id     <= {full_pcie_packet_tx.dw1.mem_req.req_bus,
                                     full_pcie_packet_tx.dw1.mem_req.req_dev,
                                     full_pcie_packet_tx.dw1.mem_req.req_func};
                saved_tag        <= full_pcie_packet_tx.dw1.mem_req.tag;
                saved_first_be   <= first_be;
                saved_lower_addr <= {full_pcie_packet_tx.dw2.mem_req.address[6:2], 2'b00};
                saved_in_bar0    <= in_bar0;
            end

            if (curr_state == REQ_WAIT) begin
                saved_rd_data <= sram_rdata;
            end
        end
    end

    always_comb begin : cpl_builder

        full_pcie_packet_rx = '{default:0};

        full_pcie_packet_rx.dw0.fmt        = saved_in_bar0 ? FMT_3DW_DATA : FMT_3DW_NO_DATA;
        full_pcie_packet_rx.dw0.tlp_type   = TYPE_CPL;
        full_pcie_packet_rx.dw0.length     = saved_in_bar0 ? 10'd1 : 10'd0;

        {full_pcie_packet_rx.dw1.cpl.cpl_bus,
        full_pcie_packet_rx.dw1.cpl.cpl_dev,
        full_pcie_packet_rx.dw1.cpl.cpl_func} = COMPLETER_ID;
        full_pcie_packet_rx.dw1.cpl.status     = saved_in_bar0 ? CPL_SC : CPL_UR;
        full_pcie_packet_rx.dw1.cpl.bcm        = 1'b0;
        full_pcie_packet_rx.dw1.cpl.byte_count = saved_in_bar0 ? 12'd4 : 12'd0;

        full_pcie_packet_rx.dw2.cpl.req_id     = saved_req_id;
        full_pcie_packet_rx.dw2.cpl.tag        = saved_tag;
        full_pcie_packet_rx.dw2.cpl.lower_addr = saved_in_bar0 ? saved_lower_addr : 7'd0;

        full_pcie_packet_rx.dw3.raw_data       = saved_in_bar0 ? saved_rd_data : '0;
        
    end

endmodule
