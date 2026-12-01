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
	input  bit         addr_valid     = 1,
	input  bit         rready         = 1,
	input  int         timeout_cycles = 100
);
	bit ar_to, r_to;
	bit expect_r;

	data      = 'x;
	resp      = 2'bxx;
	timed_out = 0;
	expect_r  = addr_valid && rready;

	axi_read_req(addr, addr_valid, rready);
	axi_read_ack(ar_to, addr_valid, timeout_cycles);
	if (ar_to) begin
		timed_out = 1;
		axi_drive_idle();
		return;
	end

	if (expect_r) begin
		axi_read_data(resp, data, r_to, timeout_cycles);
		timed_out = r_to;
	end
	else begin
		axi_bus.RREADY <= 1'b0;
	end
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
	input  bit         addr_valid     = 1,
	input  bit         data_valid     = 1,
	input  bit         resp_ready     = 1,
	input  int         timeout_cycles = 100
);
	bit aw_w_to, b_to;
	bit expect_b;

	resp      = 2'bxx;
	timed_out = 0;
	expect_b  = addr_valid && data_valid && resp_ready;

	axi_write_req(addr, data, addr_valid, data_valid, resp_ready);
	axi_write_ack(aw_w_to, addr_valid, data_valid, timeout_cycles);
	if (aw_w_to) begin
		timed_out = 1;
		axi_drive_idle();
		return;
	end

	if (expect_b) begin
		axi_write_resp(resp, b_to, timeout_cycles);
		timed_out = b_to;
	end
	else begin
		axi_bus.BREADY <= 1'b0;   // no B phase; don't leave BREADY hanging
	end
endtask: axi_write

localparam byte_offset = 4;
// valid writes of the provided data value to all addresses
task automatic scenario_1(
	input  data_t wr_data,
	output int    num_errors
);
	logic [1:0] axi_response;
	bit         timed_out;
	axi_resp_t  resp_e;
	addr_t      addr;

	num_errors = 0;

	for (int i = 0; i < 1024; i++) begin
		addr = addr_t'(i * byte_offset);   // word-aligned byte address

		axi_write(.addr(addr), .data(wr_data + data_t'(i)),
		          .resp(axi_response), .timed_out(timed_out));

		if (timed_out) begin
			$error("[%0t] scenario_1: write to 0x%0h timed out, aborting", $time, addr);
			num_errors++;
			break;                              // DUT is likely hung
		end
		else begin
			resp_e = axi_resp_t'(axi_response);
			if (resp_e != AXI_OKAY) begin
				$error("[%0t] scenario_1: write to 0x%0h returned %s", $time, addr, resp_e.name());
				num_errors++;
			end
		end
	end

	$display("scenario_1 done: %0d error(s)", num_errors);
endtask: scenario_1

// valid reads from all addresses; expects data written by scenario_1(wr_data)
task automatic scenario_2(
	input  data_t wr_data,        // same base value that was passed to scenario_1
	output int    num_errors
);
	data_t      rd_data;
	data_t      expected;
	logic [1:0] axi_response;
	bit         timed_out;
	axi_resp_t  resp_e;
	addr_t      addr;

	num_errors = 0;

	for (int i = 0; i < 1024; i++) begin
		addr     = addr_t'(i * byte_offset);
		expected = wr_data + data_t'(i);

		axi_read(.addr(addr), .data(rd_data),
		         .resp(axi_response), .timed_out(timed_out));

		if (timed_out) begin
			$error("[%0t] scenario_2: read from 0x%0h timed out, aborting", $time, addr);
			num_errors++;
			break; // DUT is likely hung                                 
		end
		else begin
			resp_e = axi_resp_t'(axi_response);
			if (resp_e != AXI_OKAY) begin
				$error("[%0t] scenario_2: read from 0x%0h returned %s", $time, addr, resp_e.name());
				num_errors++;
			end
			else if (rd_data !== expected) begin
				$error("[%0t] scenario_2: addr 0x%0h expected 0x%0h, got 0x%0h",
				       $time, addr, expected, rd_data);
				num_errors++;
			end
		end
	end

	$display("scenario_2 done: %0d error(s)", num_errors);
endtask: scenario_2

// overwrite initial writes; per address: read old value, check it, then write the new value
task automatic scenario_3(
	input  data_t old_base,       // base value passed to scenario_1
	input  data_t new_base,       // new base value; must differ from old_base
	output int    num_errors
);
	data_t      rd_data;
	data_t      expected_old;
	logic [1:0] axi_response;
	bit         timed_out;
	axi_resp_t  resp_e;
	addr_t      addr;

	num_errors = 0;

	for (int i = 0; i < 1024; i++) begin
		addr         = addr_t'(i * byte_offset);
		expected_old = old_base + data_t'(i);

		// 1) read the old value
		axi_read(.addr(addr), .data(rd_data),
		         .resp(axi_response), .timed_out(timed_out));

		if (timed_out) begin
			$error("[%0t] scenario_3: read from 0x%0h timed out, aborting", $time, addr);
			num_errors++;
			break;
		end
		resp_e = axi_resp_t'(axi_response);
		if (resp_e != AXI_OKAY) begin
			$error("[%0t] scenario_3: read from 0x%0h returned %s", $time, addr, resp_e.name());
			num_errors++;
		end
		else if (rd_data !== expected_old) begin
			$error("[%0t] scenario_3: addr 0x%0h expected old 0x%0h, got 0x%0h",
			       $time, addr, expected_old, rd_data);
			num_errors++;
		end

		// 2) overwrite with the new value
		axi_write(.addr(addr), .data(new_base + data_t'(i)),
		          .resp(axi_response), .timed_out(timed_out));

		if (timed_out) begin
			$error("[%0t] scenario_3: write to 0x%0h timed out, aborting", $time, addr);
			num_errors++;
			break;
		end
		resp_e = axi_resp_t'(axi_response);
		if (resp_e != AXI_OKAY) begin
			$error("[%0t] scenario_3: write to 0x%0h returned %s", $time, addr, resp_e.name());
			num_errors++;
		end
	end

	$display("scenario_3 done: %0d error(s)", num_errors);
endtask: scenario_3

// scenario 5: write then sequential read to/from the same address, for every address
task automatic scenario_5(
	input  data_t base,
	output int    num_errors
);
	data_t      rd_data;
	data_t      expected;
	logic [1:0] axi_response;
	bit         timed_out;
	axi_resp_t  resp_e;
	addr_t      addr;

	num_errors = 0;

	for (int i = 0; i < 1024; i++) begin
		addr     = addr_t'(i * byte_offset);
		expected = base + data_t'(i);

		// write
		axi_write(.addr(addr), .data(expected),
		          .resp(axi_response), .timed_out(timed_out));
		if (timed_out) begin
			$error("[%0t] scenario_5: write to 0x%0h timed out, aborting", $time, addr);
			num_errors++;
			break;
		end
		resp_e = axi_resp_t'(axi_response);
		if (resp_e != AXI_OKAY) begin
			$error("[%0t] scenario_5: write to 0x%0h returned %s", $time, addr, resp_e.name());
			num_errors++;
		end

		// read back immediately
		axi_read(.addr(addr), .data(rd_data),
		         .resp(axi_response), .timed_out(timed_out));
		if (timed_out) begin
			$error("[%0t] scenario_5: read from 0x%0h timed out, aborting", $time, addr);
			num_errors++;
			break;
		end
		resp_e = axi_resp_t'(axi_response);
		if (resp_e != AXI_OKAY) begin
			$error("[%0t] scenario_5: read from 0x%0h returned %s", $time, addr, resp_e.name());
			num_errors++;
		end
		else if (rd_data !== expected) begin
			$error("[%0t] scenario_5: addr 0x%0h expected 0x%0h, got 0x%0h",
			       $time, addr, expected, rd_data);
			num_errors++;
		end
	end

	$display("scenario_5 done: %0d error(s)", num_errors);
endtask: scenario_5

// invalid writes: withhold AWVALID and/or WVALID; the DUT must not respond or modify memory
task automatic scenario_6(
	input  data_t poison_base,    // must differ from the data already in memory
	input  bit    addr_valid,
	input  bit    data_valid,
	input  int    num_addrs,      // 1024 for the full sweep
	output int    num_errors
);
	logic [1:0] axi_response;
	bit         timed_out;
	addr_t      addr;
	bit         timeout_ok;

	num_errors = 0;
	timeout_ok = (addr_valid != data_valid);   // AW-only / W-only: subordinate may legally stall

	if (addr_valid && data_valid) begin
		$error("scenario_6: both valid bits set, ending task and not proceeding with valid writes with dirty data");
		num_errors++;
		return;
	end

	for (int i = 0; i < num_addrs; i++) begin
		addr = addr_t'(i * byte_offset); // to handle byte offset/addressing
		// write operation to addr
		axi_write(.addr(addr), .data(poison_base + data_t'(i)),
		          .resp(axi_response), .timed_out(timed_out),
		          .addr_valid(addr_valid), .data_valid(data_valid),
		          .timeout_cycles(10)); // can shorten number of stall cycles
		// timeout gate
		if (timed_out && !timeout_ok) begin
			$error("[%0t] scenario_6: unexpected timeout at 0x%0h", $time, addr);
			num_errors++;
			break;
		end

		// no response may appear for an incomplete write
		repeat (4) begin
			@(posedge clk); // bvalid would appear 4 clock cycles later 
			if (axi_bus.BVALID === 1'b1) begin
				$error("[%0t] scenario_6: BVALID asserted for incomplete write at 0x%0h", $time, addr);
				num_errors++;
				break;
			end
		end
	end

	$display("scenario_6 (aw_valid=%0b, w_valid=%0b) done: %0d error(s)",
	         addr_valid, data_valid, num_errors);
endtask: scenario_6

// invalid reads: ARVALID held low; the DUT must not respond, and is self-checked
task automatic scenario_8(
	input  int num_addrs,       // 1024 for the full sweep
	output int num_errors
);
	data_t      rd_data;
	logic [1:0] axi_response;
	bit         timed_out;
	addr_t      addr;

	num_errors = 0;

	for (int i = 0; i < num_addrs; i++) begin
		addr = addr_t'(i * byte_offset);

		axi_read(.addr(addr), .data(rd_data),
		         .resp(axi_response), .timed_out(timed_out),
		         .addr_valid(0), .rready(1));

		if (timed_out) begin
			// with no ARVALID nothing is waited on, so this shouldn't happen
			$error("[%0t] scenario_8: unexpected timeout at 0x%0h", $time, addr);
			num_errors++;
			break;
		end

		// no read data may appear for a request that was never made
		repeat (4) begin
			@(posedge clk);
			if (axi_bus.RVALID === 1'b1) begin
				$error("[%0t] scenario_8: RVALID asserted without a read request (addr 0x%0h)",
				       $time, addr);
				num_errors++;
				break;
			end
		end
	end

	$display("scenario_8 done: %0d error(s)", num_errors);
endtask: scenario_8

// scenario 13: parallel reads and writes from the same address
task automatic scenario_13(
	input  data_t base,
	output int    num_errors
);
	data_t      rd_data;
	data_t      expected;
	logic [1:0] axi_response;
	bit         timed_out;
	axi_resp_t  resp_e;
	addr_t      addr;

	num_errors = 0;

	for (int i = 0; i < 1024; i++) begin
		addr     = addr_t'(i * byte_offset);
		expected = base + data_t'(i);
		fork
			begin: axi4-lite_write
				axi_write(.addr(addr), .data(expected),
					.resp(axi_response), .timed_out(timed_out));
				if (timed_out) begin
					$error("[%0t] scenario_5: write to 0x%0h timed out, aborting", $time, addr);
					num_errors++;
					break;
				end
				resp_e = axi_resp_t'(axi_response);
				if (resp_e != AXI_OKAY) begin
					$error("[%0t] scenario_5: write to 0x%0h returned %s", $time, addr, resp_e.name());
					num_errors++;
				end
			end
			begin: axi4-lite_read
				axi_read(.addr(addr), .data(rd_data),
					.resp(axi_response), .timed_out(timed_out));
				if (timed_out) begin
					$error("[%0t] scenario_5: read from 0x%0h timed out, aborting", $time, addr);
					num_errors++;
					break;
				end
				resp_e = axi_resp_t'(axi_response);
				if (resp_e != AXI_OKAY) begin
					$error("[%0t] scenario_5: read from 0x%0h returned %s", $time, addr, resp_e.name());
					num_errors++;
				end
				else if (rd_data !== expected) begin
					$error("[%0t] scenario_5: addr 0x%0h expected 0x%0h, got 0x%0h",
							$time, addr, expected, rd_data);
					num_errors++;
				end
			end
		join_any
	end

	for (int i = 0; i < 1024; i++) begin
		addr     = addr_t'(i * byte_offset);
		expected = base + data_t'(i);

		// write
		axi_write(.addr(addr), .data(expected),
		          .resp(axi_response), .timed_out(timed_out));
		if (timed_out) begin
			$error("[%0t] scenario_5: write to 0x%0h timed out, aborting", $time, addr);
			num_errors++;
			break;
		end
		resp_e = axi_resp_t'(axi_response);
		if (resp_e != AXI_OKAY) begin
			$error("[%0t] scenario_5: write to 0x%0h returned %s", $time, addr, resp_e.name());
			num_errors++;
		end

		// read back immediately
		axi_read(.addr(addr), .data(rd_data),
		         .resp(axi_response), .timed_out(timed_out));
		if (timed_out) begin
			$error("[%0t] scenario_5: read from 0x%0h timed out, aborting", $time, addr);
			num_errors++;
			break;
		end
		resp_e = axi_resp_t'(axi_response);
		if (resp_e != AXI_OKAY) begin
			$error("[%0t] scenario_5: read from 0x%0h returned %s", $time, addr, resp_e.name());
			num_errors++;
		end
		else if (rd_data !== expected) begin
			$error("[%0t] scenario_5: addr 0x%0h expected 0x%0h, got 0x%0h",
			       $time, addr, expected, rd_data);
			num_errors++;
		end
	end

	$display("scenario_13 done: %0d error(s)", num_errors);
endtask: scenario_13

// draft test scenarios:
/*
	x1. valid writes to all addresses
	x2. valid reads of all addresses
	x3. overwrite initial writes
		- tests write after read
	x4. re-read new addresses
		- tests read after write
	x5. write then read from the same address
		- reads once write is complete
	x6. invalid writes to all addresses
		- tests handshake
	x7. valid reads from all addresses
		- tests handshake
	x8. invalid reads from all addresses
		- caps off previous test cases
	x9. valid reads from all addresses to confirm no errant behavior

	x10. valid writes to all addresses
	x11. valid writes to all addresses
	x12. valid reads from all addresses
	13. parallel reads and writes

	X. random stimulus
*/

// testbench stimulus	
	initial begin
		int errs1, errs2, errs3, errs4, errs5, errs6, errs7, errs8, errs9, errs10, errs11, errs12;
		rst_sequence(); // consumes 3 clock cycles
		
		// valid writes to all addresses
		scenario_1(data_t'(20), errs1);

		scenario_2(data_t'(20), errs2);

		scenario_3(data_t'(20), data_t'(32'hA5A5_0000), errs3);
		scenario_2(data_t'(32'hA5A5_0000), errs4);   // scenario 4: read after write
		scenario_5(data_t'(32'h5A5A_0000), errs5); // write to address, and read directly afterwards

		scenario_6(data_t'(32'hDEAD_0000), 0, 0, 1024, errs6);   // in-valid address and data channels 
		scenario_2(data_t'(32'h5A5A_0000), errs7);              // scenario 7: valid reads of all addresses to verify

		scenario_8(1024, errs8); // erranous writes
		scenario_2(data_t'(32'h5A5A_0000), errs9);   // DUT should still be alive, original memory intact

		scenario_1(data_t'(32'bFF00_0000), errs10); // valid writes
		scenario_1(data_t'(32'b0000_0000), errs11); // more valid writes
		scenario_2(data_t'(32'b0000_0000), errs12); // valid reads, should read the "more valid writes"


		$finish;
	end
	
// variable dump
	initial begin
		$dumpfile("gasket_tb.vcd");
		$dumpvars(0);
	end

endmodule: gasket_tb
