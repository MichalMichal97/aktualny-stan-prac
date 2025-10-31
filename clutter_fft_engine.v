// clutter_fft_engine_fifo.v - FIFO-based FFT clutter engine
// Simplified architecture using dual FIFO buffers instead of manual ping-pong logic
`timescale 1ns/1ps
`default_nettype none

module clutter_fft_engine #(
  parameter FFT_SIZE_LOG2 = 13,
  parameter DATA_WIDTH = 16,
  parameter TIMING_STAGES = 12
)(
  input  wire                    clk,
  input  wire                    reset,
  input  wire                    enable,
  
  // Control parameters
  input  wire [15:0]            doppler_spread,
  input  wire [15:0]            power_scale,
  input  wire [31:0]            spectral_seed,
  input  wire [31:0]            sample_count,
  
  // INPUT SIGNAL
  input  wire [DATA_WIDTH-1:0]  input_signal_i,
  input  wire [DATA_WIDTH-1:0]  input_signal_q,
  input  wire                   input_valid,
  output wire                   input_ready,

  // COEFFICIENT INTERFACE
  input  wire [15:0]            coeff_write_real,
  input  wire [15:0]            coeff_write_imag,
  input  wire [FFT_SIZE_LOG2-1:0] coeff_write_addr,
  input  wire                   coeff_write_enable,
  input  wire [1:0]             coeff_mode,
  input  wire [31:0]            coeff_update_period,
  input  wire                   coeff_playback_en,

  // OUTPUT SIGNAL
  output wire [DATA_WIDTH-1:0]  clutter_i_out,
  output wire [DATA_WIDTH-1:0]  clutter_q_out,
  output wire                   clutter_valid,
  input  wire                   output_ready,
  output wire                   spectrum_ready,
  output wire                   output_tlast,
  
  // DEBUG
  output wire [31:0]            debug_fft_samples,
  output wire [7:0]             debug_fft_state,
  output wire                   debug_frame_ready
);

  localparam FFT_SIZE = (1 << FFT_SIZE_LOG2);
  localparam NC = FFT_SIZE / 2;

  //============================================================================
  // INPUT FIFO - Automatic buffering with backpressure
  // NOTE: Depth must be >= FFT_SIZE (8192) to hold one complete frame
  // Realtime FFT doesn't backpressure, but we need atomic frame buffering
  //============================================================================
  wire [31:0] fifo_to_fft_data;
  wire        fifo_to_fft_valid;
  wire        fifo_to_fft_ready;
  wire        input_fifo_full;
  wire        input_fifo_empty;
  wire [13:0] input_fifo_count;  // 14 bits for 8192 depth
  
  // ✅ CRITICAL FIX: Internal FIFO ready signal (raw from FIFO, ignores enable)
  wire        input_fifo_ready_internal;

  simple_fifo #(
    .DATA_WIDTH(32),
    .FIFO_DEPTH(8192)  // Must hold full FFT frame
  ) input_fifo_i (
    .clk(clk),
    .rst(reset),
    
    .s_axis_tdata({input_signal_q, input_signal_i}),
    .s_axis_tvalid(input_valid && enable),  // ✅ FIX: Only accept when enabled
    .s_axis_tready(input_fifo_ready_internal),
    
    .m_axis_tdata(fifo_to_fft_data),
    .m_axis_tvalid(fifo_to_fft_valid),
    .m_axis_tready(fifo_to_fft_ready),
    
    .full(input_fifo_full),
    .empty(input_fifo_empty),
    .data_count(input_fifo_count)
  );
  
  // ✅ CRITICAL FIX: Gate input_ready with enable to prevent buffering when disabled
  // When enable=0, we signal "not ready" to upstream (Radio) to stop data flow
  assign input_ready = input_fifo_ready_internal && enable;

  //============================================================================
  // FFT PROCESSING STATE MACHINE
  //============================================================================
  localparam STATE_IDLE = 2'b00;
  localparam STATE_FILL = 2'b01;
  localparam STATE_PROCESS = 2'b10;
  
  reg [1:0] fft_state;
  reg [FFT_SIZE_LOG2-1:0] fft_sample_count;
  reg [31:0] frame_count;
  reg enable_prev;  // ✅ NEW: Track enable transitions
  
  // Forward FFT signals
  wire [31:0] forward_fft_output_data;
  wire        forward_fft_output_valid;
  // wire        forward_fft_output_ready;  // ❌ REMOVED: Not used in realtime mode
  wire        forward_fft_input_ready;
  wire        forward_fft_output_last;
  
  // ✅ FORWARD DECLARE: Inverse FFT signals (needed by FSM)
  wire [31:0] inverse_fft_output_data;
  wire        inverse_fft_output_valid;
  wire        inverse_fft_output_last;
  
  // ✅ CRITICAL FIX: Detect enable rising edge (0→1 transition)
  wire enable_rising = enable && !enable_prev;
  
  // State machine
  always @(posedge clk) begin
    if (reset) begin
      fft_state <= STATE_IDLE;
      fft_sample_count <= 0;
      frame_count <= 0;
      enable_prev <= 0;
    end else begin
      enable_prev <= enable;  // ✅ Track previous enable state
      
      // ✅ RESET state machine on enable rising edge (clear any stale data)
      if (enable_rising) begin
        fft_state <= STATE_IDLE;
        fft_sample_count <= 0;
      end else begin
        case (fft_state)
        
        STATE_IDLE: begin
          // ✅ CRITICAL FIX V2: Increased threshold to 50% of FFT_SIZE (4096 samples)
          // Old threshold (1024 = 12.5%) was too aggressive, causing premature starts
          // New threshold gives more buffering margin before FFT processing
          // With PAYLOAD_FIFO_SIZE = 4096 in noc_shell, this prevents upstream overflow
          // ❗ MUST check enable=1 to prevent premature FSM start!
          if (enable && input_fifo_count >= (FFT_SIZE >> 1)) begin  // 8192/2 = 4096 samples
            fft_state <= STATE_FILL;
            fft_sample_count <= 0;
          end
        end
        
        STATE_FILL: begin
          if (fifo_to_fft_valid && fifo_to_fft_ready && forward_fft_input_ready) begin
            if (fft_sample_count < FFT_SIZE - 1) begin
              fft_sample_count <= fft_sample_count + 1;
            end else begin
              fft_state <= STATE_PROCESS;
              fft_sample_count <= 0;
            end
          end
        end
        
        STATE_PROCESS: begin
          // ✅ CRITICAL FIX: Monitor IFFT completion to return to IDLE
          // Check for last sample from IFFT (indicates frame complete)
          if (inverse_fft_output_valid && inverse_fft_output_last) begin
            fft_state <= STATE_IDLE;
            frame_count <= frame_count + 1;
            $display("[%0t] 🟢 FSM: PROCESS → IDLE (frame #%0d complete)", 
                     $time, frame_count + 1);
          end
        end
        
        default: fft_state <= STATE_IDLE;
      endcase
      end  // ✅ End of else block (for enable_rising check)
    end  // ✅ End of reset else block
  end  // ✅ End of always block

  // ✅ CRITICAL FIX: Backpressure from FFT must propagate to input FIFO
  // Only accept data from FIFO when:
  // 1. State machine is in FILL state
  // 2. Forward FFT is ready to accept data (realtime FFT should be always ready, but check anyway)
  assign fifo_to_fft_ready = (fft_state == STATE_FILL) && forward_fft_input_ready;

  //============================================================================
  // COEFFICIENT MEMORY
  //============================================================================
  (* ram_style = "block" *)
  reg [15:0] internal_coeff_real [0:FFT_SIZE-1];
  (* ram_style = "block" *)
  reg [15:0] internal_coeff_imag [0:FFT_SIZE-1];
  
  reg [FFT_SIZE_LOG2-1:0] coeff_addr_r;
  reg [15:0] coeff_real_r, coeff_imag_r;
  
  integer init_i;
  initial begin
    for (init_i = 0; init_i < FFT_SIZE; init_i = init_i + 1) begin
      internal_coeff_real[init_i] = 16'h7FFF;
      internal_coeff_imag[init_i] = 16'h0000;
    end
  end
  
  always @(posedge clk) begin
    if (coeff_write_enable) begin
      internal_coeff_real[coeff_write_addr] <= coeff_write_real;
      internal_coeff_imag[coeff_write_addr] <= coeff_write_imag;
    end
    coeff_real_r <= internal_coeff_real[coeff_addr_r];
    coeff_imag_r <= internal_coeff_imag[coeff_addr_r];
  end

  //============================================================================
  // FORWARD FFT
  //============================================================================
  wire [31:0] fft_input_data;
  wire fft_input_valid;
  wire fft_input_tlast;
  
  // ✅ CRITICAL FIX: Send ALL 8192 samples, not just first 4096!
  // Zero-padding happens automatically in FFT if needed, but we send full buffer
  assign fft_input_data = fifo_to_fft_data;  // Send all data from FIFO
  assign fft_input_valid = (fft_state == STATE_FILL) && fifo_to_fft_valid && fifo_to_fft_ready && forward_fft_input_ready;
  // tlast must be HIGH when transferring the last sample (count==8191 AND handshake occurs)
  assign fft_input_tlast = fft_input_valid && (fft_sample_count == FFT_SIZE - 1);

  // ✅ REALTIME FFT: No m_axis_data_tready in FPGA, but mock needs it for simulation
  xfft_v9_1_8k  forward_fft_ip (
    .aclk(clk),
    .s_axis_config_tdata(16'h0001),
    .s_axis_config_tvalid(1'b1),
    .s_axis_config_tready(),
    .s_axis_data_tdata(fft_input_data),
    .s_axis_data_tvalid(fft_input_valid),
    .s_axis_data_tready(forward_fft_input_ready),
    .s_axis_data_tlast(fft_input_tlast),
    .m_axis_data_tdata(forward_fft_output_data),
    .m_axis_data_tvalid(forward_fft_output_valid),
   // .m_axis_data_tready(1'b1),  // ✅ SIMULATION FIX: Mock FFT needs this (always ready)
    .m_axis_data_tlast(forward_fft_output_last),
    .event_frame_started(),
    .event_tlast_unexpected(),
    .event_tlast_missing(),
    .event_data_in_channel_halt()
  );

  //============================================================================
  // FORWARD DECLARE IFFT SIGNALS (needed by mult pipeline backpressure)
  //============================================================================
  // wire inverse_fft_input_ready;  // ❌ REMOVED: Not used in realtime mode (always ready)

  //============================================================================
  // SPECTRAL MULTIPLICATION (PIPELINED for 200 MHz timing closure)
  //============================================================================
  
  // ✅ TIMING FIX: 5-stage pipelined multiplier (added BRAM read stage)
  // Stage -1: BRAM address register (timing fix)
  // Stage 0: BRAM read + register FFT output
  // Stage 1: Multiply (use DSP48 slices)
  // Stage 2: Add/Subtract
  // Stage 3: Truncate to 16-bit
  
  reg [FFT_SIZE_LOG2-1:0] mult_counter;
  reg [FFT_SIZE_LOG2-1:0] mult_counter_d1;  // ✅ TIMING FIX: Registered BRAM address
  
  // Pipeline Stage -1: BRAM address pipeline (breaks timing path)
  always @(posedge clk) begin
    if (reset) begin
      mult_counter_d1 <= 0;
    end else begin
      mult_counter_d1 <= mult_counter;  // ✅ Always register address for BRAM
    end
  end
  
  // BRAM read with registered address (timing-safe)
  wire [15:0] coeff_real_bram = internal_coeff_real[mult_counter_d1];
  wire [15:0] coeff_imag_bram = internal_coeff_imag[mult_counter_d1];
  
  // Pipeline Stage 0: Register inputs
  reg signed [15:0] fft_real_s0, fft_imag_s0;
  reg signed [15:0] coeff_real_s0, coeff_imag_s0;
  reg valid_s0;
  reg tlast_s0;
  
  // ✅ CRITICAL FIX: Pipeline stalls when IFFT cannot accept
  // In realtime mode, IFFT always accepts data (no backpressure from output)
  // Pipeline can always advance because realtime FFT has infinite throughput
  wire pipeline_can_advance = 1'b1;  // Always advance in realtime mode
  
  always @(posedge clk) begin
    if (reset) begin
      valid_s0 <= 1'b0;
      mult_counter <= 0;
    end else if (forward_fft_output_valid && pipeline_can_advance) begin
      fft_real_s0 <= forward_fft_output_data[15:0];
      fft_imag_s0 <= forward_fft_output_data[31:16];
      coeff_real_s0 <= coeff_real_bram;  // ✅ TIMING FIX: Use pre-registered BRAM output
      coeff_imag_s0 <= coeff_imag_bram;  // ✅ TIMING FIX: Use pre-registered BRAM output
      valid_s0 <= 1'b1;
      tlast_s0 <= forward_fft_output_last;
      mult_counter <= (forward_fft_output_last) ? 0 : mult_counter + 1;
    end else if (pipeline_can_advance) begin
      valid_s0 <= 1'b0;
    end
  end
  
  // Pipeline Stage 1: Multiply (DSP48 inference)
  (* use_dsp = "yes" *)
  reg signed [31:0] mult_ac_s1, mult_bd_s1, mult_ad_s1, mult_bc_s1;
  reg valid_s1;
  reg tlast_s1;
  
  always @(posedge clk) begin
    if (reset) begin
      valid_s1 <= 1'b0;
    end else if (pipeline_can_advance) begin
      mult_ac_s1 <= fft_real_s0 * coeff_real_s0;  // DSP48
      mult_bd_s1 <= fft_imag_s0 * coeff_imag_s0;  // DSP48
      mult_ad_s1 <= fft_real_s0 * coeff_imag_s0;  // DSP48
      mult_bc_s1 <= fft_imag_s0 * coeff_real_s0;  // DSP48
      valid_s1 <= valid_s0;
      tlast_s1 <= tlast_s0;
    end
  end
  
  // Pipeline Stage 2: Add/Subtract
  reg signed [31:0] mult_result_real_s2;
  reg signed [31:0] mult_result_imag_s2;
  reg valid_s2;
  reg tlast_s2;
  
  always @(posedge clk) begin
    if (reset) begin
      valid_s2 <= 1'b0;
    end else if (pipeline_can_advance) begin
      mult_result_real_s2 <= mult_ac_s1 - mult_bd_s1;  // (a+jb)*(c+jd) real part
      mult_result_imag_s2 <= mult_ad_s1 + mult_bc_s1;  // (a+jb)*(c+jd) imag part
      valid_s2 <= valid_s1;
      tlast_s2 <= tlast_s1;
    end
  end
  
  // Pipeline Stage 3: Truncate to 16-bit (output stage)
  reg [15:0] mult_out_real_s3;
  reg [15:0] mult_out_imag_s3;
  reg valid_s3;
  reg tlast_s3;
  
  always @(posedge clk) begin
    if (reset) begin
      valid_s3 <= 1'b0;
    end else if (pipeline_can_advance) begin
      mult_out_real_s3 <= mult_result_real_s2[31:16];  // Keep upper 16 bits
      mult_out_imag_s3 <= mult_result_imag_s2[31:16];
      valid_s3 <= valid_s2;
      tlast_s3 <= tlast_s2;
    end
  end
  
  // ✅ CRITICAL FIX V2: Forward FFT backpressure from multiplier pipeline
  // In realtime mode: FFT always produces output, no downstream backpressure needed
  // Pipeline always ready because realtime FFT guarantees infinite throughput
  // assign forward_fft_output_ready = pipeline_can_advance;  // Not used in realtime mode
  
  //============================================================================
  // INVERSE FFT - Forward declarations
  //============================================================================
  wire inverse_fft_input_ready;  // ✅ FFT input tready (tells us when to send data)
  
  // DEBUG: Monitor multiplier stage validity
  always @(posedge clk) begin
    if (valid_s0 && (mult_counter % 2000 == 0)) begin
      $display("[%t] MULT PIPELINE: s0=%b s1=%b s2=%b s3=%b ifft_ready=%b", 
               $time, valid_s0, valid_s1, valid_s2, valid_s3, inverse_fft_input_ready);
    end
  end

  //============================================================================
  // INVERSE FFT
  //============================================================================
  // ✅ Signals declared earlier (lines 109-111) for FSM access
  
  // ✅ TIMING FIX: Use pipelined multiplier output (stage 3)
  // Input to IFFT comes from mult_out_real_s3/imag_s3 (already registered)
  always @(posedge clk) begin
    if (valid_s3 && (mult_counter % 1000 == 0)) begin
      $display("[%t] IFFT INPUT: mult_real=%d mult_imag=%d tlast=%b (realtime - always ready)", 
               $time, mult_out_real_s3, mult_out_imag_s3, tlast_s3);
    end
  end

  // ✅ REALTIME FFT: No m_axis_data_tready in FPGA, but mock needs it for simulation
  xfft_v9_1_8k  inverse_fft_ip (
    .aclk(clk),
    .s_axis_config_tdata(16'h0000),
    .s_axis_config_tvalid(1'b1),
    .s_axis_config_tready(),
    .s_axis_data_tdata({mult_out_imag_s3, mult_out_real_s3}),  // ✅ Use pipelined output
    .s_axis_data_tvalid(valid_s3),                             // ✅ Use pipelined valid
    .s_axis_data_tready(inverse_fft_input_ready),
    .s_axis_data_tlast(tlast_s3),                              // ✅ Use pipelined tlast
    .m_axis_data_tdata(inverse_fft_output_data),
    .m_axis_data_tvalid(inverse_fft_output_valid),
    //.m_axis_data_tready(1'b1),  // ✅ SIMULATION FIX: Mock FFT needs this (always ready)
    .m_axis_data_tlast(inverse_fft_output_last),
    .event_frame_started(),
    .event_tlast_unexpected(),
    .event_tlast_missing(),
    .event_data_in_channel_halt()
  );
  
  // ✅ REMOVED: Old FSM control logic (moved into main FSM STATE_PROCESS)
  // This was causing race conditions with main FSM always block
  
  //============================================================================
  // OUTPUT FIFO
  //============================================================================
  
  // ✅ REALTIME MODE FIX: IFFT always produces data (no backpressure)
  // FIFO must always accept from IFFT. Tie s_axis_tready to 1'b1 explicitly.
  // Downstream backpressure comes via output_ready on m_axis_tready.
  
  wire output_fifo_input_ready;  // Dummy wire - always ready
  assign output_fifo_input_ready = 1'b1;  // FIFO always accepts IFFT data
  
  simple_fifo #(
    .DATA_WIDTH(32),
    .FIFO_DEPTH(8192)
  ) output_fifo_i (
    .clk(clk),
    .rst(reset),
    .s_axis_tdata(inverse_fft_output_data),
    .s_axis_tvalid(inverse_fft_output_valid),
    .s_axis_tready(output_fifo_input_ready),  // ✅ Always 1'b1 - FIFO accepts all IFFT data
    .m_axis_tdata({clutter_q_out, clutter_i_out}),
    .m_axis_tvalid(clutter_valid),
    .m_axis_tready(output_ready),  // ✅ Downstream controls output rate
    .full(),
    .empty(),
    .data_count()
  );

  //============================================================================
  // DEBUG & STATUS
  //============================================================================
  assign debug_fft_samples = frame_count;
  assign debug_fft_state = {6'b0, fft_state};
  assign debug_frame_ready = (fft_state == STATE_PROCESS);
  assign spectrum_ready = !input_fifo_full;
  assign output_tlast = inverse_fft_output_last;

endmodule

`default_nettype wire
