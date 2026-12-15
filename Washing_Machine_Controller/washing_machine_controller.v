`timescale 1ns / 1ps


// Debounce module

module debounce #(
    parameter DEBOUNCE_LIMIT = 1_000_000 
)(
    input  wire clk,
    input  wire rst,
    input  wire noisy_in,
    output reg  clean_out
);

    localparam CNT_W = $clog2(DEBOUNCE_LIMIT + 1);

    reg sync_0, sync_1;
    reg [CNT_W-1:0] count;

   
    always @(posedge clk) begin
        if (rst) begin
            sync_0 <= 1'b0;
            sync_1 <= 1'b0;
        end
        else begin
            sync_0 <= noisy_in;
            sync_1 <= sync_0;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            count     <= {CNT_W{1'b0}};
            clean_out <= 1'b0;
        end
        else if (sync_1 != clean_out) begin
           
            if (count == DEBOUNCE_LIMIT - 1) begin
                clean_out <= sync_1;
                count     <= {CNT_W{1'b0}};
            end
            else begin
                count <= count + 1'b1;
            end
        end
        else begin
            
            count <= {CNT_W{1'b0}};
        end
    end

endmodule



// Clock divider

module clk_divider #(
    parameter integer CLK_FREQ_HZ  = 50_000_000,
    parameter integer TICK_FREQ_HZ = 1
)(
    input  wire clk,
    input  wire rst,
    output reg  tick
);

    localparam integer DIVIDE_MAX = (CLK_FREQ_HZ / TICK_FREQ_HZ) - 1;
    localparam CNT_W = $clog2(DIVIDE_MAX + 1);

    reg [CNT_W-1:0] count;

    always @(posedge clk) begin
        if (rst) begin
            count <= {CNT_W{1'b0}};
            tick  <= 1'b0;
        end
        else if (count == DIVIDE_MAX) begin
            count <= {CNT_W{1'b0}};
            tick  <= 1'b1;
        end
        else begin
            count <= count + 1'b1;
            tick  <= 1'b0;
        end
    end

endmodule


module washing_machine_controller #(
    parameter DRAIN_TICKS   = 5,
    parameter DONE_TICKS    = 5,
    parameter CLK_FREQ_HZ   = 50_000_000,
    parameter TICK_FREQ_HZ  = 1,          
    parameter DEBOUNCE_MS   = 20         
)(
    input wire clk,
    input wire rst,
    input wire start,
    input wire lid_closed,
    input wire water_full,
    input wire wash_done,
    input wire rinse_done,
    input wire spin_done,
    input wire cancel,

    output reg fill_valve,
    output reg wash_motor,
    output reg drain_pump,
    output reg spin_motor,
    output reg done,
    output reg locked,

    output reg [3:0] state_dbg,
    output reg [3:0] digit,
    output reg [7:0] Seven_Seg
);

  
    // State Definitions
    

    localparam [3:0]
        S_IDLE   = 4'd0,
        S_FILL   = 4'd1,
        S_WASH   = 4'd2,
        S_DRAIN1 = 4'd3,
        S_RINSE  = 4'd4,
        S_DRAIN2 = 4'd5,
        S_SPIN   = 4'd6,
        S_DONE   = 4'd7,
        S_PAUSE  = 4'd8;

    reg [3:0] state_q;
    reg [3:0] resume_state_q;
    reg [15:0] timer_q;

    wire drain_timer_done = (timer_q >= DRAIN_TICKS - 1);
    wire done_timer_done  = (timer_q >= DONE_TICKS - 1);

    wire active_state = (state_q != S_IDLE) &&
                        (state_q != S_DONE) &&
                        (state_q != S_PAUSE);

    
    // Input Debouncing
    

    localparam integer DEBOUNCE_LIMIT = (CLK_FREQ_HZ / 1000) * DEBOUNCE_MS;

    wire start_db;
    wire lid_closed_db;
    wire cancel_db;

    debounce #(.DEBOUNCE_LIMIT(DEBOUNCE_LIMIT)) db_start (
        .clk       (clk),
        .rst       (rst),
        .noisy_in  (start),
        .clean_out (start_db)
    );

    debounce #(.DEBOUNCE_LIMIT(DEBOUNCE_LIMIT)) db_lid_closed (
        .clk       (clk),
        .rst       (rst),
        .noisy_in  (lid_closed),
        .clean_out (lid_closed_db)
    );

    debounce #(.DEBOUNCE_LIMIT(DEBOUNCE_LIMIT)) db_cancel (
        .clk       (clk),
        .rst       (rst),
        .noisy_in  (cancel),
        .clean_out (cancel_db)
    );

    
    // Clock Divider (real-time timer tick)
    

    wire tick;

    clk_divider #(
        .CLK_FREQ_HZ  (CLK_FREQ_HZ),
        .TICK_FREQ_HZ (TICK_FREQ_HZ)
    ) tick_gen (
        .clk  (clk),
        .rst  (rst),
        .tick (tick)
    );

   
    // Sequential Logic
   

    always @(posedge clk) begin

        if (rst) begin
            state_q        <= S_IDLE;
            resume_state_q <= S_IDLE;
            timer_q        <= 16'd0;
        end
        else begin

            if (cancel_db) begin
                state_q        <= S_IDLE;
                resume_state_q <= S_IDLE;
                timer_q        <= 16'd0;
            end

            else if (!lid_closed_db && active_state) begin
                resume_state_q <= state_q;
                state_q        <= S_PAUSE;
                timer_q        <= 16'd0;
            end

            else begin

                case(state_q)

                    S_IDLE: begin
                        timer_q <= 16'd0;
                        if(start_db && lid_closed_db)
                            state_q <= S_FILL;
                    end

                    S_FILL: begin
                        timer_q <= 16'd0;
                        if(water_full)
                            state_q <= S_WASH;
                    end

                    S_WASH: begin
                        timer_q <= 16'd0;
                        if(wash_done)
                            state_q <= S_DRAIN1;
                    end

                    S_DRAIN1: begin
                        if(drain_timer_done) begin
                            state_q <= S_RINSE;
                            timer_q <= 16'd0;
                        end
                        else if(tick)
                            timer_q <= timer_q + 1;
                    end

                    S_RINSE: begin
                        timer_q <= 16'd0;
                        if(rinse_done)
                            state_q <= S_DRAIN2;
                    end

                    S_DRAIN2: begin
                        if(drain_timer_done) begin
                            state_q <= S_SPIN;
                            timer_q <= 16'd0;
                        end
                        else if(tick)
                            timer_q <= timer_q + 1;
                    end

                    S_SPIN: begin
                        timer_q <= 16'd0;
                        if(spin_done)
                            state_q <= S_DONE;
                    end

                    S_DONE: begin
                        if(done_timer_done) begin
                            state_q <= S_IDLE;
                            timer_q <= 16'd0;
                        end
                        else if(tick)
                            timer_q <= timer_q + 1;
                    end

                    S_PAUSE: begin
                        timer_q <= 16'd0;
                        if(lid_closed_db)
                            state_q <= resume_state_q;
                    end

                    default: begin
                        state_q <= S_IDLE;
                        timer_q <= 16'd0;
                    end

                endcase
            end
        end
    end

    
    // Output Logic
    

    always @(*) begin

        fill_valve = 0;
        wash_motor = 0;
        drain_pump = 0;
        spin_motor = 0;
        done       = 0;
        locked     = 0;

        state_dbg = state_q;

        case(state_q)

            S_IDLE: begin
            end

            S_FILL: begin
                fill_valve = 1;
                locked = 1;
            end

            S_WASH: begin
                wash_motor = 1;
                locked = 1;
            end

            S_DRAIN1: begin
                drain_pump = 1;
                locked = 1;
            end

            S_RINSE: begin
                wash_motor = 1;
                locked = 1;
            end

            S_DRAIN2: begin
                drain_pump = 1;
                locked = 1;
            end

            S_SPIN: begin
                spin_motor = 1;
                locked = 1;
            end

            S_DONE: begin
                done = 1;
            end

            S_PAUSE: begin
            end

            default: begin
            end

        endcase

    end


// 7 Segment Display 


    localparam [7:0]
        SEG_BLANK = 8'b11111111,
        SEG_A     = 8'b10001000,
        SEG_D     = 8'b10100001,
        SEG_E     = 8'b10000110,
        SEG_F     = 8'b10001110,
        SEG_H     = 8'b10001001,
        SEG_I     = 8'b11001111, 
        SEG_L     = 8'b11000111,
        SEG_N     = 8'b10101011, 
        SEG_O     = 8'b11000000,
        SEG_P     = 8'b10001100,
        SEG_R     = 8'b10101111, 
        SEG_S     = 8'b10010010,
        SEG_U     = 8'b11000001, 
        SEG_W     = 8'b11010101, 
        SEG_DASH  = 8'b10111111;


    wire mux_tick;
    clk_divider #(
        .CLK_FREQ_HZ  (CLK_FREQ_HZ),
        .TICK_FREQ_HZ (1000)
    ) mux_tick_gen (
        .clk  (clk),
        .rst  (rst),
        .tick (mux_tick)
    );

    reg [1:0] digit_sel;

    always @(posedge clk) begin
        if (rst)
            digit_sel <= 2'd0;
        else if (mux_tick)
            digit_sel <= digit_sel + 2'd1;
    end

 
    reg [7:0] seg_char;

    always @(*) begin
        case(state_q)

            S_IDLE: begin
                case(digit_sel)
                    2'd0: seg_char = SEG_I;
                    2'd1: seg_char = SEG_D;
                    2'd2: seg_char = SEG_L;
                    2'd3: seg_char = SEG_E;
                endcase
            end

            S_FILL: begin 
                case(digit_sel)
                    2'd0: seg_char = SEG_F;
                    2'd1: seg_char = SEG_I;
                    2'd2: seg_char = SEG_L;
                    2'd3: seg_char = SEG_L;
                endcase
            end

            S_WASH: begin 
                case(digit_sel)
                    2'd0: seg_char = SEG_W;
                    2'd1: seg_char = SEG_A;
                    2'd2: seg_char = SEG_S;
                    2'd3: seg_char = SEG_H;
                endcase
            end

            S_DRAIN1: begin 
                case(digit_sel)
                    2'd0: seg_char = SEG_D;
                    2'd1: seg_char = SEG_R;
                    2'd2: seg_char = SEG_N;
                    2'd3: seg_char = 8'b11111001; // "1"
                endcase
            end

            S_RINSE: begin
                case(digit_sel)
                    2'd0: seg_char = SEG_R;
                    2'd1: seg_char = SEG_N;
                    2'd2: seg_char = SEG_S;
                    2'd3: seg_char = SEG_E;
                endcase
            end

            S_DRAIN2: begin 
                case(digit_sel)
                    2'd0: seg_char = SEG_D;
                    2'd1: seg_char = SEG_R;
                    2'd2: seg_char = SEG_N;
                    2'd3: seg_char = 8'b10100100; // "2"
                endcase
            end

            S_SPIN: begin 
                case(digit_sel)
                    2'd0: seg_char = SEG_S;
                    2'd1: seg_char = SEG_P;
                    2'd2: seg_char = SEG_I;
                    2'd3: seg_char = SEG_N;
                endcase
            end

            S_DONE: begin 
                case(digit_sel)
                    2'd0: seg_char = SEG_D;
                    2'd1: seg_char = SEG_O;
                    2'd2: seg_char = SEG_N;
                    2'd3: seg_char = SEG_E;
                endcase
            end

            S_PAUSE: begin 
                case(digit_sel)
                    2'd0: seg_char = SEG_P;
                    2'd1: seg_char = SEG_A;
                    2'd2: seg_char = SEG_U;
                    2'd3: seg_char = SEG_S;
                endcase
            end

            default: seg_char = SEG_DASH;

        endcase
    end

    always @(*) begin
        Seven_Seg = seg_char;

        case(digit_sel)
            2'd0: digit = 4'b0001; 
            2'd1: digit = 4'b0010;
            2'd2: digit = 4'b0100;
            2'd3: digit = 4'b1000;
        endcase
    end

endmodule
