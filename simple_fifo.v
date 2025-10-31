// simple_fifo.v - Simple AXI-Stream FIFO for clutter engine
// Synchronous FIFO with configurable depth and data width
`timescale 1ns/1ps
`default_nettype none

module simple_fifo #(
  parameter DATA_WIDTH = 32,
  parameter FIFO_DEPTH = 8192,
  parameter ADDR_WIDTH = $clog2(FIFO_DEPTH)
)(
  input  wire                     clk,
  input  wire                     rst,
  
  // AXI-Stream Slave (input)
  input  wire [DATA_WIDTH-1:0]    s_axis_tdata,
  input  wire                     s_axis_tvalid,
  output wire                     s_axis_tready,
  
  // AXI-Stream Master (output)
  output wire [DATA_WIDTH-1:0]    m_axis_tdata,
  output wire                     m_axis_tvalid,
  input  wire                     m_axis_tready,
  
  // Status signals
  output wire                     full,
  output wire                     empty,
  output wire [ADDR_WIDTH:0]      data_count
);

  //============================================================================
  // Memory Array
  //============================================================================
  (* ram_style = "block" *)
  reg [DATA_WIDTH-1:0] mem [0:FIFO_DEPTH-1];
  
  //============================================================================
  // Pointers and Counters
  //============================================================================
  reg [ADDR_WIDTH:0] wr_ptr;  // Extra bit for full/empty detection
  reg [ADDR_WIDTH:0] rd_ptr;
  reg [ADDR_WIDTH:0] count;
  
  //============================================================================
  // Status Signals
  //============================================================================
  assign full = (count == FIFO_DEPTH);
  assign empty = (count == 0);
  assign data_count = count;
  
  //============================================================================
  // AXI-Stream Interface
  //============================================================================
  assign s_axis_tready = !full;   // Ready when not full
  assign m_axis_tvalid = !empty;  // Valid when not empty
  
  // Output data
  assign m_axis_tdata = mem[rd_ptr[ADDR_WIDTH-1:0]];
  
  //============================================================================
  // Write Logic
  //============================================================================
  wire write_en = s_axis_tvalid && s_axis_tready;
  
  always @(posedge clk) begin
    if (rst) begin
      wr_ptr <= 0;
    end else if (write_en) begin
      mem[wr_ptr[ADDR_WIDTH-1:0]] <= s_axis_tdata;
      wr_ptr <= wr_ptr + 1;
    end
  end
  
  //============================================================================
  // Read Logic
  //============================================================================
  wire read_en = m_axis_tvalid && m_axis_tready;
  
  always @(posedge clk) begin
    if (rst) begin
      rd_ptr <= 0;
    end else if (read_en) begin
      rd_ptr <= rd_ptr + 1;
    end
  end
  
  //============================================================================
  // Data Counter
  //============================================================================
  always @(posedge clk) begin
    if (rst) begin
      count <= 0;
    end else begin
      case ({write_en, read_en})
        2'b10: count <= count + 1;  // Write only
        2'b01: count <= count - 1;  // Read only
        // 2'b11: count unchanged (simultaneous read/write)
        // 2'b00: count unchanged (no operation)
        default: count <= count;
      endcase
    end
  end
  
  //============================================================================
  // Overflow/Underflow Detection (for debugging)
  //============================================================================
  `ifdef SIMULATION
  always @(posedge clk) begin
    if (s_axis_tvalid && full && !read_en) begin
      $display("[%t] ERROR: FIFO OVERFLOW! Data lost. Count=%d", $time, count);
    end
    if (m_axis_tready && empty && !write_en) begin
      $display("[%t] WARNING: FIFO UNDERFLOW! Reading from empty FIFO. Count=%d", $time, count);
    end
  end
  `endif

endmodule

`default_nettype wire
