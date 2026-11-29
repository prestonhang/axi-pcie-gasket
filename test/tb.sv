import gasket_pkg::*;

module gasket_tb ();

	parameter CLK_PERIOD = 10; // 10ns period clk
	
	logic clk = 0;
    logic rst_n = 1;


// clock instantiation
	always #(CLK_PERIOD/2) clk = ~clk;

// interface instantiation
	pcie_if pcie_bus(clk, rst_n);
	axi_if 	axi_bus(clk, rst_n);

// DUT instantiation
	top  DUT(clk, rst_n);


// reset sequence, consumes 3 clock cycles (3*CLK_PERIOD)
	task automatic rst_sequence();
		#CLK_PERIOD rst_n = 0; // rst_n is initialized to '1', so drive it to '0' after 1 CLK_PERIOD
		#CLK_PERIOD rst_n = 1; // always return rst_n to '1' for future reset sequences
		#CLK_PERIOD; // extra clock cycle for buffer
	endtask: rst_sequence

//
	task automatic axi_write();
	
	endtask: axi_write

/*  automatic axi_read_req()
inputs:
- read_addr (address to read from subordinate)
- valid (1 by default, can change for testing purposes)
- ready ( == , ==)
this task drives the read address on the axi bus to the slave, as well as driving read address valid, and read ready
valid and ready are 1 by default - can leave the last two fields blank when calling this task
*/
	task automatic axi_read_req(input addr_t read_addr, input bit valid = 1, input bit ready = 1);
		axi_bus.ARADDR <= read_addr; 
		axi_bus.ARVALID <= valid;
		axi_bus.RREADY <= ready;
	endtask: axi_read_req

/* axi_read_ack()
No inputs or outputs.
Simply waits for read address ready signal from subordinate to complete handshake.
Lowers read address and valid (manager) signals on the bus once handshake is complete.
*/
	task automatic axi_read_ack();
		while (axi_bus.ARREADY != 1'b1) begin
			@(posedge clk);
		end
		axi_bus.ARADDR <= '0; 
		axi_bus.ARVALID <= '0;
	endtask: axi_read_ack

/* automatic axi_read_data()
No inputs.
output:
- read_data (data read from subordinate once it is ready to receive)
*/
	task automatic axi_read_data(output data_t read_data);
		while (axi_bus.RVALID != 1'b1) begin
			@(posedge clk);
		end
		read_data = axi_bus.RDATA;
	endtask: axi_read_data

/* TASK DESCRIPTION
inputs:
- addr (write address)
- data (write data)
- addr_valid (1 by default, can set to zero for testing purposes)
- data_valid ( == , ==)
- resp_ready ( == , ==)
*/
	task automatic axi_write_req(input addr_t addr, input data_t data, input bit addr_valid = 1, input bit data_valid = 1, input bit resp_ready = 1);
		axi_bus.AWADDR <= addr;
		axi_bus.AWVALID <= addr_valid;
		axi_bus.WDATA <= data;
		axi_bus.WVALID <= data_valid;
		axi_bus.BREADY <= resp_ready;
	endtask: axi_write_req

/* axi_write_ack()
No inputs/outputs.
Simply waits for handshake with subordinate module with fork/join.
*/
	task automatic axi_write_ack();
		// fork/join - instead of while loop so each ready signal is evaluated asynchronously
		fork
			begin 
				@(posedge clk iff bus.AWREADY == 1'b1);
				bus.AWVALID <= 0;
			end
			begin
				@(posedge clk iff bus.WREADY == 1'b1);
				bus.WVALID <= 0;
			end
		join
	endtask: axi_write_ack

/* axi_write_data()
- 
*/
	task automatic axi_write_data();

	endtask: axi_write_data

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




	end
	
// variable dump
	initial begin
		$dumpfile("./vcd/gasket_tb.vcd");
		$dumpvars(0, gasket_tb);
	end

endmodule: gasket_tb
