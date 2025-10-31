// rfnoc_block_clutter.v - RFNoC FFT-based clutter generator
// ✅ REDESIGNED: Based on doppler_rotator pattern for 200 MHz axis_data_clk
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
  wire               axis_data_clk;     // ✅ 200 MHz data processing clock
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

    .axis_data_clk(axis_data_clk),        // ✅ 200 MHz processing clock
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

  //--------------------------------------------------------------------------
  // Register Map
  //--------------------------------------------------------------------------
  
  localparam [19:0] REG_CLUTTER_ENABLE   = 20'h00080;
  localparam [19:0] REG_START_SAMPLE     = 20'h00084;
  localparam [19:0] REG_END_SAMPLE       = 20'h00088;
  localparam [19:0] REG_POWER_SCALE      = 20'h0008C;
  localparam [19:0] REG_DOPPLER_SPREAD   = 20'h00090;
  localparam [19:0] REG_SPECTRAL_SEED    = 20'h00094;
  localparam [19:0] REG_FFT_ENABLE       = 20'h00098;
  localparam [19:0] REG_COEFF_MODE       = 20'h0009C;
  localparam [19:0] REG_COEFF_UPDATE_PERIOD = 20'h000A0;
  localparam [19:0] REG_COEFF_PLAYBACK_EN   = 20'h000A4;
  localparam [19:0] REG_COEFF_REAL       = 20'h000A8;
  localparam [19:0] REG_COEFF_IMAG       = 20'h000AC;
  localparam [19:0] REG_COEFF_ADDR       = 20'h000B0;
  localparam [19:0] REG_COEFF_WRITE_EN   = 20'h000B4;
  localparam [19:0] REG_STATUS           = 20'h000B8;
  
  // ✅ NEW: Debug registers for FFT troubleshooting
  localparam [19:0] REG_FFT_DEBUG_SAMPLES = 20'h000BC;  // Frame sample counter
  localparam [19:0] REG_FFT_DEBUG_STATE   = 20'h000C0;  // FFT state bits
  localparam [19:0] REG_INPUT_VALID_COUNT = 20'h000C4;  // Input valid counter

  // Control registers (ctrlport_clk domain)
  reg        clutter_enable;
  reg [31:0] clutter_start_sample;
  reg [31:0] clutter_end_sample;
  reg [15:0] clutter_power_scale;
  reg [15:0] doppler_spread_hz;
  reg [31:0] spectral_seed;
  reg        fft_enable;
  reg [1:0]  coeff_mode;
  reg [31:0] coeff_update_period;
  reg        coeff_playback_en;
  reg [15:0] coeff_real_data;
  reg [15:0] coeff_imag_data;
  reg [12:0] coeff_write_addr;
  reg        coeff_write_enable;



  wire        spectrum_ready;
  wire [31:0] debug_fft_samples;
  wire [7:0]  debug_fft_state;
  wire        debug_frame_ready;

  //--------------------------------------------------------------------------
  // CTRLPORT INTERFACE
  //--------------------------------------------------------------------------
  always @(posedge ctrlport_clk) begin
    if (ctrlport_rst) begin
      clutter_enable <= 0;
      clutter_start_sample <= 1000;
      clutter_end_sample <= 5000;
      clutter_power_scale <= 128;
      doppler_spread_hz <= 30;
      spectral_seed <= 32'hDEADBEEF;
      fft_enable <= 1;
      coeff_mode <= 0;
      coeff_update_period <= 1000;
      coeff_playback_en <= 0;
      coeff_real_data <= 0;
      coeff_imag_data <= 0;
      coeff_write_addr <= 0;
      coeff_write_enable <= 0;
      m_ctrlport_resp_ack <= 1'b0;
      m_ctrlport_resp_data <= 32'h0;
    end else begin
      m_ctrlport_resp_ack <= 1'b0;
      coeff_write_enable <= 1'b0;  // Pulse signal
      
      if (m_ctrlport_req_wr) begin
        case (m_ctrlport_req_addr)
          REG_CLUTTER_ENABLE: begin
            clutter_enable <= m_ctrlport_req_data[0];
            m_ctrlport_resp_ack <= 1'b1;
          end
          REG_START_SAMPLE: begin
            clutter_start_sample <= m_ctrlport_req_data;
            m_ctrlport_resp_ack <= 1'b1;
          end
          REG_END_SAMPLE: begin
            clutter_end_sample <= m_ctrlport_req_data;
            m_ctrlport_resp_ack <= 1'b1;
          end
          REG_POWER_SCALE: begin
            clutter_power_scale <= m_ctrlport_req_data[15:0];
            m_ctrlport_resp_ack <= 1'b1;
          end
          REG_DOPPLER_SPREAD: begin
            doppler_spread_hz <= m_ctrlport_req_data[15:0];
            m_ctrlport_resp_ack <= 1'b1;
          end
          REG_SPECTRAL_SEED: begin
            spectral_seed <= m_ctrlport_req_data;
            m_ctrlport_resp_ack <= 1'b1;
          end
          REG_FFT_ENABLE: begin
            fft_enable <= m_ctrlport_req_data[0];
            m_ctrlport_resp_ack <= 1'b1;
          end
          REG_COEFF_MODE: begin
            coeff_mode <= m_ctrlport_req_data[1:0];
            m_ctrlport_resp_ack <= 1'b1;
          end
          REG_COEFF_UPDATE_PERIOD: begin
            coeff_update_period <= m_ctrlport_req_data;
            m_ctrlport_resp_ack <= 1'b1;
          end
          REG_COEFF_PLAYBACK_EN: begin
            coeff_playback_en <= m_ctrlport_req_data[0];
            m_ctrlport_resp_ack <= 1'b1;
          end
          REG_COEFF_REAL: begin
            coeff_real_data <= m_ctrlport_req_data[15:0];
            m_ctrlport_resp_ack <= 1'b1;
          end
          REG_COEFF_IMAG: begin
            coeff_imag_data <= m_ctrlport_req_data[15:0];
            m_ctrlport_resp_ack <= 1'b1;
          end
          REG_COEFF_ADDR: begin
            coeff_write_addr <= m_ctrlport_req_data[12:0];
            m_ctrlport_resp_ack <= 1'b1;
          end
          REG_COEFF_WRITE_EN: begin
            coeff_write_enable <= 1'b1;
            m_ctrlport_resp_ack <= 1'b1;
          end
          default: begin
            m_ctrlport_resp_ack <= 1'b0;
          end
        endcase
      end else if (m_ctrlport_req_rd) begin
        case (m_ctrlport_req_addr)
          REG_CLUTTER_ENABLE: m_ctrlport_resp_data <= {31'b0, clutter_enable};
          REG_START_SAMPLE: m_ctrlport_resp_data <= clutter_start_sample;
          REG_END_SAMPLE: m_ctrlport_resp_data <= clutter_end_sample;
          REG_POWER_SCALE: m_ctrlport_resp_data <= {16'b0, clutter_power_scale};
          REG_DOPPLER_SPREAD: m_ctrlport_resp_data <= {16'b0, doppler_spread_hz};
          REG_SPECTRAL_SEED: m_ctrlport_resp_data <= spectral_seed;
          REG_FFT_ENABLE: m_ctrlport_resp_data <= {31'b0, fft_enable};
          REG_COEFF_MODE: m_ctrlport_resp_data <= {30'b0, coeff_mode};
          REG_COEFF_UPDATE_PERIOD: m_ctrlport_resp_data <= coeff_update_period;
          REG_COEFF_PLAYBACK_EN: m_ctrlport_resp_data <= {31'b0, coeff_playback_en};
          REG_STATUS: m_ctrlport_resp_data <= {28'b0, spectrum_ready, 1'b0, 1'b0, clutter_enable};
          // ✅ NEW: Debug registers
          REG_FFT_DEBUG_SAMPLES: m_ctrlport_resp_data <= debug_fft_samples_sync[2];
          REG_FFT_DEBUG_STATE: m_ctrlport_resp_data <= {24'b0, debug_fft_state_sync[2]};
          REG_INPUT_VALID_COUNT: m_ctrlport_resp_data <= input_valid_count_sync[2];
          default: m_ctrlport_resp_data <= 32'h0;
        endcase
        m_ctrlport_resp_ack <= 1'b1;
      end
    end
  end

  //--------------------------------------------------------------------------
  // CDC: ctrlport_clk → axis_data_clk (200 MHz)
  //--------------------------------------------------------------------------
  (* ASYNC_REG = "TRUE" *) reg [2:0] clutter_enable_sync;
  (* ASYNC_REG = "TRUE" *) reg [2:0] fft_enable_sync;
  (* ASYNC_REG = "TRUE" *) reg [15:0] clutter_power_sync [0:2];
  (* ASYNC_REG = "TRUE" *) reg [15:0] doppler_spread_sync [0:2];
  (* ASYNC_REG = "TRUE" *) reg [31:0] spectral_seed_sync [0:2];

  always @(posedge axis_data_clk) begin
    if (axis_data_rst) begin
      clutter_enable_sync <= 3'b0;
      fft_enable_sync <= 3'b0;
      clutter_power_sync[0] <= 0;
      clutter_power_sync[1] <= 0;
      clutter_power_sync[2] <= 0;
      doppler_spread_sync[0] <= 0;
      doppler_spread_sync[1] <= 0;
      doppler_spread_sync[2] <= 0;
      spectral_seed_sync[0] <= 0;
      spectral_seed_sync[1] <= 0;
      spectral_seed_sync[2] <= 0;
    end else begin
      // 3-stage synchronizer
      clutter_enable_sync <= {clutter_enable_sync[1:0], clutter_enable};
      fft_enable_sync <= {fft_enable_sync[1:0], fft_enable};
      clutter_power_sync[0] <= clutter_power_scale;
      clutter_power_sync[1] <= clutter_power_sync[0];
      clutter_power_sync[2] <= clutter_power_sync[1];
      doppler_spread_sync[0] <= doppler_spread_hz;
      doppler_spread_sync[1] <= doppler_spread_sync[0];
      doppler_spread_sync[2] <= doppler_spread_sync[1];
      spectral_seed_sync[0] <= spectral_seed;
      spectral_seed_sync[1] <= spectral_seed_sync[0];
      spectral_seed_sync[2] <= spectral_seed_sync[1];
    end
  end

  //--------------------------------------------------------------------------
  // Sample Counter (axis_data_clk domain)
  //--------------------------------------------------------------------------
  reg [31:0] local_sample_count;
  reg [31:0] input_valid_count;  // ✅ NEW: Count input_valid transitions
  
  always @(posedge axis_data_clk) begin
    if (axis_data_rst) begin
      local_sample_count <= 0;
      input_valid_count <= 0;
    end else if (m_in_payload_tvalid && m_in_payload_tready) begin
      local_sample_count <= local_sample_count + 1;
      input_valid_count <= input_valid_count + 1;
    end
  end

  //--------------------------------------------------------------------------
  // CDC: axis_data_clk → ctrlport_clk (for debug readback)
  //--------------------------------------------------------------------------
  (* ASYNC_REG = "TRUE" *) reg [31:0] debug_fft_samples_sync [0:2];
  (* ASYNC_REG = "TRUE" *) reg [7:0]  debug_fft_state_sync [0:2];
  (* ASYNC_REG = "TRUE" *) reg [31:0] input_valid_count_sync [0:2];
  
  always @(posedge ctrlport_clk) begin
    if (ctrlport_rst) begin
      debug_fft_samples_sync[0] <= 0;
      debug_fft_samples_sync[1] <= 0;
      debug_fft_samples_sync[2] <= 0;
      debug_fft_state_sync[0] <= 0;
      debug_fft_state_sync[1] <= 0;
      debug_fft_state_sync[2] <= 0;
      input_valid_count_sync[0] <= 0;
      input_valid_count_sync[1] <= 0;
      input_valid_count_sync[2] <= 0;
    end else begin
      // 3-stage synchronizer
      debug_fft_samples_sync[0] <= debug_fft_samples;
      debug_fft_samples_sync[1] <= debug_fft_samples_sync[0];
      debug_fft_samples_sync[2] <= debug_fft_samples_sync[1];
      
      debug_fft_state_sync[0] <= debug_fft_state;
      debug_fft_state_sync[1] <= debug_fft_state_sync[0];
      debug_fft_state_sync[2] <= debug_fft_state_sync[1];
      
      input_valid_count_sync[0] <= input_valid_count;
      input_valid_count_sync[1] <= input_valid_count_sync[0];
      input_valid_count_sync[2] <= input_valid_count_sync[1];
    end
  end

//--------------------------------------------------------------------------
// FFT DRFM Engine - Active Processing Mode
//--------------------------------------------------------------------------

// FFT engine output wires
wire [15:0] fft_clutter_i;
wire [15:0] fft_clutter_q;
wire        fft_clutter_valid;
wire        spectrum_ready;
wire        output_tlast;
wire [31:0] debug_fft_samples;
wire [7:0]  debug_fft_state;
wire        debug_frame_ready;
wire        fft_input_ready;  // ✅ NEW: Backpressure signal from FFT engine

// FFT Engine Instantiation
clutter_fft_engine #(
  .FFT_SIZE_LOG2(13),
  .DATA_WIDTH(16)
) fft_engine_i (
  .clk              (axis_data_clk),
  .reset            (axis_data_rst),
  .enable           (fft_enable_sync[2] && clutter_enable_sync[2]),
  .doppler_spread   (doppler_spread_sync[2]),
  .power_scale      (clutter_power_sync[2]),
  .spectral_seed    (spectral_seed_sync[2]),
  .sample_count     (local_sample_count),
  .input_signal_i   (m_in_payload_tdata[31:16]),
  .input_signal_q   (m_in_payload_tdata[47:32]), // ✅ CRITICAL FIX: Correct Q data mapping from [15:0]
  .input_valid      (m_in_payload_tvalid),  // ✅ V4.2 FIX: Always pass valid, engine checks enable internally
  .input_ready      (fft_input_ready),  // ✅ FIX: Connect to dedicated wire
  .coeff_write_real (coeff_real_data),
  .coeff_write_imag (coeff_imag_data),
  .coeff_write_addr (coeff_write_addr),
  .coeff_write_enable(coeff_write_enable),
  .coeff_mode       (coeff_mode),
  .coeff_update_period(coeff_update_period),
  .coeff_playback_en(coeff_playback_en),
  .clutter_i_out    (fft_clutter_i),
  .clutter_q_out    (fft_clutter_q),
  .clutter_valid    (fft_clutter_valid),
  .output_ready     (s_out_payload_tready),
  .spectrum_ready   (spectrum_ready),
  .output_tlast     (output_tlast),
  .debug_fft_samples(debug_fft_samples),
  .debug_fft_state  (debug_fft_state),
  .debug_frame_ready(debug_frame_ready)
);

//--------------------------------------------------------------------------
// ✅ CRITICAL FIX: Backpressure from FFT engine to NoC Shell
//--------------------------------------------------------------------------
// When FFT engine cannot accept data (buffer full, not processing),
// it asserts backpressure via fft_input_ready=0.
// This must propagate to upstream (radio) via m_in_payload_tready.
// ✅ CRITICAL: Context and payload must be synchronized!
assign m_in_payload_tready = fft_input_ready && s_out_context_tready;

// Output data path - FFT processed clutter
// ✅ CRITICAL FIX: Correct I/Q output mapping to CHDR format [meta, Q, I, meta]
assign s_out_payload_tdata = {16'b0, fft_clutter_q, fft_clutter_i, 16'b0};
assign s_out_payload_tkeep = m_in_payload_tkeep;
assign s_out_payload_tlast = output_tlast;
assign s_out_payload_tvalid = fft_clutter_valid;

//--------------------------------------------------------------------------
// Context Stream Pass-Through (synchronized with payload)
//--------------------------------------------------------------------------
// ✅ CRITICAL: Context tready must be synchronized with payload backpressure!
assign s_out_context_tdata = m_in_context_tdata;
assign s_out_context_tuser = m_in_context_tuser;
assign s_out_context_tlast = m_in_context_tlast;
assign s_out_context_tvalid = m_in_context_tvalid;
assign m_in_context_tready = fft_input_ready && s_out_context_tready;

endmodule

`default_nettype wire