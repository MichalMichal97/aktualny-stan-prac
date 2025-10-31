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
    // CONTROL REGISTERS - zgodne z FPGA rfnoc_block_clutter.v lines 164-178
    // ===============================================
    static constexpr uint32_t REG_CLUTTER_ENABLE    = 0x00080;
    static constexpr uint32_t REG_START_SAMPLE      = 0x00084;
    static constexpr uint32_t REG_END_SAMPLE        = 0x00088;
    static constexpr uint32_t REG_CLUTTER_POWER     = 0x0008C;
    static constexpr uint32_t REG_DOPPLER_SPREAD    = 0x00090;
    static constexpr uint32_t REG_SPECTRAL_SEED     = 0x00094;
    static constexpr uint32_t REG_FFT_ENABLE        = 0x00098;
    static constexpr uint32_t REG_COEFF_MODE        = 0x0009C;  // ✅ MOVED
    static constexpr uint32_t REG_COEFF_UPDATE_PERIOD = 0x000A0;  // ✅ MOVED
    static constexpr uint32_t REG_COEFF_PLAYBACK_EN   = 0x000A4;  // ✅ MOVED
    
    // ✅ NEW: COEFFICIENT INTERFACE REGISTERS
    static constexpr uint32_t REG_COEFF_REAL        = 0x000A8;  // ✅ MOVED
    static constexpr uint32_t REG_COEFF_IMAG        = 0x000AC;  // ✅ MOVED
    static constexpr uint32_t REG_COEFF_ADDR        = 0x000B0;  // ✅ MOVED
    static constexpr uint32_t REG_COEFF_WRITE       = 0x000B4;  // ✅ MOVED (WRITE_EN in verilog)
    static constexpr uint32_t REG_CLUTTER_STATUS    = 0x000B8;  // ✅ MOVED
    
    // ✅ NEW: FFT Debug registers (for troubleshooting)
    static constexpr uint32_t REG_FFT_DEBUG_SAMPLES = 0x000BC;  // Frame sample counter
    static constexpr uint32_t REG_FFT_DEBUG_STATE   = 0x000C0;  // FFT state bits
    static constexpr uint32_t REG_INPUT_VALID_COUNT = 0x000C4;  // Input valid counter
    
    // ✅ DEBUG REGISTERS - NOT IMPLEMENTED IN CURRENT FPGA (commented to prevent timeouts)
    // Uncomment when debug registers added to Verilog:
    // static constexpr uint32_t REG_SAMPLE_COUNTER_DEBUG = 0x000F0;
    // static constexpr uint32_t REG_CLOCK_DOMAIN_DEBUG   = 0x000F4;
    // static constexpr uint32_t REG_CDC_DEBUG            = 0x000F8;
    // static constexpr uint32_t REG_SYNCHRONIZED_DEBUG   = 0x000FC;
    // static constexpr uint32_t REG_POWER_SYNC_DEBUG     = 0x00100;
    // static constexpr uint32_t REG_FFT_ENABLE_SYNC_DEBUG = 0x00104;


// ✅ DEBUG INTERFACE - commented out until implemented in FPGA
// virtual uint32_t get_sample_counter_debug() = 0;
// virtual uint32_t get_clock_domain_debug() = 0;
// virtual uint32_t get_synchronized_debug() = 0;
// virtual uint32_t get_power_sync_debug() = 0;
// virtual uint32_t get_fft_enable_sync_debug() = 0;
// virtual uint32_t get_cdc_debug() = 0;

    // ✅ NEW: FFT Debug interface (for troubleshooting)
    virtual uint32_t get_fft_debug_samples() = 0;  // Get frame sample counter
    virtual uint32_t get_fft_debug_state() = 0;    // Get FFT state bits
    virtual uint32_t get_input_valid_count() = 0;  // Get input valid counter

    // ===============================================
    // MAIN CONTROL INTERFACE
    // ===============================================
    


    /*! Enable/disable clutter generation
     * \param enable True to enable clutter, false to disable
     */
    virtual void set_enable(bool enable) = 0;
    virtual bool get_enable() = 0;

    /*! Set clutter zone in sample domain
     * \param start_sample First sample where clutter appears
     * \param end_sample Last sample where clutter appears
     */
    virtual void set_sample_range(uint32_t start_sample, uint32_t end_sample) = 0;
    virtual uint32_t get_start_sample() = 0;
    virtual uint32_t get_end_sample() = 0;

    /*! Set clutter zone in range domain (convenience method)
     * \param start_range_km Start range in kilometers
     * \param end_range_km End range in kilometers  
     * \param sample_rate Sample rate in Hz (for range conversion)
     */
    virtual void set_range_km(double start_range_km, double end_range_km, 
                             double sample_rate = 50e6) = 0;

    /*! Set clutter power level
     * \param power_level Power level (0.0 to 1.0)
     */
    virtual void set_power_level(double power_level) = 0;
    virtual double get_power_level() = 0;

    /*! Set Doppler spread for clutter turbulence
     * \param spread_hz Doppler spread in Hz
     */
    virtual void set_doppler_spread(uint16_t spread_hz) = 0;
    virtual uint16_t get_doppler_spread() = 0;

    /*! Set spectral seed for PRNG
     * \param seed 32-bit seed value for spectral randomness
     */
    virtual void set_spectral_seed(uint32_t seed) = 0;
    virtual uint32_t get_spectral_seed() = 0;

    /*! Enable/disable FFT-based clutter generation
     * \param enable True for FFT clutter, false for simple LFSR
     */
    virtual void set_fft_enable(bool enable) = 0;
    virtual bool get_fft_enable() = 0;

    // ===============================================
    // ✅ NEW: COEFFICIENT MANAGEMENT INTERFACE
    // ===============================================
    
    /*! Set coefficient mode
     * \param mode 0=static, 1=rotating, 2=modulated
     */
    virtual void set_coefficient_mode(uint8_t mode) = 0;
    virtual uint8_t get_coefficient_mode() = 0;
    
    /*! Write single coefficient to FPGA memory
     * \param addr Address (0-1023) 
     * \param real_part Real coefficient value (-1.0 to 1.0)
     * \param imag_part Imaginary coefficient value (-1.0 to 1.0)
     */
    virtual void write_coefficient(uint16_t addr, double real_part, double imag_part) = 0;
    
    /*! Write multiple coefficients (batch operation)
     * \param coefficients Vector of complex coefficients
     * \param start_addr Starting address in coefficient memory
     */
    virtual void write_coefficients(const std::vector<std::complex<double>>& coefficients, 
                                  uint16_t start_addr = 0) = 0;
    
    /*! Load preset coefficient patterns */
    virtual void load_unity_coefficients() = 0;      // All 1.0+0j (bypass)
    virtual void load_gaussian_spectrum() = 0;       // Gaussian clutter spectrum
    virtual void load_weather_pattern() = 0;         // Typical weather clutter
    
    /*! Continuous coefficient playback control
     * \param enable Enable continuous cycling through coefficients
     * \param update_period_samples Period between coefficient updates (in samples)
     */
    virtual void set_coefficient_playback(bool enable, uint32_t update_period_samples = 50000) = 0;
    virtual bool get_coefficient_playback_enable() = 0;
    virtual uint32_t get_coefficient_update_period() = 0;

    // ===============================================
    // STATUS AND MONITORING
    // ===============================================
    
    struct clutter_status_t {
        bool enabled;           // Clutter generation enabled
        bool in_zone;          // Currently in clutter zone  
        bool spectrum_ready;   // FFT spectrum ready
        bool fft_valid;        // FFT output valid
    };
    
    virtual clutter_status_t get_status() = 0;
    virtual uint32_t get_status_raw() = 0;

    // ===============================================
    // PRESET SCENARIOS
    // ===============================================
    
    /*! Setup light rain clutter scenario */
    virtual void setup_light_rain(double range_start_km = 10.0, 
                                 double range_end_km = 25.0) = 0;

    /*! Setup heavy storm clutter scenario */
    virtual void setup_heavy_storm(double range_start_km = 5.0, 
                                  double range_end_km = 40.0) = 0;
};

} // namespace rfnoc

#endif
