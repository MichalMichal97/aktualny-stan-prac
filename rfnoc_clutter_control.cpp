#include <rfnoc_clutter_control.hpp>
#include <uhd/rfnoc/registry.hpp>
#include <uhd/utils/log.hpp>
#include <uhd/utils/math.hpp>
#include <uhd/exception.hpp>
#include <chrono>
#include <thread>
#include <random>
#include <cmath>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

using namespace rfnoc;
using namespace uhd::rfnoc;

// Definicje constexpr
constexpr uint32_t clutter_control::REG_CLUTTER_ENABLE;
constexpr uint32_t clutter_control::REG_START_SAMPLE;
constexpr uint32_t clutter_control::REG_END_SAMPLE;
constexpr uint32_t clutter_control::REG_CLUTTER_POWER;
constexpr uint32_t clutter_control::REG_DOPPLER_SPREAD;
constexpr uint32_t clutter_control::REG_SPECTRAL_SEED;
constexpr uint32_t clutter_control::REG_FFT_ENABLE;
constexpr uint32_t clutter_control::REG_COEFF_MODE;
constexpr uint32_t clutter_control::REG_COEFF_UPDATE_PERIOD;
constexpr uint32_t clutter_control::REG_COEFF_PLAYBACK_EN;
// ✅ NEW: Coefficient registers
constexpr uint32_t clutter_control::REG_COEFF_REAL;
constexpr uint32_t clutter_control::REG_COEFF_IMAG;
constexpr uint32_t clutter_control::REG_COEFF_ADDR;
constexpr uint32_t clutter_control::REG_COEFF_WRITE;
constexpr uint32_t clutter_control::REG_CLUTTER_STATUS;
// ✅ NEW: FFT Debug registers
constexpr uint32_t clutter_control::REG_FFT_DEBUG_SAMPLES;
constexpr uint32_t clutter_control::REG_FFT_DEBUG_STATE;
constexpr uint32_t clutter_control::REG_INPUT_VALID_COUNT;
// ✅ DEBUG REGISTERS - commented out until implemented in FPGA
// constexpr uint32_t clutter_control::REG_SAMPLE_COUNTER_DEBUG;
// constexpr uint32_t clutter_control::REG_CLOCK_DOMAIN_DEBUG;
// constexpr uint32_t clutter_control::REG_SYNCHRONIZED_DEBUG;
// constexpr uint32_t clutter_control::REG_POWER_SYNC_DEBUG;
// constexpr uint32_t clutter_control::REG_FFT_ENABLE_SYNC_DEBUG;
// constexpr uint32_t clutter_control::REG_CDC_DEBUG;

class clutter_control_impl : public clutter_control
{
public:
    RFNOC_BLOCK_CONSTRUCTOR(clutter_control) 
    {
        // Initialize with safe defaults
        regs().poke32(REG_CLUTTER_ENABLE, 0);     // Disabled by default
        regs().poke32(REG_START_SAMPLE, 1000);    // 3km range
        regs().poke32(REG_END_SAMPLE, 5000);      // 15km range
        regs().poke32(REG_CLUTTER_POWER, 128);    // 25% power default
        regs().poke32(REG_DOPPLER_SPREAD, 30);    // 30 Hz spread default
        regs().poke32(REG_FFT_ENABLE, 1);         // FFT enabled by default
        
        // Set random seed
        std::random_device rd;
        regs().poke32(REG_SPECTRAL_SEED, rd());
        
        // ✅ Initialize coefficient system
        regs().poke32(REG_COEFF_MODE, 0);            // Static mode by default
        regs().poke32(REG_COEFF_UPDATE_PERIOD, 50000); // 1ms @ 50MHz
        regs().poke32(REG_COEFF_PLAYBACK_EN, 0);     // Disabled by default
        load_unity_coefficients();                   // Load bypass coefficients
        
        UHD_LOG_DEBUG("CLUTTER", "Clutter control initialized");
    }

    // ===============================================
    // ENABLE/DISABLE
    // ===============================================
    
    void set_enable(bool enable) override
    {
        regs().poke32(REG_CLUTTER_ENABLE, enable ? 1 : 0);
        UHD_LOG_INFO("CLUTTER", "Clutter " << (enable ? "enabled" : "disabled"));
    }

    bool get_enable() override
    {
        return regs().peek32(REG_CLUTTER_ENABLE) != 0;
    }

    // ===============================================
    // SAMPLE RANGE CONTROL
    // ===============================================
    
    void set_sample_range(uint32_t start_sample, uint32_t end_sample) override
    {
        if (start_sample >= end_sample) {
            throw uhd::value_error("start_sample must be < end_sample");
        }
        
        // Disable clutter during reconfiguration
        bool was_enabled = get_enable();
        if (was_enabled) set_enable(false);
        
        regs().poke32(REG_START_SAMPLE, start_sample);
        regs().poke32(REG_END_SAMPLE, end_sample);
        
        if (was_enabled) set_enable(true);
        
        UHD_LOG_INFO("CLUTTER", "Sample range: " << start_sample << "-" << end_sample);
    }

    // ✅ DEBUG FUNCTIONS - commented out until implemented in FPGA
    // uint32_t get_sample_counter_debug() override {
    // return regs().peek32(REG_SAMPLE_COUNTER_DEBUG);
    // }

    // uint32_t get_clock_domain_debug() override {
    // return regs().peek32(REG_CLOCK_DOMAIN_DEBUG);
    // }

    // uint32_t get_synchronized_debug() override {
    // return regs().peek32(REG_SYNCHRONIZED_DEBUG);
    // }   
    // uint32_t get_power_sync_debug() override {
    // return regs().peek32(REG_POWER_SYNC_DEBUG);
    // }   
    // uint32_t get_fft_enable_sync_debug() override {
    // return regs().peek32(REG_FFT_ENABLE_SYNC_DEBUG);
    // }

    uint32_t get_start_sample() override
    {
        return regs().peek32(REG_START_SAMPLE);
    }

    uint32_t get_end_sample() override
    {
        return regs().peek32(REG_END_SAMPLE);
    }

    // uint32_t get_cdc_debug() override {
    // return regs().peek32(REG_CDC_DEBUG);
    // }
    
    // ✅ NEW: FFT Debug functions
    uint32_t get_fft_debug_samples() override {
        return regs().peek32(REG_FFT_DEBUG_SAMPLES);
    }
    
    uint32_t get_fft_debug_state() override {
        return regs().peek32(REG_FFT_DEBUG_STATE);
    }
    
    uint32_t get_input_valid_count() override {
        return regs().peek32(REG_INPUT_VALID_COUNT);
    }


    void set_range_km(double start_range_km, double end_range_km, 
                     double sample_rate = 50e6) override
    {
        // Convert range to samples
        // Range (km) → time (s) → samples  
        // Two-way range: time = 2*range/c, samples = time*sample_rate
        const double c = 299792458.0; // Speed of light (m/s)
        
        double start_time = (start_range_km * 1000.0 * 2.0) / c;
        double end_time = (end_range_km * 1000.0 * 2.0) / c;
        
        uint32_t start_sample = static_cast<uint32_t>(start_time * sample_rate);
        uint32_t end_sample = static_cast<uint32_t>(end_time * sample_rate);
        
        UHD_LOG_DEBUG("CLUTTER", "Range conversion: " << start_range_km << "-" 
                     << end_range_km << " km → samples " << start_sample << "-" << end_sample);
        
        set_sample_range(start_sample, end_sample);
    }

    // ===============================================
    // POWER CONTROL
    // ===============================================
    
    void set_power_level(double power_level) override
    {
        if (power_level < 0.0 || power_level > 1.0) {
            throw uhd::value_error("power_level must be between 0.0 and 1.0");
        }
        
        uint16_t power_scale = static_cast<uint16_t>(power_level * 512.0);
        regs().poke32(REG_CLUTTER_POWER, power_scale);
        
        UHD_LOG_DEBUG("CLUTTER", "Set power level: " << power_level);
    }

    double get_power_level() override
    {
        uint32_t power_scale = regs().peek32(REG_CLUTTER_POWER) & 0xFFFF;
        return static_cast<double>(power_scale) / 512.0;
    }

    // ===============================================
    // DOPPLER CONTROL
    // ===============================================
    
    void set_doppler_spread(uint16_t spread_hz) override
    {
        if (spread_hz > 1000) {
            UHD_LOG_WARNING("CLUTTER", "Very high Doppler spread: " << spread_hz << " Hz");
        }
        
        regs().poke32(REG_DOPPLER_SPREAD, spread_hz);
        UHD_LOG_DEBUG("CLUTTER", "Set Doppler spread: " << spread_hz << " Hz");
    }

    uint16_t get_doppler_spread() override
    {
        return regs().peek32(REG_DOPPLER_SPREAD) & 0xFFFF;
    }

    // ===============================================
    // SEED CONTROL
    // ===============================================
    
    void set_spectral_seed(uint32_t seed) override
    {
        regs().poke32(REG_SPECTRAL_SEED, seed);
        UHD_LOG_DEBUG("CLUTTER", "Set spectral seed: 0x" << std::hex << seed);
    }

    uint32_t get_spectral_seed() override
    {
        return regs().peek32(REG_SPECTRAL_SEED);
    }

    // ===============================================
    // FFT CONTROL
    // ===============================================
    
    void set_fft_enable(bool enable) override
    {
        regs().poke32(REG_FFT_ENABLE, enable ? 1 : 0);
        UHD_LOG_INFO("CLUTTER", "FFT clutter " << (enable ? "enabled" : "disabled"));
    }

    bool get_fft_enable() override
    {
        return regs().peek32(REG_FFT_ENABLE) != 0;
    }

    // ===============================================
    // STATUS
    // ===============================================
    
    clutter_status_t get_status() override
    {
        clutter_status_t status;
        uint32_t status_reg = regs().peek32(REG_CLUTTER_STATUS);
        
        status.enabled = (status_reg & 0x1) != 0;
        status.in_zone = (status_reg & 0x2) != 0;
        status.spectrum_ready = (status_reg & 0x4) != 0;
        status.fft_valid = (status_reg & 0x8) != 0;
        
        return status;
    }

    uint32_t get_status_raw() override
    {
        return regs().peek32(REG_CLUTTER_STATUS);
    }

    // ===============================================
    // PRESET SCENARIOS
    // ===============================================
    
    void setup_light_rain(double range_start_km = 10.0, 
                          double range_end_km = 25.0) override
    {
        set_range_km(range_start_km, range_end_km);
        set_power_level(0.15);  // Light power
        set_doppler_spread(20); // Light turbulence
        set_fft_enable(true);
        load_gaussian_spectrum();  // ✅ Use Gaussian clutter pattern
        set_coefficient_mode(1);   // ✅ Rotating mode for dynamics
        
        UHD_LOG_INFO("CLUTTER", "Configured light rain: " 
                    << range_start_km << "-" << range_end_km << " km");
    }

    void setup_heavy_storm(double range_start_km = 5.0, 
                          double range_end_km = 40.0) override
    {
        set_range_km(range_start_km, range_end_km);
        set_power_level(0.6);   // Heavy power
        set_doppler_spread(80); // Strong turbulence
        set_fft_enable(true);
        load_weather_pattern();    // ✅ Use weather clutter pattern
        set_coefficient_playback(true, 25000);  // ✅ Fast dynamics (0.5ms updates @ 50MHz)
        set_coefficient_mode(1);   // ✅ Rotating mode
        
        UHD_LOG_INFO("CLUTTER", "Configured heavy storm: " 
                    << range_start_km << "-" << range_end_km << " km");
    }

    // ===============================================
    // ✅ NEW: COEFFICIENT MANAGEMENT IMPLEMENTATION  
    // ===============================================
    
    void set_coefficient_mode(uint8_t mode) override
    {
        if (mode > 2) {
            throw uhd::value_error("coefficient mode must be 0 (static), 1 (rotating), or 2 (modulated)");
        }
        
        regs().poke32(REG_COEFF_MODE, mode);
        UHD_LOG_DEBUG("CLUTTER", "Set coefficient mode: " << static_cast<int>(mode));
    }

    uint8_t get_coefficient_mode() override
    {
        return static_cast<uint8_t>(regs().peek32(REG_COEFF_MODE) & 0xFF);
    }
    
    void write_coefficient(uint16_t addr, double real_part, double imag_part) override
    {
        if (addr > 8191) {  // ✅ FIXED: FFT_SIZE = 8192, so max addr = 8191
            throw uhd::value_error("coefficient address must be 0-8191");
        }
        if (real_part < -1.0 || real_part > 1.0 || imag_part < -1.0 || imag_part > 1.0) {
            throw uhd::value_error("coefficient values must be between -1.0 and 1.0");
        }
        
        // Convert to fixed point (Q15 format: 1 sign + 15 fractional bits)
        int16_t real_fixed = static_cast<int16_t>(real_part * 32767.0);
        int16_t imag_fixed = static_cast<int16_t>(imag_part * 32767.0);
        
        // Write coefficient to FPGA
        regs().poke32(REG_COEFF_ADDR, addr);
        regs().poke32(REG_COEFF_REAL, static_cast<uint32_t>(real_fixed) & 0xFFFF);
        regs().poke32(REG_COEFF_IMAG, static_cast<uint32_t>(imag_fixed) & 0xFFFF);
        regs().poke32(REG_COEFF_WRITE, 1);  // Trigger write
        
        UHD_LOG_TRACE("CLUTTER", "Wrote coefficient[" << addr << "] = " 
                     << real_part << " + j" << imag_part);
    }
    
    void write_coefficients(const std::vector<std::complex<double>>& coefficients, 
                           uint16_t start_addr = 0) override
    {
        if (start_addr + coefficients.size() > 8192) {
            throw uhd::value_error("coefficient array exceeds memory bounds");
        }
        
        for (size_t i = 0; i < coefficients.size(); ++i) {
            write_coefficient(start_addr + i, coefficients[i].real(), coefficients[i].imag());
        }
        
        UHD_LOG_INFO("CLUTTER", "Wrote " << coefficients.size() 
                    << " coefficients starting at address " << start_addr);
    }
    
    void load_unity_coefficients() override
    {
        UHD_LOG_INFO("CLUTTER", "Loading unity coefficients (bypass mode)");
        
        // Write 1.0+0j to all coefficient locations for bypass
        for (uint16_t i = 0; i < 8192; ++i) {
            write_coefficient(i, 1.0, 0.0);
        }
    }
    
    void load_gaussian_spectrum() override
    {
        UHD_LOG_INFO("CLUTTER", "Loading Gaussian clutter spectrum");
        
        std::vector<std::complex<double>> coeffs(8192);
        std::random_device rd;
        std::mt19937 gen(rd());
        std::normal_distribution<> real_dist(0.0, 0.3);  // Gaussian noise
        std::normal_distribution<> imag_dist(0.0, 0.3);
        
        for (size_t i = 0; i < 8192; ++i) {
            // Create Gaussian spectrum with frequency-dependent amplitude
            double freq_factor = std::exp(-0.5 * std::pow((i - 4096.0) / 400.0, 2));
            double real_val = std::max(-1.0, std::min(1.0, real_dist(gen) * freq_factor));
            double imag_val = std::max(-1.0, std::min(1.0, imag_dist(gen) * freq_factor));
            coeffs[i] = std::complex<double>(real_val, imag_val);
        }
        
        write_coefficients(coeffs);
    }
    
    void load_weather_pattern() override
    {
        UHD_LOG_INFO("CLUTTER", "Loading weather clutter pattern");
        
        std::vector<std::complex<double>> coeffs(8192);
        
        // Simulate weather clutter with dominant low frequencies
        for (size_t i = 0; i < 8192; ++i) {
            double freq = (i < 4096) ? i : (8192 - i);  // Symmetric spectrum
            double amplitude = 0.8 * std::exp(-freq / 200.0);  // Low-pass characteristic (scaled)
            double phase = 2.0 * M_PI * i / 8192.0;
            
            coeffs[i] = std::complex<double>(
                amplitude * std::cos(phase),
                amplitude * std::sin(phase)
            );
        }
        
        write_coefficients(coeffs);
    }
    
    void set_coefficient_playback(bool enable, uint32_t update_period_samples = 50000) override
    {
        regs().poke32(REG_COEFF_UPDATE_PERIOD, update_period_samples);
        regs().poke32(REG_COEFF_PLAYBACK_EN, enable ? 1 : 0);
        
        UHD_LOG_INFO("CLUTTER", "Coefficient playback " << (enable ? "enabled" : "disabled")
                    << " with period " << update_period_samples << " samples");
    }
    
    bool get_coefficient_playback_enable() override
    {
        return regs().peek32(REG_COEFF_PLAYBACK_EN) != 0;
    }
    
    uint32_t get_coefficient_update_period() override
    {
        return regs().peek32(REG_COEFF_UPDATE_PERIOD);
    }
};

// ===============================================
// BLOCK REGISTRATION
// ===============================================
UHD_RFNOC_BLOCK_REGISTER_DIRECT(
    clutter_control,
    0x0000DE20,  // NOC ID - zgodny z YAML
    "clutter",
    CLOCK_KEY_GRAPH,
    "bus_clk"
)
