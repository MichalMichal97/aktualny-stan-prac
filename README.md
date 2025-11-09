w końcu jakaś zmiana. az nie moge uwierzyć. nie jest jeszcze dobrze ale rx świeci się caly czas i tak wyglada log ✓ Bloki znalezione (Radio + Clutter)
✓ Graf zatwierdzony

=== KONFIGURACJA RADIA (Kanał 1) ===
  Częstotliwość: 1 GHz
  Sample rate:   50 MHz
  TX gain:       65 dB
  RX gain:       50 dB

=== WŁĄCZANIE FFT ENGINE ===
✓ FFT enable = TRUE
⏰ Czekam 10ms na synchronizację enable signal przez CDC...
[INFO] [CLUTTER_SIMPLE] FFT enabled
✓ FFT engine gotowy do przyjmowania danych

=== START RADIO RX STREAM (Kanał 1) ===
✓ Radio RX stream startował
  Dane wejściowe powinny teraz płynąć do FFT...

⚠️  UWAGA: Output path = FFT → FIFO(512) → NoC Shell → Radio TX
   Jeśli Radio TX nie konsumuje → FIFO pełne → backpressure → RX STOP!

=== DEBUG REGISTER MONITORING (10 sekund) ===
Legenda:
  FSM format: {3'b0, buffer_state[2:0], zp_state[1:0]}
  Flags: [EN IR CFG] = [enable, input_ready, fft_configured]
  write_count: liczba próbek zapisanych do aktywnego bufora (max=4096)
  Total_Rx: całkowita liczba próbek odebranych przez FFT engine (lifetime counter)

Time    Frames    FSM     Wr_Cnt  Total_Rx  Flags       Diagnosis
--------------------------------------------------------------------------------
0       s0         0x4   0       56893       [111]    ❓ Unknown issue
0.503   s0         0x4   1016    12633960    [111]    ⏳ Filling... (1016/4096)
1.006   s0         0x4   890     8416536     [111]    🔴 STUCK at 890 - Radio RX STOPPED!
1.508   s0         0x4   1016    4228576     [111]    🔴 STUCK at 1016 - Radio RX STOPPED!
2.012   s0         0x4   1016    25376       [111]    🔴 STUCK at 1016 - Radio RX STOPPED!
2.515   s0         0x4   1016    12610568    [111]    ⏳ Filling... (1016/4096)
3.018   s0         0x4   1016    8401272     [111]    🔴 STUCK at 1016 - Radio RX STOPPED!
3.521   s0         0x4   0       4197056     [111]    ❌ No RX data arriving!
4.024   s0         0x4   1016    1984        [111]    🔴 STUCK at 1016 - Radio RX STOPPED!
4.527   s0         0x4   536     12569904    [111]    ⏳ Filling... (536/4096)
5.031   s0         0x4   1016    8394136     [111]    🔴 STUCK at 1016 - Radio RX STOPPED!
5.534   s0         0x4   1016    4204350     [111]    🔴 STUCK at 1016 - Radio RX STOPPED!
6.037   s0         0x4   1015    16774096    [111]    ⏳ Filling... (1015/4096)
6.54    s0         0x4   1016    12570896    [111]    🔴 STUCK at 1016 - Radio RX STOPPED!
7.043   s0         0x4   1016    8362616     [111]    🔴 STUCK at 1016 - Radio RX STOPPED!
7.546   s0         0x4   1016    4156368     [111]    🔴 STUCK at 1016 - Radio RX STOPPED!
8.049   s0         0x4   1016    16733432    [111]    ⏳ Filling... (1016/4096)
8.552   s0         0x4   1016    12530721    [111]    🔴 STUCK at 1016 - Radio RX STOPPED!
9.055   s0         0x4   0       8331096     [111]    ❌ No RX data arriving!
9.558   s0         0x4   0       4122816     [111]    ❌ No RX data arriving!

=== ANALIZA KOŃCOWA ===
❌ FAILURE: FFT nie przetwarza danych

Root cause diagnosis:
  🔴 CRITICAL: write_count = 0 (ale total_samples=16699880)
     → Dane przyszły ale buffer się zresetował?
     → Sprawdź: deadlock timeout logic   

     taki jest log z aplikacji 
