/*
Contributor: Tyler Henderson
*/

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

// SVA Module
	gasket_tb_sva u_sva (.clk(clk), .rst_n(rst_n), .bus(axi_bus), .pcie(pcie_bus));

// reset sequence, consumes 3 clock cycles (3*CLK_PERIOD)
	task automatic rst_sequence();
		#CLK_PERIOD rst_n = 0; // rst_n is initialized to '1', so drive it to '0' after 1 CLK_PERIOD
		#CLK_PERIOD rst_n = 1; // always return rst_n to '1' for future reset sequences
		axi_drive_write_idle();
		axi_drive_read_idle();
		#CLK_PERIOD; // extra clock cycle for buffer
	endtask: rst_sequence
	
/*
	REPORTING
	Each scenario prints a header and a PASS/FAIL line with its start time and length.
	Inside a scenario, the first SHOW_TXNS transactions are logged so the traffic is visible,
	and at most MAX_ERR_MSGS error messages are printed (the error count stays exact).
	Run with +verbose to log every transaction. A summary table prints at the end.
*/
	localparam int MAX_ERR_MSGS = 5;
	localparam int SHOW_TXNS    = 2;

	bit     verbose;
	string  scn_id;                 // label of the running scenario, e.g. "S4"
	int     scn_txns, scn_msgs;     // transactions logged / error messages printed in this scenario
	time    scn_t0;
	int     n_pass, n_fail, total_errs;
	string  summary[$];

	task automatic scn_begin(input string id, input string desc);
		scn_id = id;  scn_txns = 0;  scn_msgs = 0;  scn_t0 = $time;
		$display("\n[%t] ==== %s: %s", $time, id, desc);
	endtask

	task automatic scn_end(input int errs);
		string line;
		time   dt;
		dt = $time - scn_t0;
		line = $sformatf("%-4s %s  errors=%0d  %0t -> %0t (%0d cycles)",
		                 scn_id, (errs == 0) ? "PASS" : "FAIL", errs, scn_t0, $time, dt / CLK_PERIOD);
		$display("[%t] ---- %s", $time, line);
		summary.push_back(line);
		total_errs += errs;
		if (errs == 0) n_pass++; else n_fail++;
	endtask

	// true while this scenario is still allowed to print error messages
	function automatic bit show_err();
		scn_msgs++;
		if (scn_msgs == MAX_ERR_MSGS + 1)
			$display("[%t]      (%s: further error messages suppressed)", $time, scn_id);
		return scn_msgs <= MAX_ERR_MSGS;
	endfunction

	// one line per transaction: start -> end time, latency, and result
	task automatic log_txn(input string kind, input addr_t addr, input data_t data,
	                       input logic [1:0] resp, input bit timed_out, input bit issued, input time t0);
		string     res;
		axi_resp_t resp_e;
		if (!(verbose || scn_txns < SHOW_TXNS)) return;
		resp_e = axi_resp_t'(resp);
		scn_txns++;
		if (!issued)        res = "not issued (VALID held low)";
		else if (timed_out) res = "TIMEOUT";
		else                res = $sformatf("%s in %0d cycles", (resp_e == AXI_OKAY) ? "OKAY" : resp_e.name(),
		                                    ($time - t0) / CLK_PERIOD);
		$display("[%t]      %s %s addr=0x%03h data=0x%08h  %s", $time, scn_id, kind, addr, data, res);
	endtask

	task automatic axi_drive_write_idle();
		axi_bus.AWADDR <= '0;  axi_bus.AWPROT <= '0;  axi_bus.AWCACHE <= '0;  axi_bus.AWVALID <= 1'b0;
		axi_bus.WDATA  <= '0;  axi_bus.WSTRB  <= '0;  axi_bus.WVALID  <= 1'b0;  axi_bus.BREADY <= 1'b0;
	endtask
	
	task automatic axi_drive_read_idle();
		axi_bus.ARADDR <= '0;  axi_bus.ARPROT <= '0;  axi_bus.ARCACHE <= '0;
		axi_bus.ARVALID <= 1'b0;  axi_bus.RREADY <= 1'b0;
	endtask

/*
	AXI READ TASKS
*/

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
						if (show_err()) $error("[%t] AXI4-Lite AR handshake timeout (%0d cycles)", $time, timeout_cycles);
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
					if (show_err()) $error("[%t] AXI4-Lite R handshake timeout (%0d cycles)", $time, timeout_cycles);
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
	input  int         rready_delay   = 0,     // cycles RREADY stays low after the AR handshake
	input  int         timeout_cycles = 100
);
	bit ar_to, r_to;
	bit expect_r;
	time t0;

	t0        = $time;
	data      = 'x;
	resp      = 2'bxx;
	timed_out = 0;
	expect_r  = addr_valid && rready;

	axi_read_req(addr, addr_valid, rready && (rready_delay == 0));
	axi_read_ack(ar_to, addr_valid, timeout_cycles);
	if (ar_to) begin
		timed_out = 1;
		axi_drive_read_idle();
		log_txn("RD", addr, data, resp, 1, 1, t0);
		return;
	end

	if (expect_r) begin
		if (rready_delay > 0) begin
			repeat (rready_delay) @(posedge clk);
			axi_bus.RREADY <= 1'b1;
		end
		axi_read_data(resp, data, r_to, timeout_cycles);
		timed_out = r_to;
	end
	else axi_bus.RREADY <= 1'b0;
	log_txn("RD", addr, data, resp, timed_out, expect_r, t0);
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
					if (show_err()) $error("[%t] AXI4-Lite AW/W handshake timeout (%0d cycles)", $time, timeout_cycles);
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
					if (show_err()) $error("[%t] AXI4-Lite B handshake timeout (%0d cycles)", $time, timeout_cycles);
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
	input  logic [DWORD_WIDTH/8-1:0] strb = '1,
	input  int         bready_delay   = 0,     // cycles BREADY stays low after AW/W complete
	input  int         timeout_cycles = 100
);
	bit aw_w_to, b_to;
	bit expect_b;
	time t0;

	t0        = $time;
	resp      = 2'bxx;
	timed_out = 0;
	expect_b  = addr_valid && data_valid && resp_ready;

	axi_write_req(addr, data, addr_valid, data_valid,
					resp_ready && (bready_delay == 0), strb);
	axi_write_ack(aw_w_to, addr_valid, data_valid, timeout_cycles);
	if (aw_w_to) begin
		timed_out = 1;
		axi_drive_write_idle();
		log_txn("WR", addr, data, resp, 1, 1, t0);
		return;
	end

	if (expect_b) begin
		if (bready_delay > 0) begin
			repeat (bready_delay) @(posedge clk);
			axi_bus.BREADY <= 1'b1;
		end
		axi_write_resp(resp, b_to, timeout_cycles);
		timed_out = b_to;
	end
	else axi_bus.BREADY <= 1'b0;
	log_txn("WR", addr, data, resp, timed_out, expect_b, t0);
endtask: axi_write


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

	for (int i = 0; i < SRAM_DEPTH; i++) begin
		addr = addr_t'(i * byte_offset);   // word-aligned byte address

		axi_write(.addr(addr), .data(wr_data + data_t'(i)),
		          .resp(axi_response), .timed_out(timed_out));

		if (timed_out) begin
			if (show_err()) $error("[%t] scenario_1: write to 0x%0h timed out, aborting", $time, addr);
			num_errors++;
			break;                              // DUT is likely hung
		end
		else begin
			resp_e = axi_resp_t'(axi_response);
			if (resp_e != AXI_OKAY) begin
				if (show_err()) $error("[%t] scenario_1: write to 0x%0h returned %s", $time, addr, resp_e.name());
				num_errors++;
			end
		end
	end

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

	for (int i = 0; i < SRAM_DEPTH; i++) begin
		addr     = addr_t'(i * byte_offset);
		expected = wr_data + data_t'(i);

		axi_read(.addr(addr), .data(rd_data),
		         .resp(axi_response), .timed_out(timed_out));

		if (timed_out) begin
			if (show_err()) $error("[%t] scenario_2: read from 0x%0h timed out, aborting", $time, addr);
			num_errors++;
			break; // DUT is likely hung                                 
		end
		else begin
			resp_e = axi_resp_t'(axi_response);
			if (resp_e != AXI_OKAY) begin
				if (show_err()) $error("[%t] scenario_2: read from 0x%0h returned %s", $time, addr, resp_e.name());
				num_errors++;
			end
			else if (rd_data !== expected) begin
				if (show_err()) $error("[%t] scenario_2: addr 0x%0h expected 0x%0h, got 0x%0h",
				       $time, addr, expected, rd_data);
				num_errors++;
			end
		end
	end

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

	for (int i = 0; i < SRAM_DEPTH; i++) begin
		addr         = addr_t'(i * byte_offset);
		expected_old = old_base + data_t'(i);

		// 1) read the old value
		axi_read(.addr(addr), .data(rd_data),
		         .resp(axi_response), .timed_out(timed_out));

		if (timed_out) begin
			if (show_err()) $error("[%t] scenario_3: read from 0x%0h timed out, aborting", $time, addr);
			num_errors++;
			break;
		end
		resp_e = axi_resp_t'(axi_response);
		if (resp_e != AXI_OKAY) begin
			if (show_err()) $error("[%t] scenario_3: read from 0x%0h returned %s", $time, addr, resp_e.name());
			num_errors++;
		end
		else if (rd_data !== expected_old) begin
			if (show_err()) $error("[%t] scenario_3: addr 0x%0h expected old 0x%0h, got 0x%0h",
			       $time, addr, expected_old, rd_data);
			num_errors++;
		end

		// 2) overwrite with the new value
		axi_write(.addr(addr), .data(new_base + data_t'(i)),
		          .resp(axi_response), .timed_out(timed_out));

		if (timed_out) begin
			if (show_err()) $error("[%t] scenario_3: write to 0x%0h timed out, aborting", $time, addr);
			num_errors++;
			break;
		end
		resp_e = axi_resp_t'(axi_response);
		if (resp_e != AXI_OKAY) begin
			if (show_err()) $error("[%t] scenario_3: write to 0x%0h returned %s", $time, addr, resp_e.name());
			num_errors++;
		end
	end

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

	for (int i = 0; i < SRAM_DEPTH; i++) begin
		addr     = addr_t'(i * byte_offset);
		expected = base + data_t'(i);

		// write
		axi_write(.addr(addr), .data(expected),
		          .resp(axi_response), .timed_out(timed_out));
		if (timed_out) begin
			if (show_err()) $error("[%t] scenario_5: write to 0x%0h timed out, aborting", $time, addr);
			num_errors++;
			break;
		end
		resp_e = axi_resp_t'(axi_response);
		if (resp_e != AXI_OKAY) begin
			if (show_err()) $error("[%t] scenario_5: write to 0x%0h returned %s", $time, addr, resp_e.name());
			num_errors++;
		end

		// read back immediately
		axi_read(.addr(addr), .data(rd_data),
		         .resp(axi_response), .timed_out(timed_out));
		if (timed_out) begin
			if (show_err()) $error("[%t] scenario_5: read from 0x%0h timed out, aborting", $time, addr);
			num_errors++;
			break;
		end
		resp_e = axi_resp_t'(axi_response);
		if (resp_e != AXI_OKAY) begin
			if (show_err()) $error("[%t] scenario_5: read from 0x%0h returned %s", $time, addr, resp_e.name());
			num_errors++;
		end
		else if (rd_data !== expected) begin
			if (show_err()) $error("[%t] scenario_5: addr 0x%0h expected 0x%0h, got 0x%0h",
			       $time, addr, expected, rd_data);
			num_errors++;
		end
	end

endtask: scenario_5

// invalid writes: withhold AWVALID and/or WVALID; the DUT must not respond or modify memory
task automatic scenario_6(
	input  data_t poison_base,    // must differ from the data already in memory
	input  bit    addr_valid,
	input  bit    data_valid,
	input  int    num_addrs,
	output int    num_errors
);
	logic [1:0] axi_response;
	bit         timed_out;
	addr_t      addr;
	bit         timeout_ok;

	num_errors = 0;
	timeout_ok = (addr_valid != data_valid);   // AW-only / W-only: subordinate may legally stall

	if (addr_valid && data_valid) begin
		if (show_err()) $error("scenario_6: both valid bits set, ending task and not proceeding with valid writes with dirty data");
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
			if (show_err()) $error("[%t] scenario_6: unexpected timeout at 0x%0h", $time, addr);
			num_errors++;
			break;
		end

		// no response may appear for an incomplete write
		repeat (4) begin
			@(posedge clk); // bvalid would appear 4 clock cycles later 
			if (axi_bus.BVALID === 1'b1) begin
				if (show_err()) $error("[%t] scenario_6: BVALID asserted for incomplete write at 0x%0h", $time, addr);
				num_errors++;
				break;
			end
		end
	end

endtask: scenario_6

// invalid reads: ARVALID held low; the DUT must not respond, and is self-checked
task automatic scenario_8(
	input  int num_addrs,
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
			if (show_err()) $error("[%t] scenario_8: unexpected timeout at 0x%0h", $time, addr);
			num_errors++;
			break;
		end

		// no read data may appear for a request that was never made
		repeat (4) begin
			@(posedge clk);
			if (axi_bus.RVALID === 1'b1) begin
				if (show_err()) $error("[%t] scenario_8: RVALID asserted without a read request (addr 0x%0h)",
				       $time, addr);
				num_errors++;
				break;
			end
		end
	end

endtask: scenario_8

// scenario 13: parallel reads and writes from the same address
task automatic scenario_13(
	input  data_t old_base,      // data currently in memory
	input  data_t new_base,      // must differ from old_base
	input  int    max_skew,      // 0 = always same edge; 3 sweeps -3..+3 cycles
	output int    num_errors
);
	int         w_errs = 0, r_errs = 0;
	bit         w_to, r_to;
	int         skew, w_delay, r_delay;

	for (int i = 0; i < SRAM_DEPTH; i++) begin
		addr_t addr = addr_t'(i * byte_offset);

		// skew cycles through -max_skew..+max_skew
		skew    = (max_skew == 0) ? 0 : (i % (2*max_skew + 1)) - max_skew;
		w_delay = (skew > 0) ?  skew : 0;     // positive skew: write launches late
		r_delay = (skew < 0) ? -skew : 0;     // negative skew: read launches late
		w_to = 0;  r_to = 0;

		fork
			begin : write_thread
				logic [1:0] resp;
				axi_resp_t  resp_e;
				repeat (w_delay) @(posedge clk);
				axi_write(.addr(addr), .data(new_base + data_t'(i)),
				          .resp(resp), .timed_out(w_to), .timeout_cycles(300));
				if (!w_to) begin
					resp_e = axi_resp_t'(resp);
					if (resp_e != AXI_OKAY) begin
						if (show_err()) $error("[%t] scenario_13: write 0x%0h returned %s", $time, addr, resp_e.name());
						w_errs++;
					end
				end
			end

			begin : read_thread
				data_t      rd;
				logic [1:0] resp;
				axi_resp_t  resp_e;
				repeat (r_delay) @(posedge clk);
				axi_read(.addr(addr), .data(rd), .resp(resp), .timed_out(r_to),
				         .timeout_cycles(300));
				if (!r_to) begin
					resp_e = axi_resp_t'(resp);
					if (resp_e != AXI_OKAY) begin
						if (show_err()) $error("[%t] scenario_13: read 0x%0h returned %s", $time, addr, resp_e.name());
						r_errs++;
					end
					else if (rd !== (old_base + data_t'(i)) && rd !== (new_base + data_t'(i))) begin
						if (show_err()) $error("[%t] scenario_13: read 0x%0h got 0x%0h, neither old 0x%0h nor new 0x%0h (skew=%0d)",
						       $time, addr, rd, old_base + data_t'(i), new_base + data_t'(i), skew);
						r_errs++;
					end
				end
			end
		join

		if (w_to || r_to) begin
			if (show_err()) $error("[%t] scenario_13: timeout at 0x%0h (w=%0b r=%0b), aborting", $time, addr, w_to, r_to);
			w_errs += w_to;  r_errs += r_to;
			break;
		end
	end

	num_errors = w_errs + r_errs;
endtask: scenario_13

function automatic data_t merge_bytes(data_t old_d, data_t new_d, logic [DWORD_WIDTH/8-1:0] strb);
	for (int b = 0; b < DWORD_WIDTH/8; b++)
		if (strb[b]) old_d[b*8 +: 8] = new_d[b*8 +: 8];
	return old_d;
endfunction

task automatic scenario_random(
	input  int num_ops,
	input  int max_gap,             // max idle cycles before each transaction
	input  int max_ready_delay,     // max BREADY/RREADY delay
	output int num_errors
);
	data_t      shadow [addr_t];
	data_t      rd, wdata, exp;
	logic [1:0] resp;
	logic [DWORD_WIDTH/8-1:0] strb;
	bit         to;
	addr_t      addr;
	axi_resp_t  resp_e;

	num_errors = 0;

	for (int n = 0; n < num_ops; n++) begin
		repeat ($urandom_range(0, max_gap)) @(posedge clk);   // random VALID timing
		addr = addr_t'($urandom_range(SRAM_DEPTH-1) * byte_offset);

		if ($urandom_range(0, 1)) begin                      // ---- write ----
			wdata = $urandom;
			strb  = ($urandom_range(0, 3) == 0) ? $urandom_range(0, 15) : '1;
			axi_write(.addr(addr), .data(wdata), .resp(resp), .timed_out(to),
			          .strb(strb), .bready_delay($urandom_range(0, max_ready_delay)));
			if (to) begin
				if (show_err()) $error("[%t] rand op %0d: write 0x%0h timed out, aborting", $time, n, addr);
				num_errors++;  break;
			end
			resp_e = axi_resp_t'(resp);
			if (resp_e != AXI_OKAY) begin
				if (show_err()) $error("[%t] rand op %0d: write 0x%0h returned %s", $time, n, addr, resp_e.name());
				num_errors++;
			end
			else
				shadow[addr] = merge_bytes(shadow.exists(addr) ? shadow[addr] : '0, wdata, strb);
		end
		else begin                                           // ---- read ----
			axi_read(.addr(addr), .data(rd), .resp(resp), .timed_out(to),
			         .rready_delay($urandom_range(0, max_ready_delay)));
			if (to) begin
				if (show_err()) $error("[%t] rand op %0d: read 0x%0h timed out, aborting", $time, n, addr);
				num_errors++;  break;
			end
			resp_e = axi_resp_t'(resp);
			if (resp_e != AXI_OKAY) begin
				if (show_err()) $error("[%t] rand op %0d: read 0x%0h returned %s", $time, n, addr, resp_e.name());
				num_errors++;
			end
			else begin
				exp = shadow.exists(addr) ? shadow[addr] : '0;
				if (rd !== exp) begin
					if (show_err()) $error("[%t] rand op %0d: addr 0x%0h expected 0x%0h, got 0x%0h",
					       $time, n, addr, exp, rd);
					num_errors++;
				end
			end
		end
	end
endtask: scenario_random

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
	x13. parallel reads and writes

	X. random stimulus
*/

// testbench stimulus
	initial begin
		int e;
		$timeformat(-9, 0, " ns", 10);
		verbose = $test$plusargs("verbose");
		$display("[%t] gasket_tb: %0d SRAM words, clk %0d ns, verbose=%0b", $time, SRAM_DEPTH, CLK_PERIOD, verbose);
		rst_sequence(); // consumes 3 clock cycles
		$display("[%t] reset released", $time);

		scn_begin("S1",  "write every word (base 0x14)");               scenario_1(data_t'(20), e);                     scn_end(e);
		scn_begin("S2",  "read every word, expect S1 data");             scenario_2(data_t'(20), e);                     scn_end(e);
		scn_begin("S3",  "read old value, then overwrite (0xA5A5_xxxx)"); scenario_3(data_t'(20), data_t'(32'hA5A5_0000), e); scn_end(e);
		scn_begin("S4",  "read every word, expect S3 data");             scenario_2(data_t'(32'hA5A5_0000), e);          scn_end(e);
		scn_begin("S5",  "write then read back each word (0x5A5A_xxxx)"); scenario_5(data_t'(32'h5A5A_0000), e);          scn_end(e);
		scn_begin("S6",  "writes with AWVALID=0, WVALID=0: no B expected"); scenario_6(data_t'(32'hDEAD_0000), 0, 0, SRAM_DEPTH, e); scn_end(e);
		scn_begin("S7",  "read every word, memory unchanged by S6");     scenario_2(data_t'(32'h5A5A_0000), e);          scn_end(e);
		scn_begin("S8",  "reads with ARVALID=0: no R expected");         scenario_8(SRAM_DEPTH, e);                      scn_end(e);
		scn_begin("S9",  "read every word, DUT alive and memory intact"); scenario_2(data_t'(32'h5A5A_0000), e);          scn_end(e);
		scn_begin("S10", "write every word (0xFF00_xxxx)");              scenario_1(data_t'(32'hFF00_0000), e);          scn_end(e);
		scn_begin("S11", "write every word again (0x0000_xxxx)");        scenario_1(data_t'(32'h0000_0000), e);          scn_end(e);
		scn_begin("S12", "read every word, expect S11 data");            scenario_2(data_t'(32'h0000_0000), e);          scn_end(e);
		scn_begin("S13a","refill memory for S13 (0x5A5A_xxxx)");         scenario_1(data_t'(32'h5A5A_0000), e);          scn_end(e);
		scn_begin("S13", "parallel read + write per word, skew -3..+3");  scenario_13(data_t'(32'h5A5A_0000), data_t'(32'h1234_0000), 3, e); scn_end(e);
		scn_begin("S14", "read every word, expect S13 data");            scenario_2(data_t'(32'h1234_0000), e);          scn_end(e);

		rst_sequence();
		$display("\n[%t] reset applied (memory cleared)", $time);
		scn_begin("RND", "10000 random reads/writes, random WSTRB and delays"); scenario_random(10000, 5, 5, e);       scn_end(e);

		$display("\n================================ SUMMARY ================================");
		foreach (summary[i]) $display("  %s", summary[i]);
		$display("  %0d passed, %0d failed, %0d total error(s), finished at %t", n_pass, n_fail, total_errs, $time);
		if (n_fail == 0) $display("  RESULT: ALL TESTS PASSED");
		else             $display("  RESULT: %0d SCENARIO(S) FAILED", n_fail);
		$display("=========================================================================");
		$finish;
	end
	
// variable dump
	initial begin
		$dumpfile("gasket_tb.vcd");
		$dumpvars(0);
	end

endmodule: gasket_tb
