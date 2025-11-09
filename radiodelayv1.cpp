// debug_fft_stuck.cpp - Diagnose why FFT FSM stuck in STATE_FILL_PING
// ============================================================================
// Reads extended debug registers to determine root cause
// ============================================================================

#include <uhd/utils/safe_main.hpp>
#include <uhd/rfnoc/mb_controller.hpp>
#include <uhd/rfnoc/radio_control.hpp>
#include <uhd/rfnoc_graph.hpp>
#include <uhd/utils/thread.hpp>
#include <boost/program_options.hpp>
#include <boost/format.hpp>
#include <chrono>
#include <iostream>
#include <thread>
#include <iomanip>
#include "/home/mg/workarea/3copilot_clutter/rfnoc_clutter_control.hpp"

namespace po = boost::program_options;

int UHD_SAFE_MAIN(int argc, char* argv[]) {
    // Set thread priority
    uhd::set_thread_priority_safe();
    
    std::cout << "\n";
    std::cout << "╔══════════════════════════════════════════╗\n";
    std::cout << "║   FFT FSM STUCK DIAGNOSTIC TOOL          ║\n";
    std::cout << "╚══════════════════════════════════════════╝\n\n";
    
    // Create RFNoC graph
    std::cout << "Tworzenie RFNoC grafu...\n";
    auto graph = uhd::rfnoc::rfnoc_graph::make("addr=192.168.10.2");
    
    // Get blocks
    auto radio_id = uhd::rfnoc::block_id_t("0/Radio#0");
    auto clutter_id = uhd::rfnoc::block_id_t("0/clutter#0");
    
    auto radio_ctrl = graph->get_block<uhd::rfnoc::radio_control>(radio_id);
    auto clutter_ctrl = graph->get_block<rfnoc::clutter_control>(clutter_id);
    
    graph->commit();
    std::cout << "✓ Bloki znalezione (Radio + Clutter)\n";
    std::cout << "✓ Graf zatwierdzony\n\n";
    
    // Radio configuration
    std::cout << "=== KONFIGURACJA RADIA (Kanał 1) ===\n";
    double freq = 1e9;    // 1 GHz
    double rate = 50e6;   // 50 MHz
    double gainTX = 65;
    double gainRX = 50;
    
    radio_ctrl->set_rx_frequency(freq, 1);
    radio_ctrl->set_tx_frequency(freq, 1);
    radio_ctrl->set_rate(rate);
    radio_ctrl->set_rx_gain(gainRX, 1);
    radio_ctrl->set_tx_gain(gainTX, 1);
    
    std::cout << "  Częstotliwość: " << (freq/1e9) << " GHz\n";
    std::cout << "  Sample rate:   " << (rate/1e6) << " MHz\n";
    std::cout << "  TX gain:       " << gainTX << " dB\n";
    std::cout << "  RX gain:       " << gainRX << " dB\n\n";
    
    // Enable FFT
    std::cout << "=== WŁĄCZANIE FFT ENGINE ===\n";
    clutter_ctrl->set_enable(true);
    std::cout << "✓ FFT enable = TRUE\n";
    
    std::cout << "⏰ Czekam 10ms na synchronizację enable signal przez CDC...\n";
    std::this_thread::sleep_for(std::chrono::milliseconds(10));
    std::cout << "✓ FFT engine gotowy do przyjmowania danych\n\n";
    
    // Start RX stream
    std::cout << "=== START RADIO RX STREAM (Kanał 1) ===\n";
    uhd::stream_args_t rx_stream_args("sc16", "sc16");
    rx_stream_args.channels = {1};

    
    uhd::stream_cmd_t stream_cmd(uhd::stream_cmd_t::STREAM_MODE_START_CONTINUOUS);
    stream_cmd.stream_now = true;
    radio_ctrl->issue_stream_cmd(stream_cmd,1);
    std::cout << "✓ Radio RX stream startował\n";
    std::cout << "  Dane wejściowe powinny teraz płynąć do FFT...\n\n";
    
    // ⚠️ CRITICAL INSIGHT: W RFNoC TX stream jest automatyczny (przez połączenia)
    // ALE: musimy sprawdzić czy Radio TX jest ENABLED i konsumuje dane!
    std::cout << "⚠️  UWAGA: Output path = FFT → FIFO(512) → NoC Shell → Radio TX\n";
    std::cout << "   Jeśli Radio TX nie konsumuje → FIFO pełne → backpressure → RX STOP!\n\n";
    
    // Monitor extended debug registers
    std::cout << "=== DEBUG REGISTER MONITORING (10 sekund) ===\n";
    std::cout << "Legenda:\n";
    std::cout << "  FSM format: {3'b0, buffer_state[2:0], zp_state[1:0]}\n";
    std::cout << "  Flags: [EN IR CFG] = [enable, input_ready, fft_configured]\n";
    std::cout << "  write_count: liczba próbek zapisanych do aktywnego bufora (max=4096)\n";
    std::cout << "  Total_Rx: całkowita liczba próbek odebranych przez FFT engine (lifetime counter)\n\n";
    
    std::cout << std::left << std::setw(8) << "Time"
              << std::setw(10) << "Frames"
              << std::setw(8) << "FSM"
              << std::setw(8) << "Wr_Cnt"
              << std::setw(10) << "Total_Rx"  // ✅ NEW: Total samples received
              << std::setw(12) << "Flags"
              << "Diagnosis\n";
    std::cout << std::string(80, '-') << "\n";  // Wider separator
    
    auto start_time = std::chrono::steady_clock::now();
    uint32_t prev_frames = 0;
    
    for (int i = 0; i < 20; i++) {
        auto now = std::chrono::steady_clock::now();
        auto elapsed_ms = std::chrono::duration_cast<std::chrono::milliseconds>(now - start_time).count();
        
        // Read all registers
        uint32_t frames = clutter_ctrl->get_frame_count();
        uint8_t fsm = clutter_ctrl->get_fsm_state();
        uint16_t write_count = clutter_ctrl->get_write_count();
        uint8_t flags = clutter_ctrl->get_debug_flags();
        uint32_t total_samples = clutter_ctrl->get_total_input_samples();  // ✅ NEW
        
        bool enable_sync = (flags & 0x01) != 0;
        bool input_ready = (flags & 0x02) != 0;
        bool fft_configured = (flags & 0x04) != 0;
        
        // Decode FSM
        uint8_t buffer_state = (fsm >> 2) & 0x07;
        uint8_t zp_state = fsm & 0x03;
        
        std::string buffer_name;
        switch(buffer_state) {
            case 0: buffer_name = "IDLE"; break;
            case 1: buffer_name = "FILL_PING"; break;
            case 2: buffer_name = "FILL_PONG"; break;
            case 3: buffer_name = "READ_PING"; break;
            case 4: buffer_name = "READ_PONG"; break;
            default: buffer_name = "UNKNOWN";
        }
        
        // Diagnosis (enhanced with total_samples tracking)
        std::string diagnosis;
        static uint32_t prev_total_samples = 0;
        bool samples_increasing = (total_samples > prev_total_samples);
        prev_total_samples = total_samples;
        
        if (frames > prev_frames) {
            diagnosis = "✅ WORKING!";
        } else if (!enable_sync) {
            diagnosis = "❌ Enable not synced!";
        } else if (!input_ready) {
            diagnosis = "❌ Input NOT ready!";
        } else if (!fft_configured) {
            diagnosis = "⚠️ FFT config not accepted";
        } else if (total_samples == 0 || (write_count == 0 && buffer_state == 1 && !samples_increasing)) {
            diagnosis = "❌ No RX data arriving!";
        } else if (write_count > 0 && write_count < 4096 && buffer_state == 1) {
            if (samples_increasing) {
                diagnosis = boost::str(boost::format("⏳ Filling... (%d/4096)") % write_count);
            } else {
                diagnosis = boost::str(boost::format("🔴 STUCK at %d - Radio RX STOPPED!") % write_count);
            }
        } else if (buffer_state == 0) {
            diagnosis = "💤 FSM in IDLE";
        } else {
            diagnosis = "❓ Unknown issue";
        }
        
        // Print row (with TOTAL samples)
        std::cout << std::left << std::setw(8) << (elapsed_ms/1000.0) << "s"
                  << std::setw(10) << frames
                  << "0x" << std::hex << std::setw(4) << (int)fsm << std::dec
                  << std::setw(8) << write_count
                  << std::setw(10) << total_samples << "  "  // ✅ NEW column
                  << "[" << (enable_sync ? "1" : "0")
                  << (input_ready ? "1" : "0") 
                  << (fft_configured ? "1" : "0") << "]    "
                  << diagnosis << "\n";
        
        prev_frames = frames;
        std::this_thread::sleep_for(std::chrono::milliseconds(500));
    }
    
    std::cout << "\n=== ANALIZA KOŃCOWA ===\n";
    
    // Final read
    uint32_t final_frames = clutter_ctrl->get_frame_count();
    uint8_t final_fsm = clutter_ctrl->get_fsm_state();
    uint16_t final_write_count = clutter_ctrl->get_write_count();
    uint8_t final_flags = clutter_ctrl->get_debug_flags();
    uint32_t final_total_samples = clutter_ctrl->get_total_input_samples();  // ✅ NEW
    
    uint8_t buf_state = (final_fsm >> 2) & 0x07;
    
    if (final_frames > 0) {
        std::cout << "✅ SUCCESS: FFT przetwarza dane poprawnie!\n";
        std::cout << "   Frames processed: " << final_frames << "\n";
    } else {
        std::cout << "❌ FAILURE: FFT nie przetwarza danych\n\n";
        std::cout << "Root cause diagnosis:\n";
        
        if (!(final_flags & 0x01)) {
            std::cout << "  🔴 CRITICAL: enable nie jest synchronized!\n";
            std::cout << "     → Problem CDC synchronizer lub timing\n";
        }
        
        if (!(final_flags & 0x02)) {
            std::cout << "  🔴 CRITICAL: input_ready = FALSE\n";
            std::cout << "     → FFT nie akceptuje danych wejściowych\n";
            std::cout << "     → Sprawdź: buffer_state, enable, FSM logic\n";
        }
        
        if (!(final_flags & 0x04)) {
            std::cout << "  ⚠️  WARNING: fft_configured = FALSE\n";
            std::cout << "     → FFT IP nie zaakceptował konfiguracji\n";
            std::cout << "     → s_axis_config_tready nie był HIGH\n";
        }
        
        if (final_total_samples == 0) {
            std::cout << "  🔴 CRITICAL: total_samples = 0 - BRAK DANYCH OD RADIO RX!\n";
            std::cout << "     → Radio RX stream nie działa\n";
            std::cout << "     → Sprawdź: Radio config, TX signal source\n";
        } else if (final_write_count == 0 && buf_state == 1) {
            std::cout << "  🔴 CRITICAL: write_count = 0 (ale total_samples=" << final_total_samples << ")\n";
            std::cout << "     → Dane przyszły ale buffer się zresetował?\n";
            std::cout << "     → Sprawdź: deadlock timeout logic\n";
        } else if (final_write_count > 0 && final_write_count < 4096) {
            std::cout << "  🔴 STUCK: write_count = " << final_write_count << "/4096 (total_rx=" << final_total_samples << ")\n";
            std::cout << "     → Radio RX ZATRZYMAŁ SIĘ (context FIFO full?)\n";
            std::cout << "     → FIX: Zwiększ CONTEXT_FIFO_SIZE w noc_shell (obecnie 2→128)\n";
            std::cout << "     → Backpressure z NoC Shell gdy FFT czeka na pełny buffer\n";
        }
    }
    
    std::cout << "\n";
    return EXIT_SUCCESS;
}
