// rfnoc_block_clutter_simple.v - Simplified RFNoC FFT block wrapper
// ============================================================================
// DIAGNOSTIC VERSION: Minimal wrapper for zero-padded FFT engine
// Removes all DRFM/coefficient control complexity for clean testing
// ============================================================================
`timescale 1ns/1ps
`default_nettype none

module rfnoc_block_clutter #(
  parameter [9:0] THIS_PORTID = 10'd0,
  parameter       CHDR_W      = 64,
  parameter [5:0] MTU         = 10
)(
  // RFNoC Framework Clocks and Resets
  input  wire                   rfnoc_chdr_clk,
  input  wire                   rfnoc_ctrl_clk,
  input  wire                   ce_clk,

  // RFNoC Backend Interface
  input  wire [511:0]           rfnoc_core_config,
  output wire [511:0]           rfnoc_core_status,

  // AXIS-CHDR Input Ports (from framework)
  input  wire [CHDR_W-1:0]      s_rfnoc_chdr_tdata,
  input  wire                   s_rfnoc_chdr_tlast,
  input  wire                   s_rfnoc_chdr_tvalid,
  output wire                   s_rfnoc_chdr_tready,

  // AXIS-CHDR Output Ports (to framework)
  output wire [CHDR_W-1:0]      m_rfnoc_chdr_tdata,
  output wire                   m_rfnoc_chdr_tlast,
  output wire                   m_rfnoc_chdr_tvalid,
  input  wire                   m_rfnoc_chdr_tready,

  // AXIS-Ctrl Input Port (from framework)
  input  wire [31:0]            s_rfnoc_ctrl_tdata,
  input  wire                   s_rfnoc_ctrl_tlast,
  input  wire                   s_rfnoc_ctrl_tvalid,
  output wire                   s_rfnoc_ctrl_tready,

  // AXIS-Ctrl Output Port (to framework)
  output wire [31:0]            m_rfnoc_ctrl_tdata,
  output wire                   m_rfnoc_ctrl_tlast,
  output wire                   m_rfnoc_ctrl_tvalid,
  input  wire                   m_rfnoc_ctrl_tready
);

  //---------------------------------------------------------------------------
  // NoC Shell Signals
  //---------------------------------------------------------------------------
  wire               ctrlport_clk;
  wire               ctrlport_rst;
  wire               axis_data_clk;     // 200 MHz data processing clock
  wire               axis_data_rst;

  wire               m_ctrlport_req_wr;
  wire               m_ctrlport_req_rd;
  wire [19:0]        m_ctrlport_req_addr;
  wire [31:0]        m_ctrlport_req_data;
  reg                m_ctrlport_resp_ack;
  reg [31:0]         m_ctrlport_resp_data;

  // Payload streams - 64-bit I/Q data
  wire [63:0]        m_in_payload_tdata;
  wire [0:0]         m_in_payload_tkeep;
  wire               m_in_payload_tlast;
  wire               m_in_payload_tvalid;
  wire               m_in_payload_tready;

  // Context streams (pass-through)
  wire [CHDR_W-1:0]  m_in_context_tdata;
  wire [3:0]         m_in_context_tuser;
  wire               m_in_context_tlast;
  wire               m_in_context_tvalid;
  wire               m_in_context_tready;

  wire [63:0]        s_out_payload_tdata;
  wire [0:0]         s_out_payload_tkeep;
  wire               s_out_payload_tlast;
  wire               s_out_payload_tvalid;
  wire               s_out_payload_tready;

  wire [CHDR_W-1:0]  s_out_context_tdata;
  wire [3:0]         s_out_context_tuser;
  wire               s_out_context_tlast;
  wire               s_out_context_tvalid;
  wire               s_out_context_tready;

  //---------------------------------------------------------------------------
  // NoC Shell Instance
  //---------------------------------------------------------------------------
  noc_shell_rfnoc_clutter #(
    .THIS_PORTID(THIS_PORTID),
    .CHDR_W(CHDR_W),
    .MTU(MTU)
  ) noc_shell_i (
    .rfnoc_chdr_clk(rfnoc_chdr_clk),
    .rfnoc_ctrl_clk(rfnoc_ctrl_clk),
    .ce_clk(ce_clk),
    .rfnoc_chdr_rst(),
    .rfnoc_ctrl_rst(),
    .ce_rst(),

    .s_rfnoc_chdr_tdata(s_rfnoc_chdr_tdata),
    .s_rfnoc_chdr_tlast(s_rfnoc_chdr_tlast),
    .s_rfnoc_chdr_tvalid(s_rfnoc_chdr_tvalid),
    .s_rfnoc_chdr_tready(s_rfnoc_chdr_tready),

    .m_rfnoc_chdr_tdata(m_rfnoc_chdr_tdata),
    .m_rfnoc_chdr_tlast(m_rfnoc_chdr_tlast),
    .m_rfnoc_chdr_tvalid(m_rfnoc_chdr_tvalid),
    .m_rfnoc_chdr_tready(m_rfnoc_chdr_tready),

    .s_rfnoc_ctrl_tdata(s_rfnoc_ctrl_tdata),
    .s_rfnoc_ctrl_tlast(s_rfnoc_ctrl_tlast),
    .s_rfnoc_ctrl_tvalid(s_rfnoc_ctrl_tvalid),
    .s_rfnoc_ctrl_tready(s_rfnoc_ctrl_tready),

    .m_rfnoc_ctrl_tdata(m_rfnoc_ctrl_tdata),
    .m_rfnoc_ctrl_tlast(m_rfnoc_ctrl_tlast),
    .m_rfnoc_ctrl_tvalid(m_rfnoc_ctrl_tvalid),
    .m_rfnoc_ctrl_tready(m_rfnoc_ctrl_tready),

    .ctrlport_clk(ctrlport_clk),
    .ctrlport_rst(ctrlport_rst),
    .m_ctrlport_req_wr(m_ctrlport_req_wr),
    .m_ctrlport_req_rd(m_ctrlport_req_rd),
    .m_ctrlport_req_addr(m_ctrlport_req_addr),
    .m_ctrlport_req_data(m_ctrlport_req_data),
    .m_ctrlport_resp_ack(m_ctrlport_resp_ack),
    .m_ctrlport_resp_data(m_ctrlport_resp_data),

    .axis_data_clk(axis_data_clk),
    .axis_data_rst(axis_data_rst),
    .m_in_payload_tdata(m_in_payload_tdata),
    .m_in_payload_tkeep(m_in_payload_tkeep),
    .m_in_payload_tlast(m_in_payload_tlast),
    .m_in_payload_tvalid(m_in_payload_tvalid),
    .m_in_payload_tready(m_in_payload_tready),

    .m_in_context_tdata(m_in_context_tdata),
    .m_in_context_tuser(m_in_context_tuser),
    .m_in_context_tlast(m_in_context_tlast),
    .m_in_context_tvalid(m_in_context_tvalid),
    .m_in_context_tready(m_in_context_tready),

    .s_out_payload_tdata(s_out_payload_tdata),
    .s_out_payload_tkeep(s_out_payload_tkeep),
    .s_out_payload_tlast(s_out_payload_tlast),
    .s_out_payload_tvalid(s_out_payload_tvalid),
    .s_out_payload_tready(s_out_payload_tready),

    .s_out_context_tdata(s_out_context_tdata),
    .s_out_context_tuser(s_out_context_tuser),
    .s_out_context_tlast(s_out_context_tlast),
    .s_out_context_tvalid(s_out_context_tvalid),
    .s_out_context_tready(s_out_context_tready),

    .rfnoc_core_config(rfnoc_core_config),
    .rfnoc_core_status(rfnoc_core_status)
  );

  //============================================================================
  // SIMPLIFIED REGISTER MAP
  // Only essential control registers for diagnostic operation
  //============================================================================
  
  localparam [19:0] REG_ENABLE               = 20'h00080;  // Main enable
  localparam [19:0] REG_STATUS               = 20'h00084;  // Status readback
  localparam [19:0] REG_FRAME_COUNT          = 20'h00088;  // Frames processed
  localparam [19:0] REG_FSM_STATE            = 20'h0008C;  // FSM state debug
  localparam [19:0] REG_DEBUG_WRITE_CNT      = 20'h00090;  // Buffer write_count
  localparam [19:0] REG_DEBUG_FLAGS          = 20'h00094;  // input_ready, fft_configured, enable
  localparam [19:0] REG_DEBUG_TOTAL_SAMPLES  = 20'h00098;  // ✅ NEW: Total samples ever received
  
  // Control registers (ctrlport_clk domain)
  reg        fft_enable;

  // Status from FFT engine (axis_data_clk domain)
  wire        spectrum_ready;
  wire [31:0] debug_fft_samples;
  wire [7:0]  debug_fft_state;
  wire [15:0] debug_write_count;
  wire        debug_input_ready;
  wire        debug_fft_configured;
  wire [31:0] debug_total_input_samples;  // ✅ NEW

  //============================================================================
  // CTRLPORT INTERFACE - Simplified
  //============================================================================
  always @(posedge ctrlport_clk) begin
    if (ctrlport_rst) begin
      fft_enable <= 0;
      m_ctrlport_resp_ack <= 1'b0;
      m_ctrlport_resp_data <= 32'h0;
    end else begin
      m_ctrlport_resp_ack <= 1'b0;
      
      // ===== WRITE OPERATIONS =====
      if (m_ctrlport_req_wr) begin
        case (m_ctrlport_req_addr)
          REG_ENABLE: begin
            fft_enable <= m_ctrlport_req_data[0];
            m_ctrlport_resp_ack <= 1'b1;
          end
          default: begin
            m_ctrlport_resp_ack <= 1'b0;
          end
        endcase
        
      // ===== READ OPERATIONS =====
      end else if (m_ctrlport_req_rd) begin
        case (m_ctrlport_req_addr)
          REG_ENABLE:               m_ctrlport_resp_data <= {31'b0, fft_enable};
          REG_STATUS:               m_ctrlport_resp_data <= {31'b0, spectrum_ready};
          REG_FRAME_COUNT:          m_ctrlport_resp_data <= debug_fft_samples_sync[2];
          REG_FSM_STATE:            m_ctrlport_resp_data <= {24'b0, debug_fft_state_sync[2]};
          REG_DEBUG_WRITE_CNT:      m_ctrlport_resp_data <= {16'b0, debug_write_count_sync[2]};
          REG_DEBUG_FLAGS:          m_ctrlport_resp_data <= {29'b0, debug_flags_sync[2]};
          REG_DEBUG_TOTAL_SAMPLES:  m_ctrlport_resp_data <= debug_total_samples_sync[2];  // ✅ NEW
          default:                  m_ctrlport_resp_data <= 32'h0;
        endcase
        m_ctrlport_resp_ack <= 1'b1;
      end
    end
  end

  //============================================================================
  // CLOCK DOMAIN CROSSING: ctrlport_clk → axis_data_clk
  //============================================================================
  
  // Enable signal synchronizer (3-stage for metastability protection)
  (* ASYNC_REG = "TRUE" *) reg [2:0] fft_enable_sync;
  
  always @(posedge axis_data_clk) begin
    if (axis_data_rst) begin
      fft_enable_sync <= 3'b0;
    end else begin
      fft_enable_sync <= {fft_enable_sync[1:0], fft_enable};
    end
  end

  //============================================================================
  // CLOCK DOMAIN CROSSING: axis_data_clk → ctrlport_clk
  //============================================================================
  
  // Debug signals synchronizer (3-stage)
  (* ASYNC_REG = "TRUE" *) reg [31:0] debug_fft_samples_sync [0:2];
  (* ASYNC_REG = "TRUE" *) reg [7:0]  debug_fft_state_sync [0:2];
  (* ASYNC_REG = "TRUE" *) reg [15:0] debug_write_count_sync [0:2];
  (* ASYNC_REG = "TRUE" *) reg [2:0]  debug_flags_sync [0:2];  // {fft_configured, input_ready, enable_sync[2]}
  (* ASYNC_REG = "TRUE" *) reg [31:0] debug_total_samples_sync [0:2];  // ✅ NEW
  
  always @(posedge ctrlport_clk) begin
    if (ctrlport_rst) begin
      debug_fft_samples_sync[0] <= 0;
      debug_fft_samples_sync[1] <= 0;
      debug_fft_samples_sync[2] <= 0;
      debug_fft_state_sync[0] <= 0;
      debug_fft_state_sync[1] <= 0;
      debug_fft_state_sync[2] <= 0;
      debug_write_count_sync[0] <= 0;
      debug_write_count_sync[1] <= 0;
      debug_write_count_sync[2] <= 0;
      debug_flags_sync[0] <= 0;
      debug_flags_sync[1] <= 0;
      debug_flags_sync[2] <= 0;
      debug_total_samples_sync[0] <= 0;  // ✅ NEW
      debug_total_samples_sync[1] <= 0;
      debug_total_samples_sync[2] <= 0;
    end else begin
      debug_fft_samples_sync[0] <= debug_fft_samples;
      debug_fft_samples_sync[1] <= debug_fft_samples_sync[0];
      debug_fft_samples_sync[2] <= debug_fft_samples_sync[1];
      
      debug_fft_state_sync[0] <= debug_fft_state;
      debug_fft_state_sync[1] <= debug_fft_state_sync[0];
      debug_fft_state_sync[2] <= debug_fft_state_sync[1];
      
      debug_write_count_sync[0] <= debug_write_count;
      debug_write_count_sync[1] <= debug_write_count_sync[0];
      debug_write_count_sync[2] <= debug_write_count_sync[1];
      
      debug_flags_sync[0] <= {debug_fft_configured, debug_input_ready, fft_enable_sync[2]};
      debug_flags_sync[1] <= debug_flags_sync[0];
      debug_flags_sync[2] <= debug_flags_sync[1];
      
      debug_total_samples_sync[0] <= debug_total_input_samples;  // ✅ NEW
      debug_total_samples_sync[1] <= debug_total_samples_sync[0];
      debug_total_samples_sync[2] <= debug_total_samples_sync[1];
    end
  end

  //============================================================================
  // 🔥 DIAGNOSTIC BYPASS MODE - SKIP FFT COMPLETELY
  // Test if Radio RX → Radio TX path works WITHOUT FFT processing
  //============================================================================
  
  //`define BYPASS_FFT_FOR_TESTING  // ⚠️ DISABLED - Normal FFT mode active
  
  `ifdef BYPASS_FFT_FOR_TESTING
    //==========================================================================
    // ===== BYPASS: Direct passthrough Radio RX → Radio TX =====
    // No FFT, no FIFO — pure wire passthrough for routing diagnostics
    //==========================================================================
    
    // Fake debug outputs for bypass mode
    assign spectrum_ready = 1'b1;
    assign debug_fft_samples = 32'hDEADBEEF;  // Magic value indicates bypass
    assign debug_fft_state = 8'hFF;           // 0xFF = bypass active
    
    // Monitor bypass data flow
    always @(posedge axis_data_clk) begin
      if (m_in_payload_tvalid && m_in_payload_tready) begin
        $display("[%t] 🔄 BYPASS: RX→TX data=0x%08X (I=%d, Q=%d)", 
                 $time, m_in_payload_tdata[47:16], 
                 $signed(m_in_payload_tdata[31:16]), 
                 $signed(m_in_payload_tdata[47:32]));
      end
    end
    
  `else
    //==========================================================================
    // ===== NORMAL MODE: Full FFT + FIFO pipeline =====
    //==========================================================================
    wire [15:0] fft_output_i;
    wire [15:0] fft_output_q;
    wire        fft_output_valid;
    wire        fft_output_tlast;
    wire        fft_input_ready;
    wire        fft_output_ready;  // Backpressure from output FIFO
    
    clutter_fft_engine #(
      .FFT_SIZE_LOG2(13),    // 8192-point FFT
      .DATA_WIDTH(16),       // SC16 format
      .VALID_SAMPLES(4096)   // Zero-pad from 4096 to 8192
    ) fft_engine_i (
      .clk              (axis_data_clk),
      .reset            (axis_data_rst),
      .enable           (fft_enable_sync[2]),
      
      // Input from RFNoC framework
      .input_signal_i   (m_in_payload_tdata[31:16]),   // I in upper 16 bits
      .input_signal_q   (m_in_payload_tdata[47:32]),   // Q in next 16 bits
      .input_valid      (m_in_payload_tvalid),
      .input_ready      (fft_input_ready),
      
      // Output to small buffer FIFO
      .clutter_i_out    (fft_output_i),
      .clutter_q_out    (fft_output_q),
      .clutter_valid    (fft_output_valid),
      .output_tlast     (fft_output_tlast),
      .output_ready     (fft_output_ready),  // Backpressure from FIFO
      
      // Status & Debug
      .spectrum_ready              (spectrum_ready),
      .debug_fft_samples           (debug_fft_samples),
      .debug_fft_state             (debug_fft_state),
      .debug_write_count           (debug_write_count),
      .debug_input_ready           (debug_input_ready),
      .debug_fft_configured        (debug_fft_configured),
      .debug_total_input_samples   (debug_total_input_samples)  // ✅ NEW
    );
    
    //==========================================================================
    // OUTPUT FIFO (512 samples = ~10μs @ 50 MHz)
    // Decouples FFT output from Radio TX backpressure
    //==========================================================================
    
    wire [31:0] fifo_output_data;
    wire        fifo_output_valid;
    wire        fifo_output_tlast;
    wire        fifo_output_ready;
    
    // Simple synchronous FIFO using Xilinx primitives
    reg [31:0]  output_fifo [0:511];  // 512 x 32-bit (I+Q)
    reg [8:0]   fifo_wr_ptr;
    reg [8:0]   fifo_rd_ptr;
    reg [9:0]   fifo_count;
    reg         fifo_tlast_mem [0:511];
    
    wire        fifo_empty = (fifo_count == 0);
    wire        fifo_full = (fifo_count >= 510);  // Leave 2 slots margin
    
    // Write side (from FFT)
    assign fft_output_ready = !fifo_full;
    
    always @(posedge axis_data_clk) begin
      if (axis_data_rst) begin
        fifo_wr_ptr <= 0;
        fifo_rd_ptr <= 0;
        fifo_count <= 0;
      end else begin
        // Write operation
        if (fft_output_valid && fft_output_ready) begin
          output_fifo[fifo_wr_ptr] <= {fft_output_q, fft_output_i};
          fifo_tlast_mem[fifo_wr_ptr] <= fft_output_tlast;
          fifo_wr_ptr <= fifo_wr_ptr + 1;
        end
        
        // Read operation
        if (fifo_output_valid && fifo_output_ready && !fifo_empty) begin
          fifo_rd_ptr <= fifo_rd_ptr + 1;
        end
        
        // Update count
        case ({(fft_output_valid && fft_output_ready), 
               (fifo_output_valid && fifo_output_ready && !fifo_empty)})
          2'b10: fifo_count <= fifo_count + 1;  // Write only
          2'b01: fifo_count <= fifo_count - 1;  // Read only
          default: fifo_count <= fifo_count;     // Both or neither
        endcase
      end
    end
    
    // Read side (to NoC Shell)
    assign fifo_output_data = output_fifo[fifo_rd_ptr];
    assign fifo_output_tlast = fifo_tlast_mem[fifo_rd_ptr];
    assign fifo_output_valid = !fifo_empty;
    assign fifo_output_ready = s_out_payload_tready;
  `endif

  //============================================================================
  // BACKPRESSURE MANAGEMENT & OUTPUT ROUTING
  // Critical: Properly propagate ready signals through the pipeline
  //============================================================================
  
  `ifdef BYPASS_FFT_FOR_TESTING
    // ===== BYPASS MODE: Direct Radio RX → Radio TX =====
    assign m_in_payload_tready = s_out_payload_tready;  // Direct backpressure
    
    // Output: Direct passthrough from input (extract I/Q from CHDR)
    wire [15:0] bypass_i = m_in_payload_tdata[31:16];
    wire [15:0] bypass_q = m_in_payload_tdata[47:32];
    
    assign s_out_payload_tdata = {16'b0, bypass_q, bypass_i, 16'b0};
    assign s_out_payload_tkeep = 1'b1;
    assign s_out_payload_tvalid = m_in_payload_tvalid;
    assign s_out_payload_tlast = m_in_payload_tlast;
    
  `else
    // ===== NORMAL MODE: FFT → FIFO → Output =====
    assign m_in_payload_tready = fft_input_ready;
    
    // Output data path: Map FIFO output to CHDR format
    assign s_out_payload_tdata = {16'b0, fifo_output_data[31:16], fifo_output_data[15:0], 16'b0};
    assign s_out_payload_tkeep = 1'b1;
    assign s_out_payload_tvalid = fifo_output_valid;
    assign s_out_payload_tlast = fifo_output_tlast;
  `endif

  //============================================================================
  // CONTEXT STREAM MANAGEMENT
  // 🔥 CRITICAL FIX: Drop context packets when output has no payload!
  // 
  // Problem: FFT buffers 4096 samples before producing output (~82μs).
  //          During this time, context packets arrive but have NO matching payload.
  //          NoC Shell REQUIRES context/payload synchronization.
  //          Unpaired context packets BLOCK the entire data path!
  //
  // Solution: Only forward context when output payload exists (s_out_payload_tvalid).
  //           Drop context packets when FFT has no output yet (accept but don't forward).
  //============================================================================
  
  `ifndef BYPASS_FFT_FOR_TESTING
    // NORMAL mode: Gate context with output payload validity
    assign s_out_context_tdata = m_in_context_tdata;
    assign s_out_context_tuser = m_in_context_tuser;
    assign s_out_context_tlast = m_in_context_tlast;
    assign s_out_context_tvalid = s_out_payload_tvalid & m_in_context_tvalid;  // 🔥 Only when payload exists!
    assign m_in_context_tready = 1'b1;  // 🔥 Always accept (drop when no matching payload)
  `else
    // BYPASS mode: Direct pass-through
    assign s_out_context_tdata = m_in_context_tdata;
    assign s_out_context_tuser = m_in_context_tuser;
    assign s_out_context_tlast = m_in_context_tlast;
    assign s_out_context_tvalid = m_in_context_tvalid;
    assign m_in_context_tready = s_out_context_tready;
  `endif

  //============================================================================
  // DEBUG MONITORING
  //============================================================================
  
  `ifndef BYPASS_FFT_FOR_TESTING
    // Monitor backpressure and FIFO events (NORMAL mode only)
    always @(posedge axis_data_clk) begin
      if (fft_output_valid && !fft_output_ready) begin
        $display("[%t] ⚠️ OUTPUT FIFO FULL: FFT blocked, count=%0d", $time, fifo_count);
      end
      
      if (fifo_output_valid && !fifo_output_ready) begin
        $display("[%t] ⚠️ DOWNSTREAM BACKPRESSURE: NoC Shell not ready, count=%0d", $time, fifo_count);
      end
      
      if (m_in_payload_tvalid && !m_in_payload_tready) begin
        $display("[%t] ⚠️ INPUT BACKPRESSURE: NoC Shell valid but FFT not ready!", $time);
      end
      
      if (fifo_count > 480) begin
        $display("[%t] ⚠️ FIFO ALMOST FULL: count=%0d/512", $time, fifo_count);
      end
    end
  `endif

endmodule

`default_nettype wire
