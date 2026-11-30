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

	top DUT(clk, rst_n, axi_bus, pcie_bus);

// reset sequence, consumes 3 clock cycles (3*CLK_PERIOD)
	task automatic rst_sequence();
		#CLK_PERIOD rst_n = 0; // rst_n is initialized to '1', so drive it to '0' after 1 CLK_PERIOD
		#CLK_PERIOD rst_n = 1; // always return rst_n to '1' for future reset sequences
		#CLK_PERIOD; // extra clock cycle for buffer
	endtask: rst_sequence


// AXI READ TASKS

/* axi_read_req()
	this task drives the read address on the axi bus to the slave, as well as driving read address valid, and read ready
	valid and ready are 1 by default - can leave the last two fields blank when calling this task
*/
task automatic axi_read_req(
	input addr_t read_addr, // address to read from subordinate
	input bit valid = 1, // 1 by default, can change for testing purposes
	input bit ready = 1 // ==
);
	@(posedge clk);
	axi_bus.ARADDR <= read_addr; 
	axi_bus.ARVALID <= valid;
	axi_bus.RREADY <= ready;
endtask: axi_read_req

/* axi_read_ack()
Simply waits for read address ready signal from subordinate to complete handshake.
Lowers read address and valid (manager) signals on the bus once handshake is complete.
*/
task automatic axi_read_ack(
	input int timeout_cycles = 100
);
	fork
		begin
			if (axi_bus.ARVALID) begin
				@(posedge clk iff (axi_bus.ARVALID == 1'b1 && axi_bus.ARREADY == 1'b1));
				axi_bus.ARADDR  <= '0; 
				axi_bus.ARVALID <= '0;
			end
		end
		begin
			repeat(timeout_cycles) @(posedge clk);
      		$error("[%0t] AXI4-Lite AR Handshake Timeout after %0d cycles!", $time, timeout_cycles);
		end
	join_any
	disable fork;
endtask: axi_read_ack

/* axi_read_data()
No inputs.
output:
- read_data (data read from subordinate once it is ready to receive)
*/
task automatic axi_read_data(
	input int timeout_cycles = 100,
	output logic [1:0] rresp,
	output data_t read_data
);
	fork
		begin
			@(posedge clk iff (axi_bus.RVALID == 1'b1 && axi_bus.RREADY == 1'b1));
			read_data = axi_bus.RDATA;
			rresp = axi_bus.RRESP;
			axi_bus.RREADY <= 1'b0;
		end
		begin
			repeat(timeout_cycles) @(posedge clk);
      		$error("[%0t] AXI4-Lite R Handshake Timeout after %0d cycles!", $time, timeout_cycles);
		end
	join_any
	disable fork;

endtask: axi_read_data


// AXI WRITE TASKS

/* axi_write_req()
	description goes here
*/
task automatic axi_write_req(
	input addr_t addr, // write address
	input data_t data, // write data
	input bit addr_valid = 1, // 1 by default, can set to zero for testing purposes
	input bit data_valid = 1, // ==
	input bit resp_ready = 1 // ==
);
	@(posedge clk);
	axi_bus.AWADDR <= addr;
	axi_bus.AWVALID <= addr_valid;
	axi_bus.WDATA <= data;
	axi_bus.WVALID <= data_valid;
	axi_bus.BREADY <= resp_ready;
	axi_bus.WSTRB <= '1;
endtask: axi_write_req

/* axi_write_ack()
Simply waits for handshake with subordinate module with fork/join.
*/
task automatic axi_write_ack(
	input int timeout_cycles = 100
);
fork
    begin : aw_w_handshakes
      fork
        begin // write address handshake
          if (axi_bus.AWVALID) begin
            @(posedge clk iff axi_bus.AWREADY == 1'b1);
            axi_bus.AWVALID <= 1'b0;
          end
        end
        begin // write data handshake
          if (axi_bus.WVALID) begin
            @(posedge clk iff axi_bus.WREADY == 1'b1);
            axi_bus.WVALID <= 1'b0;
            axi_bus.WSTRB  <= '0;
          end
        end
      join
    end

    begin : watchdog_timer
      repeat (timeout_cycles) @(posedge clk);
      $error("[%0t] AXI4-Lite AW/W Handshake Timeout after %0d cycles!", $time, timeout_cycles);
    end
  join_any
  disable fork;
	
	// de-assert write address, data, and strobe
	axi_bus.AWADDR <= addr_t'(0);
	axi_bus.WDATA <= data_t'(0);
	axi_bus.WSTRB <= '0;
endtask: axi_write_ack

/* axi_write_ready_ack()
- 
*/
task automatic axi_write_ready_ack(
	input int timeout_cycles = 100,
	output logic [1:0] bresp
);
	fork
		begin
			@(posedge clk iff (axi_bus.BREADY == 1'b1 && axi_bus.BVALID == 1'b1)) 
			bresp = axi_bus.BRESP;
			axi_bus.BREADY <= 1'b0;
		end
		begin
			repeat (timeout_cycles) @(posedge clk);
			$error("[%0t] AXI4-Lite BVALID timeout after %0d cycles!", $time, timeout_cycles);
		end
	join_any
	disable fork; // if timeout/handshake occurs, kill thread waiting for handshake/timeout and move on
endtask: axi_write_ready_ack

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



		$finish;
	end
	
// variable dump
	initial begin
		$dumpfile("gasket_tb.vcd");
		$dumpvars(0);
	end

endmodule: gasket_tb
