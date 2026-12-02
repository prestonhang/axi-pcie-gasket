/*
Contributors: Tyler Henderson, Preston Hang, Gally Huang, Nathan Habtemariam
*/

import gasket_pkg::*;

interface axi_if(input logic clk, input logic rst_n);

// read address channel
	addr_t ARADDR;
	logic [4-1:0] ARCACHE;
	logic [3-1:0] ARPROT;
	logic ARVALID;
	logic ARREADY;

// read data channel
	data_t RDATA;
	logic [1:0] RRESP;
	logic RVALID;
	logic RREADY;

// write address channel
	addr_t AWADDR;
	logic [4-1:0] AWCACHE;
	logic [3-1:0] AWPROT;
	logic AWVALID;
	logic AWREADY;

// write data channel
	data_t WDATA;
	logic [4-1:0] WSTRB;
	logic WREADY;
	logic WVALID;

// write response channel
	logic [1:0] BRESP;
	logic BVALID;
	logic BREADY;

	modport master(	input clk, rst_n,
					output ARADDR, ARCACHE, ARPROT, ARVALID, 
					input ARREADY,
					input RDATA, RRESP, RVALID,
					output RREADY,
					output AWADDR, AWCACHE, AWPROT, AWVALID,
					input AWREADY,
					input WREADY,
					output WDATA, WSTRB, WVALID,
					input BRESP, BVALID,
					output BREADY
					);

	modport slave(	input clk, rst_n,
					input ARADDR, ARCACHE, ARPROT, ARVALID, 
					output ARREADY,
					output RDATA, RRESP, RVALID,
					input RREADY,
					input AWADDR, AWCACHE, AWPROT, AWVALID,
					output AWREADY,
					output WREADY,
					input WDATA, WSTRB, WVALID,
					output BRESP, BVALID,
					input BREADY
					);

endinterface
