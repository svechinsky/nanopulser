`timescale 1ns / 1ps
module pulser500khz(
    input  wire clk,        // 40 MHz onboard oscillator
    input  wire EXTRG,      // external trigger (unused)
    input  wire btn_wave,   // WAVE button (active-low)
    input  wire btn_freq,   // FREQ button (active-low)
    input  wire btn_ena,    // ENABLE button (active-low)
    output reg  INA,        // MD1822 positive drive (P_IN)
    output reg  INB,        // MD1822 negative drive (N_IN)
    output reg  INC,        // MD1822 damping control
    output wire IND,        // MD1822 damping control (mirrors INC)
    output wire PE,         // MD1822 pulse enable (active-high)
    output wire LED1,       // duty cycle indicator (active-high)
    output wire LED2,       // duty cycle indicator (active-high)
    output wire LED3,       // duty cycle indicator (active-high)
    output wire LED_ENA,    // enable state indicator (active-high)
    output wire LED_PWR     // power indicator (active-high)
);

// ── Parameters ──────────────────────────────────────────────────
parameter PRF_S1 = 25;   // stage 1 divisor (S1*S2*S3 = 40000 → 1 kHz @ 40 MHz)
parameter PRF_S2 = 40;   // stage 2 divisor
parameter PRF_S3 = 40;   // stage 3 divisor
parameter DEAD_TIME  = 2;      // 50 ns dead time (2 clocks @ 40 MHz)

// ── Tie-offs ────────────────────────────────────────────────────
reg       enabled = 1'b0;  // power-up: disabled

assign PE = enabled;       // PE high = MD1822 outputs active
assign LED_PWR = 1'b1;    // always on (active-high)
assign IND = INC;          // both damping pins driven identically

wire por_done;   // forward declaration (driven after PRF counter)
reg  prf_wrap = 1'b0;  // forward declaration (driven in PRF counter)

// ── Button synchronizers, debounce & edge detectors ─────────────
reg [1:0] freq_sync = 2'b00, wave_sync = 2'b00, ena_sync = 2'b00;
reg       freq_deb = 1'b1, wave_deb = 1'b1, ena_deb = 1'b1;  // debounced (idle high)
reg       freq_d = 1'b1, wave_d = 1'b1, ena_d = 1'b1;        // delayed debounced

// Two-stage synchronizer (every clock)
always @(posedge clk) begin
    if (por_done) begin
        freq_sync <= {freq_sync[0], btn_freq};
        wave_sync <= {wave_sync[0], btn_wave};
        ena_sync  <= {ena_sync[0],  btn_ena};
    end
end

// Debounce: sample synchronized output once per prf_wrap (1 kHz).
// Buttons can only change state at 1 ms intervals, filtering
// sub-millisecond noise coupled from INA/INB switching.
always @(posedge clk) begin
    if (por_done & prf_wrap) begin
        freq_deb <= freq_sync[1];
        wave_deb <= wave_sync[1];
        ena_deb  <= ena_sync[1];
    end
end

// Edge detect on debounced signals
always @(posedge clk) begin
    freq_d <= freq_deb;
    wave_d <= wave_deb;
    ena_d  <= ena_deb;
end

wire freq_press = freq_d & ~freq_deb;  // falling edge of debounced
wire wave_press = wave_d & ~wave_deb;
wire ena_press  = ena_d  & ~ena_deb;

// ── Mode registers ──────────────────────────────────────────────
reg       freq_sel = 1'b1;   // 0=400kHz, 1=500kHz  (power-up: 500kHz)
reg [1:0] duty_sel = 2'd0;  // 0=1%, 1=5%, 2=15%, 3=30%     (power-up: 1%)

always @(posedge clk) begin
    if (ena_press)  enabled  <= ~enabled;
    if (freq_press) freq_sel <= ~freq_sel;
    if (wave_press) duty_sel <= (duty_sel == 2'd3) ? 2'd0 : duty_sel + 1'b1;
end

// ── Combinational parameter lookup ──────────────────────────────
// half_limit:  half_cnt comparison value (half_period − 2, for registered wrap detect)
// burst_limit: hcycle_cnt comparison value (half_cycles − 1, for registered burst-end detect)
reg [5:0] half_limit;
reg [8:0] burst_limit;

always @(*) begin
    half_limit = freq_sel ? 6'd38 : 6'd48;  // 500kHz: 40−2, 400kHz: 50−2

    case ({freq_sel, duty_sel})
        // 400 kHz
        3'b0_00: burst_limit = 9'd7;
        3'b0_01: burst_limit = 9'd39;
        3'b0_10: burst_limit = 9'd119;
        3'b0_11: burst_limit = 9'd239;
        // 500 kHz
        3'b1_00: burst_limit = 9'd9;
        3'b1_01: burst_limit = 9'd49;
        3'b1_10: burst_limit = 9'd149;
        3'b1_11: burst_limit = 9'd299;
        default: burst_limit = 9'd49;
    endcase
end

// Register half_limit for timing closure (register-to-register compare path).
// burst_limit stays combinational; its comparison terminates at registered burst_last.
reg [5:0] half_limit_r = 6'd38;   // default matches freq_sel=1 (500kHz)
always @(posedge clk)
    half_limit_r <= half_limit;

// ── PRF counter (three-stage prescaler, free-running) ────────
// Split 40000 = 25 × 40 × 40 so each counter is ≤6 bits wide.
// Registered carries (s1_tick, s2_tick) prevent the fitter from
// collapsing zero-detect logic across stage boundaries.
reg [4:0] prf_s1  = PRF_S1 - 1;
reg [5:0] prf_s2  = PRF_S2 - 1;
reg [5:0] prf_s3  = PRF_S3 - 1;
reg       s1_tick  = 1'b0;   // registered carry from stage 1
reg       s2_tick  = 1'b0;   // registered carry from stages 1&2
// prf_wrap declared above (forward declaration for debounce block)

always @(posedge clk) begin
    // Registered carries (1-clock delayed zero-detects)
    s1_tick  <= ~|prf_s1;
    s2_tick  <= s1_tick & ~|prf_s2;
    prf_wrap <= s2_tick & ~|prf_s3;

    // Stage 1: free-running, 25-cycle prescaler
    if (~|prf_s1)
        prf_s1 <= PRF_S1 - 1;
    else
        prf_s1 <= prf_s1 - 1'b1;

    // Stage 2: ticks on registered stage-1 carry
    if (s1_tick) begin
        if (~|prf_s2)
            prf_s2 <= PRF_S2 - 1;
        else
            prf_s2 <= prf_s2 - 1'b1;
    end

    // Stage 3: ticks on registered stage-1&2 carry
    if (s2_tick) begin
        if (~|prf_s3)
            prf_s3 <= PRF_S3 - 1;
        else
            prf_s3 <= prf_s3 - 1'b1;
    end
end

// ── Power-on blanking (suppress false button edges at startup) ──
// Piggybacks on PRF counter: counts 3-bit prf_wraps (~7 ms blanking).
reg [2:0] por_cnt  = 3'd0;
assign    por_done = &por_cnt;          // high when por_cnt == 7 (~7 ms)
always @(posedge clk)
    if (prf_wrap & !por_done) por_cnt <= por_cnt + 1'b1;

// ── Burst timing (up-counters) ─────────────────────────────────
reg [5:0] half_cnt   = 6'd0;   // counts 0 → half_period−1 within each half-cycle
reg [8:0] hcycle_cnt = 9'd0;   // counts 0 → half_cycles−1 across half-cycles
reg       pulsing    = 1'b0;
wire      pol = hcycle_cnt[0];  // 0 = positive (INA), 1 = negative (INB)

// Registered wrap detects (evaluated one cycle early, breaks combinational paths)
reg half_last  = 1'b0;         // high during the final clock of each half-cycle
reg burst_last = 1'b0;         // high during the final half-cycle of the burst

always @(posedge clk) begin
    half_last  <= (half_cnt == half_limit_r);     // now register-to-register
    burst_last <= (hcycle_cnt == burst_limit);     // unchanged
end

always @(posedge clk) begin
    if (prf_wrap) begin
        half_cnt   <= 6'd0;
        hcycle_cnt <= 9'd0;
        pulsing    <= enabled;
    end else if (pulsing) begin
        if (half_last) begin
            half_cnt <= 6'd0;
            if (burst_last)
                pulsing <= 1'b0;
            else
                hcycle_cnt <= hcycle_cnt + 1'b1;
        end else begin
            half_cnt <= half_cnt + 1'b1;
        end
    end
end

// ── Output drive with dead time ─────────────────────────────────
// Dead time: first DEAD_TIME clocks of each half-cycle (after polarity switch)
wire in_dead_time = ~|half_cnt[5:1];   // half_cnt < 2, costs 1 product term
wire drive_active = pulsing & ~in_dead_time;

// ── Post-burst damping ──────────────────────────────────────────
// INC/IND high whenever enabled but not actively pulsing (inter-burst gap).
wire damping = ~pulsing & enabled;

always @(posedge clk) begin
    INA <= drive_active & ~pol;
    INB <= drive_active &  pol;
    INC <= damping;
end

// ── LED output (active-high) ──────────────────────────────────
// 1%=LED1, 5%=LED2, 15%=LED3, 30%=LED1+LED2
assign LED1 = (duty_sel == 2'd0) | (duty_sel == 2'd3);
assign LED2 = (duty_sel == 2'd1) | (duty_sel == 2'd3);
assign LED3 = (duty_sel == 2'd2);

assign LED_ENA = enabled;  // active-high: lit when enabled

endmodule
