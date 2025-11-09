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

// Definicje constexpr - uproszczone (tylko 4 rejestry + 3 debug)
constexpr uint32_t clutter_control::REG_ENABLE;
constexpr uint32_t clutter_control::REG_STATUS;
constexpr uint32_t clutter_control::REG_FRAME_COUNT;
constexpr uint32_t clutter_control::REG_FSM_STATE;
constexpr uint32_t clutter_control::REG_DEBUG_WRITE_CNT;
constexpr uint32_t clutter_control::REG_DEBUG_FLAGS;
constexpr uint32_t clutter_control::REG_DEBUG_TOTAL_SAMPLES;  // ✅ NEW

class clutter_control_impl : public clutter_control
{
public:
    RFNOC_BLOCK_CONSTRUCTOR(clutter_control) 
    {
        // Initialize - FFT disabled by default
        regs().poke32(REG_ENABLE, 0);
        
        UHD_LOG_DEBUG("CLUTTER_SIMPLE", "Simple FFT control initialized (4 registers only)");
    }

    // ===============================================
    // UPROSZCZONY INTERFEJS (tylko 4 rejestry)
    // ===============================================
    
    void set_enable(bool enable) override
    {
        regs().poke32(REG_ENABLE, enable ? 1 : 0);
        UHD_LOG_INFO("CLUTTER_SIMPLE", "FFT " << (enable ? "enabled" : "disabled"));
    }

    bool get_enable() override
    {
        return regs().peek32(REG_ENABLE) != 0;
    }
    
    bool get_spectrum_ready() override
    {
        return regs().peek32(REG_STATUS) != 0;
    }
    
    uint32_t get_frame_count() override
    {
        return regs().peek32(REG_FRAME_COUNT);
    }
    
    uint8_t get_fsm_state() override
    {
        return static_cast<uint8_t>(regs().peek32(REG_FSM_STATE) & 0xFF);
    }
    
    uint16_t get_write_count() override
    {
        return static_cast<uint16_t>(regs().peek32(REG_DEBUG_WRITE_CNT) & 0xFFFF);
    }
    
    uint8_t get_debug_flags() override
    {
        return static_cast<uint8_t>(regs().peek32(REG_DEBUG_FLAGS) & 0x07);
    }
    
    uint32_t get_total_input_samples() override  // ✅ NEW
    {
        return regs().peek32(REG_DEBUG_TOTAL_SAMPLES);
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
