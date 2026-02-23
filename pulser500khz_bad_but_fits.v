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
    output wire LED1,       // duty cycle indicator (active-low)
    output wire LED2,       // duty cycle indicator (active-low)
    output wire LED3,       // duty cycle indicator (active-low)
    output wire LED_ENA,    // enable state indicator (active-low)
    output wire LED_PWR     // power indicator (active-low)
);

// ── Parameters ──────────────────────────────────────────────────
parameter PRF_S1 = 25;   // stage 1 divisor (S1*S2*S3 = 40000 → 1 kHz @ 40 MHz)
parameter PRF_S2 = 40;   // stage 2 divisor
parameter PRF_S3 = 40;   // stage 3 divisor
parameter DEAD_TIME  = 4;      // 100 ns dead time (4 clocks @ 40 MHz)

// ── Tie-offs ────────────────────────────────────────────────────
reg       enabled = 1'b0;  // power-up: disabled

assign PE = enabled;       // PE high = MD1822 outputs active
assign LED_PWR = 1'b1;    // always on (active-high)
assign IND = INC;          // both damping pins driven identically

wire por_done;  // forward declaration (driven after PRF counter)

// ── Button synchronizers & edge detectors ───────────────────────
reg [1:0] freq_sync = 2'b00, wave_sync = 2'b00, ena_sync = 2'b00;
reg       freq_d = 1'b0, wave_d = 1'b0, ena_d = 1'b0;

always @(posedge clk) begin
	if (por_done) begin
		 freq_sync <= {freq_sync[0], btn_freq};
		 wave_sync <= {wave_sync[0], btn_wave};
		 ena_sync  <= {ena_sync[0],  btn_ena};
		 freq_d    <= freq_sync[1];
		 wave_d    <= wave_sync[1];
		 ena_d     <= ena_sync[1];
	end
end

wire freq_press = freq_d & ~freq_sync[1];  // falling edge
wire wave_press = wave_d & ~wave_sync[1];
wire ena_press  = ena_d  & ~ena_sync[1];

// ── Mode registers ──────────────────────────────────────────────
reg       freq_sel = 1'b1;   // 0=400kHz, 1=500kHz  (power-up: 500kHz)
reg [1:0] duty_sel = 2'd0;  // 0=1%, 1=5%, 2=15%, 3=30%     (power-up: 1%)

always @(posedge clk) begin
    if (ena_press)  enabled  <= ~enabled;
    if (freq_press) freq_sel <= ~freq_sel;
    if (wave_press) duty_sel <= (duty_sel == 2'd3) ? 2'd0 : duty_sel + 1'b1;
end

// ── Combinational parameter lookup (pre-subtracted for comparators) ─
reg [5:0] half_period_m1;
reg [8:0] half_cycles_m1;

always @(*) begin
    half_period_m1 = freq_sel ? 6'd39 : 6'd49;  // 500kHz:40-1, 400kHz:50-1

    case ({freq_sel, duty_sel})
        // 400 kHz
        3'b0_00: half_cycles_m1 = 9'd7;
        3'b0_01: half_cycles_m1 = 9'd39;
        3'b0_10: half_cycles_m1 = 9'd119;
        3'b0_11: half_cycles_m1 = 9'd239;
        // 500 kHz
        3'b1_00: half_cycles_m1 = 9'd9;
        3'b1_01: half_cycles_m1 = 9'd49;
        3'b1_10: half_cycles_m1 = 9'd149;
        3'b1_11: half_cycles_m1 = 9'd299;
        default: half_cycles_m1 = 9'd49;
    endcase
end

// ── PRF counter (three-stage prescaler, free-running) ────────
// Split 40000 = 25 × 40 × 40 so each counter is ≤6 bits wide.
// Registered carries (s1_tick, s2_tick) prevent the fitter from
// collapsing zero-detect logic across stage boundaries.
reg [4:0] prf_s1  = PRF_S1 - 1;
reg [5:0] prf_s2  = PRF_S2 - 1;
reg [5:0] prf_s3  = PRF_S3 - 1;
reg       s1_tick;     // registered carry from stage 1
reg       s2_tick;     // registered carry from stages 1&2
reg       prf_wrap;    // registered 1 kHz tick (prevents PT explosion in consumers)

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
// Piggybacks on PRF counter: counts 5 prf_wraps (~5 ms blanking).
reg [4:0] por_cnt  = 5'd0;
assign    por_done = por_cnt[4];         // high after 5th prf_wrap (MSB only → no collapsing)
always @(posedge clk)
    if (prf_wrap & !por_done) por_cnt <= por_cnt + 1'b1;

// ── Burst timing ────────────────────────────────────────────────
// Down-counters: loaded from LUT, count to zero.
// Zero-detect (~|cnt) uses 1 product term vs expensive muxed equality.
reg [5:0] half_cnt;
reg [8:0] hcycle_cnt;
reg       pulsing;

wire half_done  = ~|half_cnt;    // half_cnt == 0
wire burst_done = ~|hcycle_cnt;  // hcycle_cnt == 0

always @(posedge clk) begin
    if (prf_wrap) begin
        half_cnt   <= half_period_m1;
        hcycle_cnt <= half_cycles_m1;
        pulsing    <= enabled;
    end else if (pulsing) begin
        if (half_done) begin
            half_cnt <= half_period_m1;
            if (burst_done)
                pulsing <= 1'b0;
            else
                hcycle_cnt <= hcycle_cnt - 1'b1;
        end else begin
            half_cnt <= half_cnt - 1'b1;
        end
    end
end

// ── Output drive with dead time ─────────────────────────────────
// Dead time is the last 4 clocks of each half-cycle (before transition)
wire in_dead_time = (half_cnt < DEAD_TIME);
wire drive_active = pulsing & ~in_dead_time;
wire damping      = ~pulsing & enabled;
// All half_cycles_m1 values are odd, so ~bit[0] gives correct
// starting polarity (positive first)
wire pol          = ~hcycle_cnt[0];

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
