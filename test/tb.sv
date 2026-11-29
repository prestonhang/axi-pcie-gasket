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

/*
this task drives the read address on the axi bus to the slave, as well as driving read address valid, and read ready
valid and ready are 1 by default - can leave the last two fields blank when calling this task
*/
	task automatic axi_read_req(input addr_t read_addr, input bit valid = 1, input bit ready = 1);
		axi_bus.ARADDR <= read_addr; 
		axi_bus.ARVALID <= valid;
		axi_bus.RREADY <= ready;
	endtask: axi_read_req

/* TASK DESCRIPTION

*/
	task automatic axi_read_ack();
		while (axi_bus.ARREADY != 1'b1) begin
			@(posedge clk);
		end
		axi_bus.ARADDR <= '0; 
		axi_bus.ARVALID <= '0;
	endtask: axi_read_ack

/* TASK DESCRIPTION

*/
	task automatic axi_read_data(output data_t read_data);
		while (axi_bus.RVALID != 1'b1) begin
			@(posedge clk);
		end
		read_data = axi_bus.RDATA;
	endtask: axi_read_data

/* TASK DESCRIPTION

*/
	task automatic axi_write_req(input addr_t addr, input data_t data, input bit addr_valid = 1, input bit data_valid = 1, input bit resp_ready = 1);
		axi_bus.AWADDR <= addr;
		axi_bus.AWVALID <= addr_valid;
		axi_bus.WDATA <= data;
		axi_bus.WVALID <= data_valid;
		axi_bus.BREADY <= resp_ready;
	endtask: axi_write_req

/* TASK DESCRIPTION

*/
	task automatic axi_write_ack();
		// might change this to fork/join to assess handshakes in parallel

		// OPTION 1: combined while loop
		while(~(axi_bus.AWREADY == 1'b1 && axi_bus.WREADY == 1'b1)) begin
			@(posedge clk);
		end


		// OPTION 2: fork/join
		fork
			begin 
				while(axi_bus.AWREADY != 1'b1) @(posedge clk);
				axi_bus.AWVALID <= 0;
			end
			begin
				while(axi_bus.WREADY != 1'b1) @(posedge clk);
				axi_bus.WVALID <= 0;
			end
		join
	endtask: axi_write_ack

/* TASK DESCRIPTION

*/
	task automatic axi_write_data();

	endtask: axi_write_data


// testbench stimulus	
	initial begin
		rst_sequence(); // consumes 3 clock cycles

	end
	
// variable dump
	initial begin

	end



endmodule: gasket_tb
