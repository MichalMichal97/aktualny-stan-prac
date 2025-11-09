#ifndef INCLUDED_RFNOC_CLUTTER_CONTROL_HPP
#define INCLUDED_RFNOC_CLUTTER_CONTROL_HPP

#include <uhd/config.hpp>
#include <uhd/rfnoc/noc_block_base.hpp>
#include <uhd/types/ranges.hpp>
#include <vector>
#include <complex>

namespace rfnoc { 

class UHD_API clutter_control : public uhd::rfnoc::noc_block_base
{
public:
    RFNOC_DECLARE_BLOCK(clutter_control)

    // ===============================================
    // UPROSZCZONE REJESTRY - zgodne z rfnoc_block_clutter_simple.v
    // TYLKO 4 REJESTRY dla diagnostycznego bloku FFT!
    // ===============================================
    static constexpr uint32_t REG_ENABLE          = 0x00080;  // Main enable
    static constexpr uint32_t REG_STATUS          = 0x00084;  // spectrum_ready
    static constexpr uint32_t REG_FRAME_COUNT     = 0x00088;  // Frames processed
    static constexpr uint32_t REG_FSM_STATE       = 0x0008C;  // FSM state debug
    static constexpr uint32_t REG_DEBUG_WRITE_CNT      = 0x00090;  // Buffer write_count
    static constexpr uint32_t REG_DEBUG_FLAGS          = 0x00094;  // {fft_configured, input_ready, enable}
    static constexpr uint32_t REG_DEBUG_TOTAL_SAMPLES  = 0x00098;  // ✅ NEW: Total input samples received

    // ===============================================
    // UPROSZCZONY INTERFEJS - tylko 4 rejestry
    // ===============================================
    
    /*! Enable/disable FFT processing
     * \param enable True to enable FFT, false to disable
     */
    virtual void set_enable(bool enable) = 0;
    virtual bool get_enable() = 0;
    
    /*! Get spectrum_ready status (indicates FFT is running)
     */
    virtual bool get_spectrum_ready() = 0;
    
    /*! Get number of processed frames
     */
    virtual uint32_t get_frame_count() = 0;
    
    /*! Get FSM state for debugging
     * Format: {3'b0, buffer_state[2:0], zp_state[1:0]}
     */
    virtual uint8_t get_fsm_state() = 0;
    
    /*! Get buffer write_count (samples written to current buffer)
     */
    virtual uint16_t get_write_count() = 0;
    
    /*! Get debug flags (3 bits)
     * Bit 0: enable (synchronized)
     * Bit 1: input_ready
     * Bit 2: fft_configured
     */
    virtual uint8_t get_debug_flags() = 0;
    
    /*! ✅ NEW: Get total number of input samples received (lifetime counter)
     * This counter increments on EVERY (input_valid && input_ready) handshake
     * Use to diagnose: "Did Radio RX stop sending, or is FFT refusing input?"
     */
    virtual uint32_t get_total_input_samples() = 0;
};

} // namespace rfnoc

#endif
