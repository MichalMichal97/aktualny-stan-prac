// clutter_fft_engine_simple.v - Simplified Zero-Padded FFT Engine
// ============================================================================
// DIAGNOSTIC VERSION: Minimal, robust FFT pipeline for troubleshooting
// Architecture: Ping-Pong BRAM → Zero-Padding FSM → Forward FFT → Output
// NO IFFT, NO spectral multiplication - just clean FFT operation
// ============================================================================
`timescale 1ns/1ps
`default_nettype none

module clutter_fft_engine #(
  parameter FFT_SIZE_LOG2 = 13,        // 8192-point FFT
  parameter DATA_WIDTH = 16,           // SC16 format (16-bit I/Q)
  parameter VALID_SAMPLES = 4096       // Number of valid input samples
)(
  // Clock and Reset
  input  wire                    clk,
  input  wire                    reset,
  input  wire                    enable,
  
  // ===== INPUT SIGNAL (AXI-Stream slave) =====
  input  wire [DATA_WIDTH-1:0]  input_signal_i,
  input  wire [DATA_WIDTH-1:0]  input_signal_q,
  input  wire                   input_valid,
  output wire                   input_ready,

  // ===== OUTPUT SIGNAL (AXI-Stream master from FFT) =====
  output wire [DATA_WIDTH-1:0]  clutter_i_out,
  output wire [DATA_WIDTH-1:0]  clutter_q_out,
  output wire                   clutter_valid,
  output wire                   output_tlast,
  input  wire                   output_ready,
  
  // ===== STATUS & DEBUG =====
  output wire                   spectrum_ready,
  output wire [31:0]            debug_fft_samples,
  output wire [7:0]             debug_fft_state,
  
  // ===== EXTENDED DEBUG (for diagnosing stuck FSM) =====
  output wire [15:0]            debug_write_count,
  output wire                   debug_input_ready,
  output wire                   debug_fft_configured,
  output wire [31:0]            debug_total_input_samples  // ✅ NEW: Lifetime input sample counter
);

  localparam FFT_SIZE = (1 << FFT_SIZE_LOG2);  // 8192
  localparam RAM_DEPTH = FFT_SIZE;              // 8192 samples per buffer

  //============================================================================
  // FORWARD DECLARATIONS
  //============================================================================
  // Flag indicating FFT read cycle is complete (used by Buffer FSM)
  reg fft_read_complete;

  //============================================================================
  // PING-PONG BUFFER STATE MACHINE
  // Manages two BRAM buffers: while one fills from input, the other
  // is being read out to feed the FFT (with zero-padding)
  //============================================================================
  
  // Ping-Pong Buffer State
  localparam STATE_IDLE         = 3'b000;
  localparam STATE_FILL_PING    = 3'b001;
  localparam STATE_FILL_PONG    = 3'b010;
  localparam STATE_READ_PING    = 3'b011;
  localparam STATE_READ_PONG    = 3'b100;
  
  reg [2:0] buffer_state;
  reg [FFT_SIZE_LOG2-1:0] write_addr;      // Write address counter
  reg [FFT_SIZE_LOG2-1:0] read_addr;       // Read address counter
  reg [FFT_SIZE_LOG2-1:0] write_count;     // Number of samples written to current buffer
  reg [15:0] idle_timeout_counter;         // Counts cycles without input_valid
  
  // Buffer swap conditions:
  // TYLKO pełny buffer (VALID_SAMPLES) jest akceptowany
  // Timeout służy do wykrycia deadlock i restartu bufora (nie akceptacji częściowych)
  localparam IDLE_TIMEOUT_THRESHOLD = 5000;    // ~100μs @ 50 MHz (dłuższy dla bezpieczeństwa)
  localparam MIN_SAMPLES_FOR_TIMEOUT = 100;    // Wykryj deadlock tylko jeśli są JAKIEŚ dane
  
  wire buffer_full = (write_count >= VALID_SAMPLES - 1);
  wire buffer_deadlock = (idle_timeout_counter >= IDLE_TIMEOUT_THRESHOLD) && (write_count >= MIN_SAMPLES_FOR_TIMEOUT);
  wire buffer_swap_ready = buffer_full;  // TYLKO pełny buffer startuje FFT
  
  //============================================================================
  // DUAL-PORT BLOCK RAM (Ping Buffer)
  // Port A: Write from input stream
  // Port B: Read to FFT engine
  //============================================================================
  (* ram_style = "block" *)
  reg [31:0] buffer_ping [0:RAM_DEPTH-1];
  
  reg [31:0] buffer_ping_read_data;
  reg        buffer_ping_write_en;
  
  always @(posedge clk) begin
    // Write Port (Port A)
    if (buffer_ping_write_en) begin
      buffer_ping[write_addr] <= {input_signal_q, input_signal_i};
    end
    
    // Read Port (Port B) - synchronous read with registered output
    buffer_ping_read_data <= buffer_ping[read_addr];
  end
  
  //============================================================================
  // DUAL-PORT BLOCK RAM (Pong Buffer)
  // Port A: Write from input stream
  // Port B: Read to FFT engine
  //============================================================================
  (* ram_style = "block" *)
  reg [31:0] buffer_pong [0:RAM_DEPTH-1];
  
  reg [31:0] buffer_pong_read_data;
  reg        buffer_pong_write_en;
  
  always @(posedge clk) begin
    // Write Port (Port A)
    if (buffer_pong_write_en) begin
      buffer_pong[write_addr] <= {input_signal_q, input_signal_i};
    end
    
    // Read Port (Port B) - synchronous read with registered output
    buffer_pong_read_data <= buffer_pong[read_addr];
  end
  
  //============================================================================
  // PING-PONG BUFFER CONTROL FSM
  // Orchestrates buffer filling and reading cycles
  //============================================================================
  
  always @(posedge clk) begin
    if (reset) begin
      buffer_state <= STATE_IDLE;
      write_addr <= 0;
      write_count <= 0;
      buffer_ping_write_en <= 0;
      buffer_pong_write_en <= 0;
      idle_timeout_counter <= 0;
      
    end else begin
      
      // Default: disable writes
      buffer_ping_write_en <= 0;
      buffer_pong_write_en <= 0;
      
      // Update idle timeout counter
      if (input_valid && input_ready) begin
        idle_timeout_counter <= 0;  // Reset on valid data transfer
      end else if (buffer_state == STATE_FILL_PING || buffer_state == STATE_FILL_PONG) begin
        if (idle_timeout_counter < IDLE_TIMEOUT_THRESHOLD + 100) begin
          idle_timeout_counter <= idle_timeout_counter + 1;
        end
      end else begin
        idle_timeout_counter <= 0;  // Reset in read states
      end
      
      // ⚠️ CRITICAL: Gdy enable=0, zatrzymaj FSM natychmiast
      if (!enable) begin
        buffer_state <= STATE_IDLE;
        write_addr <= 0;
        write_count <= 0;
        idle_timeout_counter <= 0;
        
      end else begin
        // enable=1, FSM działa normalnie
        case (buffer_state)
        
        // ===== IDLE: Wait for enable (auto-advance to FILL_PING) =====
        STATE_IDLE: begin
          // Jesteśmy tutaj TYLKO gdy enable=1, więc od razu startuj
          buffer_state <= STATE_FILL_PING;
          write_addr <= 0;
          write_count <= 0;
          $display("[%t] 🟢 BUFFER FSM: IDLE → FILL_PING (enable=1)", $time);
        end
        
        // ===== FILL_PING: Write incoming data to Ping buffer =====
        STATE_FILL_PING: begin
          if (input_valid && input_ready) begin
            buffer_ping_write_en <= 1;
            write_addr <= write_addr + 1;
            write_count <= write_count + 1;
          end
          
          // Check for deadlock (Radio stopped sending)
          if (buffer_deadlock) begin
            // ⚠️ DEADLOCK DETECTED: Reset buffer and try again
            buffer_state <= STATE_FILL_PING;  // Stay in FILL, restart from beginning
            write_addr <= 0;
            write_count <= 0;
            idle_timeout_counter <= 0;
            $display("[%t] 🔴 DEADLOCK: Discarding %0d partial samples, restarting buffer fill", 
                     $time, write_count);
          end
          // Transition ONLY when buffer is full (4096 samples)
          else if (buffer_swap_ready) begin
            buffer_state <= STATE_READ_PING;
            write_addr <= 0;
            write_count <= 0;
            idle_timeout_counter <= 0;
            $display("[%t] 🟢 BUFFER FSM: FILL_PING → READ_PING (full buffer: %0d samples)", $time, VALID_SAMPLES);
          end
        end
        
        // ===== READ_PING: FFT reads from Ping, start filling Pong =====
        STATE_READ_PING: begin
          // While FFT reads Ping, fill Pong
          if (input_valid && input_ready) begin
            buffer_pong_write_en <= 1;
            write_addr <= write_addr + 1;
            
            if (write_count < VALID_SAMPLES - 1) begin
              write_count <= write_count + 1;
            end
          end
          
          // When FFT finishes reading Ping, switch to reading Pong
          if (fft_read_complete) begin
            buffer_state <= STATE_READ_PONG;
            write_addr <= 0;
            write_count <= 0;
            $display("[%t] 🟢 BUFFER FSM: READ_PING → READ_PONG", $time);
          end
        end
        
        // ===== FILL_PONG: Write incoming data to Pong buffer =====
        STATE_FILL_PONG: begin
          if (input_valid && input_ready) begin
            buffer_pong_write_en <= 1;
            write_addr <= write_addr + 1;
            write_count <= write_count + 1;
          end
          
          // Check for deadlock (Radio stopped sending)
          if (buffer_deadlock) begin
            // ⚠️ DEADLOCK DETECTED: Reset buffer and try again
            buffer_state <= STATE_FILL_PONG;  // Stay in FILL, restart from beginning
            write_addr <= 0;
            write_count <= 0;
            idle_timeout_counter <= 0;
            $display("[%t] 🔴 DEADLOCK: Discarding %0d partial samples, restarting buffer fill", 
                     $time, write_count);
          end
          // Transition ONLY when buffer is full (4096 samples)
          else if (buffer_swap_ready) begin
            buffer_state <= STATE_READ_PONG;
            write_addr <= 0;
            write_count <= 0;
            idle_timeout_counter <= 0;
            $display("[%t] 🟢 BUFFER FSM: FILL_PONG → READ_PONG (full buffer: %0d samples)", $time, VALID_SAMPLES);
          end
        end
        
        // ===== READ_PONG: FFT reads from Pong, start filling Ping =====
        STATE_READ_PONG: begin
          // While FFT reads Pong, fill Ping
          if (input_valid && input_ready) begin
            buffer_ping_write_en <= 1;
            write_addr <= write_addr + 1;
            
            if (write_count < VALID_SAMPLES - 1) begin
              write_count <= write_count + 1;
            end
          end
          
          // When FFT finishes reading Pong, switch to reading Ping
          if (fft_read_complete) begin
            buffer_state <= STATE_READ_PING;
            write_addr <= 0;
            write_count <= 0;
            $display("[%t] 🟢 BUFFER FSM: READ_PONG → READ_PING", $time);
          end
        end
        
        default: buffer_state <= STATE_IDLE;
        endcase
      end  // end else (enable=1)
    end  // end else (not reset)
  end  // end always
  
  // Input ready: Accept data when in filling states
  assign input_ready = enable && (
    (buffer_state == STATE_FILL_PING) ||
    (buffer_state == STATE_FILL_PONG) ||
    (buffer_state == STATE_READ_PING) ||
    (buffer_state == STATE_READ_PONG)
  );
  
  //============================================================================
  // ZERO-PADDING FSM
  // Reads from active buffer (Ping or Pong) and sends to FFT with zero-padding
  // States:
  //   - IDLE: Wait for buffer to be ready
  //   - FORWARD_DATA: Send VALID_SAMPLES from buffer to FFT
  //   - PAD_ZEROS: Send (FFT_SIZE - VALID_SAMPLES) zeros to FFT
  //============================================================================
  
  localparam ZP_STATE_IDLE         = 2'b00;
  localparam ZP_STATE_FORWARD_DATA = 2'b01;
  localparam ZP_STATE_PAD_ZEROS    = 2'b10;
  
  reg [1:0] zp_state;
  reg [FFT_SIZE_LOG2-1:0] zp_counter;  // Counts samples sent to FFT (0 to FFT_SIZE-1)
  reg [31:0] frame_count;              // Total frames processed
  reg        fft_configured;            // ✅ Config channel accepted by FFT
  
  // FFT input signals
  wire [31:0] fft_input_data;
  wire        fft_input_valid;
  wire        fft_input_ready;
  wire        fft_input_tlast;
  
  // Select data from active buffer
  wire [31:0] active_buffer_data = (buffer_state == STATE_READ_PING) ? 
                                    buffer_ping_read_data : buffer_pong_read_data;
  
  // Track FFT config acceptance
  always @(posedge clk) begin
    if (reset) begin
      fft_configured <= 0;
    end else if (fft_config_ready) begin
      fft_configured <= 1;  // FFT accepted config, can send data now
      $display("[%t] ✅ FFT CONFIG ACCEPTED - Ready to process data", $time);
    end
  end
  
  always @(posedge clk) begin
    if (reset) begin
      zp_state <= ZP_STATE_IDLE;
      zp_counter <= 0;
      read_addr <= 0;
      frame_count <= 0;
      fft_read_complete <= 0;
      
    end else begin
      // Default
      fft_read_complete <= 0;
      
      case (zp_state)
      
      // ===== IDLE: Wait for buffer ready AND FFT configured =====
      ZP_STATE_IDLE: begin
        if ((buffer_state == STATE_READ_PING || buffer_state == STATE_READ_PONG) && 
            fft_input_ready && fft_configured) begin  // ✅ Added fft_configured check
          zp_state <= ZP_STATE_FORWARD_DATA;
          zp_counter <= 0;
          read_addr <= 1;  // ✅ Pre-fetch addr 1 so addr 0 data is ready in next cycle
          $display("[%t] 🔵 ZERO-PAD FSM: IDLE → FORWARD_DATA", $time);
        end
      end
      
      // ===== FORWARD_DATA: Read from buffer and send to FFT =====
      ZP_STATE_FORWARD_DATA: begin
        if (fft_input_valid && fft_input_ready) begin
          zp_counter <= zp_counter + 1;
          
          // Increment read address with 1-cycle BRAM latency compensation
          // read_addr is always 1 ahead: when sending sample N, we fetch N+1
          if (zp_counter < VALID_SAMPLES - 2) begin
            read_addr <= read_addr + 1;
          end else begin
            // About to send last valid sample, transition to zero-padding
            zp_state <= ZP_STATE_PAD_ZEROS;
            $display("[%t] 🔵 ZERO-PAD FSM: FORWARD_DATA → PAD_ZEROS (sent %0d valid samples)", 
                     $time, VALID_SAMPLES);
          end
        end
      end
      
      // ===== PAD_ZEROS: Send zeros to FFT =====
      ZP_STATE_PAD_ZEROS: begin
        if (fft_input_valid && fft_input_ready) begin
          zp_counter <= zp_counter + 1;
          
          // Check if this is the last sample (tlast condition)
          if (zp_counter == FFT_SIZE - 1) begin
            zp_state <= ZP_STATE_IDLE;
            fft_read_complete <= 1;
            frame_count <= frame_count + 1;
            $display("[%t] 🔵 ZERO-PAD FSM: PAD_ZEROS → IDLE (frame #%0d complete)", 
                     $time, frame_count + 1);
          end
        end
      end
      
      default: zp_state <= ZP_STATE_IDLE;
      endcase
    end
  end
  
  // Generate FFT input signals
  assign fft_input_data = (zp_state == ZP_STATE_FORWARD_DATA) ? active_buffer_data : 32'h0000_0000;
  assign fft_input_valid = (zp_state == ZP_STATE_FORWARD_DATA || zp_state == ZP_STATE_PAD_ZEROS);
  // ✅ CRITICAL FIX: tlast on sample 8191 (after sending 8192 samples total, counter is at 8191)
  assign fft_input_tlast = (zp_counter == FFT_SIZE - 1) && fft_input_valid;
  
  //============================================================================
  // FORWARD FFT IP CORE (Xilinx xFFT v9.1)
  // Configuration: 8192-point, Pipelined Streaming I/O, Forward transform
  //============================================================================
  
  wire [31:0] fft_output_data;
  wire        fft_output_valid;
  wire        fft_output_tlast;
  
  // ✅ NONREALTIME MODE: FFT IP has internal FIFO and REQUIRES m_axis_data_tready
  // Connect to module's output_ready for proper backpressure handling
  
  wire fft_config_ready;  // Config channel ready from FFT IP
  
  xfft_v9_1_8k forward_fft_ip (
    .aclk(clk),
    .aclken(1'b1),     // Clock enable - always enabled
    .aresetn(~reset),  // Active-low reset (required by Xilinx FFT IP)
    
    // Configuration channel (always forward FFT)
    // ⚠️ CRITICAL: Config must be accepted BEFORE data can flow!
    .s_axis_config_tdata(16'h0001),      // Forward transform
    .s_axis_config_tvalid(1'b1),         // Always trying to configure
    .s_axis_config_tready(fft_config_ready),  // ✅ Monitor when FFT accepts config
    
    // Input data channel
    .s_axis_data_tdata(fft_input_data),
    .s_axis_data_tvalid(fft_input_valid),
    .s_axis_data_tready(fft_input_ready),
    .s_axis_data_tlast(fft_input_tlast),
    
    // Output data channel
    .m_axis_data_tdata(fft_output_data),
    .m_axis_data_tvalid(fft_output_valid),
    .m_axis_data_tready(output_ready),  // ✅ NONREALTIME MODE: MUST connect tready (internal FIFO)
    .m_axis_data_tlast(fft_output_tlast),
    
    // Status channel (required in nonrealtime mode)
    .m_axis_status_tdata(),              // Not used - overflow/invalid indicators
    .m_axis_status_tvalid(),
    .m_axis_status_tready(1'b1),         // Always ready to accept status
    
    // Event signals
    .event_frame_started(),
    .event_tlast_unexpected(),
    .event_tlast_missing(),
    .event_status_channel_halt(),
    .event_data_in_channel_halt(),
    .event_data_out_channel_halt()
  );
  
  //============================================================================
  // OUTPUT ASSIGNMENT
  // Direct connection from FFT output to module output
  //============================================================================
  
  assign clutter_i_out = fft_output_data[15:0];
  assign clutter_q_out = fft_output_data[31:16];
  assign clutter_valid = fft_output_valid;
  assign output_tlast = fft_output_tlast;
  
  //============================================================================
  // STATUS & DEBUG OUTPUTS
  //============================================================================
  
  assign spectrum_ready = (buffer_state != STATE_IDLE);
  assign debug_fft_samples = frame_count;
  assign debug_fft_state = {3'b0, buffer_state, zp_state};
  
  // Extended debug outputs
  assign debug_write_count = write_count;
  assign debug_input_ready = input_ready;
  assign debug_fft_configured = fft_configured;
  
  // ✅ NEW: Lifetime input sample counter (24-bit for timing closure)
  // 24-bit = 16M samples = 335ms @ 50MHz (sufficient for debug)
  (* use_dsp = "yes" *) reg [23:0] total_input_samples;
  
  // Extend to 32-bit for register interface (pad with zeros)
  assign debug_total_input_samples = {8'b0, total_input_samples};
  
  always @(posedge clk) begin
    if (reset) begin
      total_input_samples <= 0;
    end else if (input_valid && input_ready) begin
      total_input_samples <= total_input_samples + 24'd1;
    end
  end
  
  //============================================================================
  // DEBUG MONITORING
  //============================================================================
  
  // Monitor buffer FSM transitions
  always @(posedge clk) begin
    if (input_valid && !input_ready) begin
      $display("[%t] ⚠️ INPUT BACKPRESSURE: state=%b write_count=%0d", 
               $time, buffer_state, write_count);
    end
  end
  
  // Monitor FFT input flow
  always @(posedge clk) begin
    if (fft_input_valid && fft_input_ready) begin
      if (zp_counter % 1000 == 0 || zp_counter > FFT_SIZE - 10) begin
        $display("[%t] 📊 FFT INPUT: state=%s count=%0d/%0d data=0x%08X tlast=%b", 
                 $time, 
                 (zp_state == ZP_STATE_FORWARD_DATA) ? "DATA" : "ZEROS",
                 zp_counter, FFT_SIZE, fft_input_data, fft_input_tlast);
      end
    end
  end
  
  // Monitor FFT output flow
  always @(posedge clk) begin
    if (fft_output_valid && (frame_count < 2)) begin
      $display("[%t] 📤 FFT OUTPUT: data=0x%08X valid=%b tlast=%b", 
               $time, fft_output_data, fft_output_valid, fft_output_tlast);
    end
  end

endmodule

`default_nettype wire
