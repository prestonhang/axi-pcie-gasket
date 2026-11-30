`timescale 1ns/1ps
import gasket_pkg::*;

module gasket_tb;

	parameter CLK_PERIOD = 10; // 10ns period clk
	
	logic clk = 0;
    logic rst_n = 1;


// clock instantiation
	always #(CLK_PERIOD/2) clk = ~clk;

// interface instantiation
	pcie_if pcie_bus(clk, rst_n);
	axi_if 	axi_bus(clk, rst_n);

// DUT instantiation
	top DUT(
		.clk(clk), 
		.rst_n(rst_n),
		.axi_slv(axi_bus)
	);

// reset sequence, consumes 3 clock cycles (3*CLK_PERIOD)
	task automatic rst_sequence();
		#CLK_PERIOD rst_n = 0; // rst_n is initialized to '1', so drive it to '0' after 1 CLK_PERIOD
		#CLK_PERIOD rst_n = 1; // always return rst_n to '1' for future reset sequences
		axi_drive_idle();
		#CLK_PERIOD; // extra clock cycle for buffer
	endtask: rst_sequence

/*
	AXI READ TASKS
*/
	task automatic axi_drive_idle();
		axi_bus.ARADDR <= '0;  axi_bus.ARPROT <= '0;  axi_bus.ARCACHE <= '0;
		axi_bus.ARVALID <= 1'b0;  axi_bus.RREADY <= 1'b0;

		axi_bus.AWADDR <= '0;  axi_bus.AWPROT <= '0;  axi_bus.AWCACHE <= '0;
		axi_bus.AWVALID <= 1'b0;

		axi_bus.WDATA <= '0;   axi_bus.WSTRB <= '0;   axi_bus.WVALID <= 1'b0;
		axi_bus.BREADY <= 1'b0;
	endtask: axi_drive_idle

	/* axi_read_req()
	Drives AR channel and RREADY. valid/ready default to 1; override for corner-case tests.
	*/
	task automatic axi_read_req(
		input addr_t       read_addr,
		input bit          valid = 1,
		input bit          ready = 1,
		input logic [2:0]  prot  = 3'b000
	);
		@(posedge clk);
		axi_bus.ARADDR  <= read_addr;
		axi_bus.ARPROT  <= prot;
		axi_bus.ARCACHE <= '0;
		axi_bus.ARVALID <= valid;
		axi_bus.RREADY  <= ready;
	endtask: axi_read_req

	/* axi_read_ack()
	Waits for the AR handshake (ARVALID && ARREADY). Drops ARVALID/ARADDR on
	handshake or timeout. Set expect_hs = 0 when the request was driven with valid = 0.
	*/
	task automatic axi_read_ack(
		output bit timed_out,
		input  bit expect_hs       = 1,
		input  int timeout_cycles  = 100
	);
		timed_out = 0;
		if (expect_hs) begin
			fork begin                                    // isolates disable fork
				fork
					@(posedge clk iff (axi_bus.ARVALID && axi_bus.ARREADY));
					begin
						repeat (timeout_cycles) @(posedge clk);
						timed_out = 1;
						$error("[%0t] AXI4-Lite AR handshake timeout (%0d cycles)", $time, timeout_cycles);
					end
				join_any
				disable fork;
			end join
		end
		axi_bus.ARVALID <= 1'b0;
		axi_bus.ARADDR  <= '0;
	endtask: axi_read_ack


	/* axi_read_data()
	Waits for the R handshake (RVALID && RREADY) and captures RDATA/RRESP.
	Drops RREADY on handshake or timeout. Outputs default to X on timeout.
	*/
	task automatic axi_read_data(
		output logic [1:0] rresp,
		output data_t      read_data,
		output bit         timed_out,
		input  int         timeout_cycles = 10
	);
	// default assignments
		rresp     = 2'bxx;
		read_data = 'x;
		timed_out = 0;

		fork begin
			fork
				begin
					@(posedge clk iff (axi_bus.RVALID && axi_bus.RREADY));
					read_data = axi_bus.RDATA;
					rresp     = axi_bus.RRESP;
				end
				begin
					repeat (timeout_cycles) @(posedge clk);
					timed_out = 1;
					$error("[%0t] AXI4-Lite R handshake timeout (%0d cycles)", $time, timeout_cycles);
				end
			join_any
			disable fork;
		end join

		axi_bus.RREADY <= 1'b0;
	endtask: axi_read_data

task automatic axi_read(
	input  addr_t      addr,
	output data_t      data,
	output logic [1:0] resp,
	output bit         timed_out,
	input  int         timeout_cycles = 10
);
	bit read_addr_timeout, read_data_timeout;
	data = 'x;  resp = 2'bxx;  timed_out = 0;

	axi_read_req(addr);                                  // drive ARADDR/ARVALID/RREADY
	axi_read_ack(read_addr_timeout, 1, timeout_cycles);              // AR handshake
	if (read_addr_timeout) begin // if timeout on read req handshake
		timed_out = 1;
		axi_drive_idle();
		return;
	end

	axi_read_data(resp, data, read_data_timeout, timeout_cycles);     // R handshake, captures data/resp
	timed_out = read_data_timeout;
endtask: axi_read


/* AXI WRITE TASKS */

	/* axi_write_req()
	Drives AW, W, and BREADY together. valid/ready flags default to 1 for
	normal operation; override for corner-case tests.
	*/
	task automatic axi_write_req(
		input addr_t                          addr,
		input data_t                          data,
		input bit                             addr_valid = 1,
		input bit                             data_valid = 1,
		input bit                             resp_ready = 1,
		input logic [DWORD_WIDTH/8-1:0]       strb       = '1, // all 4 bytes are written by default
		input logic [2:0]                     prot       = 3'b000 // protection; '0 is unprotected
	);
		@(posedge clk);
		axi_bus.AWADDR  <= addr;
		axi_bus.AWPROT  <= prot;
		axi_bus.AWCACHE <= '0;
		axi_bus.AWVALID <= addr_valid;

		axi_bus.WDATA   <= data;
		axi_bus.WSTRB   <= strb;
		axi_bus.WVALID  <= data_valid;

		axi_bus.BREADY  <= resp_ready;
	endtask: axi_write_req

	/* axi_write_ack()
	Waits for the AW and W handshakes concurrently. Each channel's VALID drops
	right after its own handshake. On timeout, everything is dropped.
	expect_aw / expect_w = 0 skips that channel (use when it was driven with valid = 0).
	*/
	task automatic axi_write_ack(
		output bit timed_out,
		input  bit expect_aw       = 1,
		input  bit expect_w        = 1,
		input  int timeout_cycles  = 10
	);
		timed_out = 0;

		fork begin                                         // isolates disable fork
			fork
				begin : aw_w_handshakes
					fork
						begin : aw_hs
							if (expect_aw) begin
								@(posedge clk iff (axi_bus.AWVALID && axi_bus.AWREADY));
								axi_bus.AWVALID <= 1'b0;
								axi_bus.AWADDR  <= '0;
							end
						end
						begin : w_hs
							if (expect_w) begin
								@(posedge clk iff (axi_bus.WVALID && axi_bus.WREADY));
								axi_bus.WVALID <= 1'b0;
								axi_bus.WDATA  <= '0;
								axi_bus.WSTRB  <= '0;
							end
						end
					join
				end
				begin : watchdog
					repeat (timeout_cycles) @(posedge clk);
					timed_out = 1;
					$error("[%0t] AXI4-Lite AW/W handshake timeout (%0d cycles)", $time, timeout_cycles);
				end
			join_any
			disable fork;
		end join

		// clean up regardless of outcome (covers timeout and skipped channels)
		axi_bus.AWVALID <= 1'b0;
		axi_bus.AWADDR  <= '0;
		axi_bus.WVALID  <= 1'b0;
		axi_bus.WDATA   <= '0;
		axi_bus.WSTRB   <= '0;
	endtask: axi_write_ack

	/* axi_write_resp()   (was axi_write_ready_ack)
	Waits for the B handshake (BVALID && BREADY) and captures BRESP.
	Drops BREADY on handshake or timeout. bresp defaults to X on timeout.
	*/
	task automatic axi_write_resp(
		output logic [1:0] bresp,
		output bit         timed_out,
		input  int         timeout_cycles = 10
	);
		bresp     = 2'bxx;
		timed_out = 0;

		fork begin
			fork
				begin
					@(posedge clk iff (axi_bus.BVALID && axi_bus.BREADY));
					bresp = axi_bus.BRESP;
				end
				begin
					repeat (timeout_cycles) @(posedge clk);
					timed_out = 1;
					$error("[%0t] AXI4-Lite B handshake timeout (%0d cycles)", $time, timeout_cycles);
				end
			join_any
			disable fork;
		end join

		axi_bus.BREADY <= 1'b0;
	endtask: axi_write_resp


task automatic axi_write(
	input  addr_t      addr,
	input  data_t      data,
	output logic [1:0] resp,
	output bit         timed_out,
	input  int         timeout_cycles = 10
);
	bit aw_w_to, b_to;
	resp = 2'bxx;  timed_out = 0;

	axi_write_req(addr, data);                           // drive AW, W, BREADY together
	axi_write_ack(aw_w_to, 1, 1, timeout_cycles);        // AW and W handshakes (concurrent inside)
	if (aw_w_to) begin
		timed_out = 1;
		axi_drive_idle();
		return;
	end

	axi_write_resp(resp, b_to, timeout_cycles);          // B handshake
	timed_out = b_to;
endtask: axi_write

// valid writes of the provided data value to all addresses
task automatic scenario_1(
	input data_t wr_data
);
	logic [1:0] axi_response;
	logic timed_out;
	axi_resp_t resp_e;

	for(int i = 0; i < 1024; i++) begin // can replace 1024 with a parameter if it gets defined in the package
		axi_write(.addr(addr_t'(i)), .data(wr_data),
					.resp(axi_response), .timed_out(timed_out)); // write to subordinate module, takes multiple cycles
		if (timed_out) begin
			$error("write timed out");
			// can easily add error counter incrementer here
		end
		else if (axi_resp_t'(axi_response) != AXI_OKAY) begin
			resp_e = axi_resp_t'(axi_response);
			$error("write returned %s", resp_e.name());
			// error_counter++?
		end
	end
endtask: scenario_1

// valid reads from all addresses
task automatic scenario_2(
	output data_t rd_data,
	output logic [1:0] axi_response
);
	logic timed_out;
	axi_resp_t resp_e;

	for(int i = 0; i < 1024; i++) begin // can replace 1024 with a parameter if it gets defined in the package
		axi_read(.addr(addr_t'(i)), .data(rd_data),
					.resp(axi_response), .timed_out(timed_out)); // write to subordinate module, takes multiple cycles
		if (timed_out) begin
			$error("write timed out");
			// can easily add error counter incrementer here
		end
		else if (axi_resp_t'(axi_response) != AXI_OKAY) begin
			resp_e = axi_resp_t'(axi_response);
			$error("read returned %s", resp_e.name());
			// error_counter++?
		end
	end



endtask: scenario_2


// draft test scenarios:
/*
	1. valid writes to all addresses
	2. valid reads of all addresses
	
	3. overwrite initial writes
		- tests write after read
	4. re-read new addresses
		- tests read after write 
	5. invalid writes to all addresses
		- tests handshake
	6. valid reads from all addresses
		- tests handshake
	7. invalid reads from all addresses
		- caps off previous test cases
	8. valid writes to all addresses
	9. valid writes to all addresses
	10. valid reads from all addresses
	11. random stimulus
*/

// testbench stimulus	
	initial begin
		rst_sequence(); // consumes 3 clock cycles
		
		// valid writes to all addresses
		scenario_1('1);

		$finish;
	end
	
// variable dump
	initial begin
		$dumpfile("gasket_tb.vcd");
		$dumpvars(0);
	end

endmodule: gasket_tb
