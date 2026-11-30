module fan_test_top #(
    parameter int unsigned SYS_CLK_HZ = 200_000_000,
    parameter int unsigned UART_BAUD  = 9_600
)
(
    input  logic sys_clk_p,
    input  logic sys_clk_n,

    input  logic uart_rxd,
    output logic uart_txd,

    inout  tri   i2c_sda,
    output tri   i2c_scl,

    output logic fan_pwm
);

// ==========================================================
// 官方板200MHz差分系统时钟
// ==========================================================

logic sys_clk;

IBUFDS u_sys_clk_ibufds
(
    .I  (sys_clk_p),
    .IB (sys_clk_n),
    .O  (sys_clk)
);

// ==========================================================
// FPGA配置后的内部复位
// 大约10ms
// ==========================================================

localparam int unsigned RESET_HOLD_CYCLES = SYS_CLK_HZ / 100;
localparam int unsigned RESET_CNT_WIDTH = $clog2(RESET_HOLD_CYCLES + 1);

logic [RESET_CNT_WIDTH-1:0] rst_cnt = '0;

logic rst_n = 1'b0;

always_ff @(posedge sys_clk)
begin

    if (!rst_n)
    begin

        if (
            rst_cnt >= RESET_HOLD_CYCLES - 1
        )
        begin
            rst_n <= 1'b1;
        end

        else
        begin
            rst_cnt <=
                rst_cnt + 1'b1;
        end
    end

end

// ==========================================================
// SHT30测量结果
// ==========================================================

logic signed [15:0]
    temp_x10;

logic [15:0]
    hum_x10;

logic
    sensor_valid;

logic
    peripheral_i2c_error;

// ==========================================================
// UART命令
//
// UART_BAUD-8N1
// fan auto
// fan manual 0~100
// ==========================================================

logic       cmd_auto;
logic       cmd_manual;
logic [7:0] cmd_manual_duty;

uart_fan_cmd #(
    .CLK_HZ (SYS_CLK_HZ),
    .BAUD   (UART_BAUD)
)
u_uart_fan_cmd
(
    .clk             (sys_clk),
    .rst_n           (rst_n),

    .uart_rxd        (uart_rxd),

    .cmd_auto        (cmd_auto),
    .cmd_manual      (cmd_manual),
    .cmd_manual_duty (cmd_manual_duty)
);

// 当前只需要接收命令，TX保持空闲高电平。
assign uart_txd = 1'b1;

// ==========================================================
// 温度→风扇百分比
//
// <20C       0%
// 20C        0%
// 21C        4%
// 22C        8%
// ...
// 44C        96%
// >=45C      100%
//
// 注意：按整摄氏度阶梯
// 例如25.1C和25.9C都为20%
// ==========================================================

function automatic logic [7:0] temp_to_duty
(
    input logic signed [15:0] t10,
    input logic               valid
);

    begin
        // 如果SHT30还没成功得到第一组有效数据，先让风扇100%。
        if (!valid)
            temp_to_duty = 8'd100;
        else if (t10 < 16'sd210)
            temp_to_duty = 8'd0;
        else if (t10 < 16'sd220)
            temp_to_duty = 8'd4;
        else if (t10 < 16'sd230)
            temp_to_duty = 8'd8;
        else if (t10 < 16'sd240)
            temp_to_duty = 8'd12;
        else if (t10 < 16'sd250)
            temp_to_duty = 8'd16;
        else if (t10 < 16'sd260)
            temp_to_duty = 8'd20;
        else if (t10 < 16'sd270)
            temp_to_duty = 8'd24;
        else if (t10 < 16'sd280)
            temp_to_duty = 8'd28;
        else if (t10 < 16'sd290)
            temp_to_duty = 8'd32;
        else if (t10 < 16'sd300)
            temp_to_duty = 8'd36;
        else if (t10 < 16'sd310)
            temp_to_duty = 8'd40;
        else if (t10 < 16'sd320)
            temp_to_duty = 8'd44;
        else if (t10 < 16'sd330)
            temp_to_duty = 8'd48;
        else if (t10 < 16'sd340)
            temp_to_duty = 8'd52;
        else if (t10 < 16'sd350)
            temp_to_duty = 8'd56;
        else if (t10 < 16'sd360)
            temp_to_duty = 8'd60;
        else if (t10 < 16'sd370)
            temp_to_duty = 8'd64;
        else if (t10 < 16'sd380)
            temp_to_duty = 8'd68;
        else if (t10 < 16'sd390)
            temp_to_duty = 8'd72;
        else if (t10 < 16'sd400)
            temp_to_duty = 8'd76;
        else if (t10 < 16'sd410)
            temp_to_duty = 8'd80;
        else if (t10 < 16'sd420)
            temp_to_duty = 8'd84;
        else if (t10 < 16'sd430)
            temp_to_duty = 8'd88;
        else if (t10 < 16'sd440)
            temp_to_duty = 8'd92;
        else if (t10 < 16'sd450)
            temp_to_duty = 8'd96;
        else
            temp_to_duty = 8'd100;
    end

endfunction

logic       mode_manual = 1'b0;
logic [7:0] manual_duty = 8'd0;

logic [7:0] auto_duty;

assign auto_duty =
    temp_to_duty(temp_x10, sensor_valid);

logic [7:0] duty = 8'd100;

always_ff @(posedge sys_clk)
begin
    if (!rst_n)
    begin
        mode_manual <= 1'b0;
        manual_duty <= 8'd0;

        duty <= 8'd100;
    end

    else
    begin
        if (cmd_auto)
        begin
            mode_manual <= 1'b0;

            duty <= auto_duty;
        end

        else if (cmd_manual)
        begin
            mode_manual <= 1'b1;
            manual_duty <= cmd_manual_duty;

            duty <= cmd_manual_duty;
        end

        else if (mode_manual)
        begin
            duty <= manual_duty;
        end

        else
        begin
            duty <= auto_duty;
        end
    end
end

// ==========================================================
// SHT30 + OLED控制器
// ==========================================================

sht30_oled_ctrl #(
    .CLK_HZ    (SYS_CLK_HZ),
    .I2C_HZ    (100_000),

    .OLED_ADDR (7'h3C),

    .SHT_ADDR  (7'h44)
)
u_sht30_oled_ctrl
(
    .clk          (sys_clk),

    .rst_n        (rst_n),

    .duty         (duty),
    .mode_manual  (mode_manual),

    .temp_x10     (temp_x10),

    .hum_x10      (hum_x10),

    .sensor_valid (sensor_valid),

    .i2c_error    (
        peripheral_i2c_error
    ),

    .i2c_sda      (i2c_sda),

    .i2c_scl      (i2c_scl)
);

// ==========================================================
// 25kHz FAN PWM
// ==========================================================

fan_pwm #(
    .CLK_HZ (SYS_CLK_HZ),

    .PWM_HZ (25_000)
)
u_fan_pwm
(
    .clk     (sys_clk),

    .duty    (duty),

    .pwm_out (fan_pwm)
);

endmodule

// ==========================================================
// UART command parser
//
// Accepts:
//   fan auto
//   fan manual 0..100
//
// Command is committed on CR or LF. Letters are case-insensitive.
// ==========================================================

module uart_fan_cmd #(
    parameter int unsigned CLK_HZ = 200_000_000,
    parameter int unsigned BAUD   = 9_600
)(
    input  logic      clk,
    input  logic      rst_n,

    input  logic      uart_rxd,

    output logic      cmd_auto,
    output logic      cmd_manual,
    output logic [7:0] cmd_manual_duty
);

localparam int unsigned CLKS_PER_BIT =
    (CLK_HZ + (BAUD / 2)) / BAUD;

localparam int unsigned HALF_BIT =
    CLKS_PER_BIT / 2;

localparam logic [15:0] CLKS_PER_BIT_COUNT =
    CLKS_PER_BIT - 1;

localparam logic [15:0] HALF_BIT_COUNT =
    HALF_BIT;

localparam logic [1:0]
    RX_IDLE  = 2'd0,
    RX_START = 2'd1,
    RX_DATA  = 2'd2,
    RX_STOP  = 2'd3;

logic [1:0]  rx_state;
logic [15:0] rx_cnt;
logic [2:0]  rx_bit_index;
logic [7:0]  rx_shift;
logic [7:0]  rx_byte;
logic        rx_valid;

logic uart_meta;
logic uart_sync;

always_ff @(posedge clk)
begin
    if (!rst_n)
    begin
        uart_meta <= 1'b1;
        uart_sync <= 1'b1;
    end

    else
    begin
        uart_meta <= uart_rxd;
        uart_sync <= uart_meta;
    end
end

always_ff @(posedge clk)
begin
    if (!rst_n)
    begin
        rx_state     <= RX_IDLE;
        rx_cnt       <= 16'd0;
        rx_bit_index <= 3'd0;
        rx_shift     <= 8'd0;
        rx_byte      <= 8'd0;
        rx_valid     <= 1'b0;
    end

    else
    begin
        rx_valid <= 1'b0;

        case (rx_state)

            RX_IDLE:
            begin
                if (!uart_sync)
                begin
                    rx_cnt <= HALF_BIT_COUNT;
                    rx_state <= RX_START;
                end
            end

            RX_START:
            begin
                if (rx_cnt != 16'd0)
                begin
                    rx_cnt <= rx_cnt - 1'b1;
                end

                else if (!uart_sync)
                begin
                    rx_cnt <= CLKS_PER_BIT_COUNT;
                    rx_bit_index <= 3'd0;
                    rx_state <= RX_DATA;
                end

                else
                begin
                    rx_state <= RX_IDLE;
                end
            end

            RX_DATA:
            begin
                if (rx_cnt != 16'd0)
                begin
                    rx_cnt <= rx_cnt - 1'b1;
                end

                else
                begin
                    rx_shift[rx_bit_index] <= uart_sync;
                    rx_cnt <= CLKS_PER_BIT_COUNT;

                    if (rx_bit_index == 3'd7)
                        rx_state <= RX_STOP;
                    else
                        rx_bit_index <= rx_bit_index + 1'b1;
                end
            end

            RX_STOP:
            begin
                if (rx_cnt != 16'd0)
                begin
                    rx_cnt <= rx_cnt - 1'b1;
                end

                else
                begin
                    if (uart_sync)
                    begin
                        rx_byte <= rx_shift;
                        rx_valid <= 1'b1;
                    end

                    rx_state <= RX_IDLE;
                end
            end

            default:
            begin
                rx_state <= RX_IDLE;
            end

        endcase
    end
end

function automatic logic [7:0] lower_char
(
    input logic [7:0] ch
);

    begin
        if ((ch >= "A") && (ch <= "Z"))
            lower_char = ch + 8'd32;
        else
            lower_char = ch;
    end

endfunction

function automatic logic [7:0] append_digit
(
    input logic [7:0] acc,
    input logic [3:0] digit
);

    logic [11:0] value;

    begin
        value =
            {4'd0, acc} * 12'd10 +
            {8'd0, digit};

        if (value > 12'd100)
            append_digit = 8'd100;
        else
            append_digit = value[7:0];
    end

endfunction

localparam logic [4:0]
    P_IDLE          = 5'd0,
    P_F             = 5'd1,
    P_FA            = 5'd2,
    P_FAN           = 5'd3,
    P_AFTER_FAN     = 5'd4,
    P_AUTO_A        = 5'd5,
    P_AUTO_AU       = 5'd6,
    P_AUTO_AUT      = 5'd7,
    P_AUTO_DONE     = 5'd8,
    P_MAN_M         = 5'd9,
    P_MAN_MA        = 5'd10,
    P_MAN_MAN       = 5'd11,
    P_MAN_MANU      = 5'd12,
    P_MAN_MANUA     = 5'd13,
    P_MAN_MANUAL    = 5'd14,
    P_AFTER_MANUAL  = 5'd15,
    P_NUMBER        = 5'd16,
    P_NUMBER_DONE   = 5'd17;

logic [4:0] parse_state;
logic [7:0] manual_acc;

logic [7:0] parse_ch;

assign parse_ch =
    lower_char(rx_byte);

logic parse_space;

assign parse_space =
    (parse_ch == " ") ||
    (parse_ch == 8'h09);

logic parse_eol;

assign parse_eol =
    (parse_ch == 8'h0d) ||
    (parse_ch == 8'h0a);

logic parse_digit;

assign parse_digit =
    (parse_ch >= "0") &&
    (parse_ch <= "9");

logic [3:0] parse_digit_value;

assign parse_digit_value =
    parse_ch[3:0];

always_ff @(posedge clk)
begin
    if (!rst_n)
    begin
        cmd_auto        <= 1'b0;
        cmd_manual      <= 1'b0;
        cmd_manual_duty <= 8'd0;

        parse_state <= P_IDLE;
        manual_acc  <= 8'd0;
    end

    else
    begin
        cmd_auto   <= 1'b0;
        cmd_manual <= 1'b0;

        if (rx_valid)
        begin
            case (parse_state)

                P_IDLE:
                begin
                    if (parse_space || parse_eol)
                        parse_state <= P_IDLE;
                    else if (parse_ch == "f")
                        parse_state <= P_F;
                    else
                        parse_state <= P_IDLE;
                end

                P_F:
                begin
                    if (parse_ch == "a")
                        parse_state <= P_FA;
                    else
                        parse_state <= P_IDLE;
                end

                P_FA:
                begin
                    if (parse_ch == "n")
                        parse_state <= P_FAN;
                    else
                        parse_state <= P_IDLE;
                end

                P_FAN:
                begin
                    if (parse_space)
                        parse_state <= P_AFTER_FAN;
                    else
                        parse_state <= P_IDLE;
                end

                P_AFTER_FAN:
                begin
                    if (parse_space)
                        parse_state <= P_AFTER_FAN;
                    else if (parse_ch == "a")
                        parse_state <= P_AUTO_A;
                    else if (parse_ch == "m")
                        parse_state <= P_MAN_M;
                    else
                        parse_state <= P_IDLE;
                end

                P_AUTO_A:
                begin
                    if (parse_ch == "u")
                        parse_state <= P_AUTO_AU;
                    else
                        parse_state <= P_IDLE;
                end

                P_AUTO_AU:
                begin
                    if (parse_ch == "t")
                        parse_state <= P_AUTO_AUT;
                    else
                        parse_state <= P_IDLE;
                end

                P_AUTO_AUT:
                begin
                    if (parse_ch == "o")
                        parse_state <= P_AUTO_DONE;
                    else
                        parse_state <= P_IDLE;
                end

                P_AUTO_DONE:
                begin
                    if (parse_space)
                        parse_state <= P_AUTO_DONE;
                    else if (parse_eol)
                    begin
                        cmd_auto <= 1'b1;
                        parse_state <= P_IDLE;
                    end
                    else
                        parse_state <= P_IDLE;
                end

                P_MAN_M:
                begin
                    if (parse_ch == "a")
                        parse_state <= P_MAN_MA;
                    else
                        parse_state <= P_IDLE;
                end

                P_MAN_MA:
                begin
                    if (parse_ch == "n")
                        parse_state <= P_MAN_MAN;
                    else
                        parse_state <= P_IDLE;
                end

                P_MAN_MAN:
                begin
                    if (parse_ch == "u")
                        parse_state <= P_MAN_MANU;
                    else
                        parse_state <= P_IDLE;
                end

                P_MAN_MANU:
                begin
                    if (parse_ch == "a")
                        parse_state <= P_MAN_MANUA;
                    else
                        parse_state <= P_IDLE;
                end

                P_MAN_MANUA:
                begin
                    if (parse_ch == "l")
                        parse_state <= P_MAN_MANUAL;
                    else
                        parse_state <= P_IDLE;
                end

                P_MAN_MANUAL:
                begin
                    if (parse_space)
                        parse_state <= P_AFTER_MANUAL;
                    else
                        parse_state <= P_IDLE;
                end

                P_AFTER_MANUAL:
                begin
                    if (parse_space)
                        parse_state <= P_AFTER_MANUAL;
                    else if (parse_digit)
                    begin
                        manual_acc <= {4'd0, parse_digit_value};
                        parse_state <= P_NUMBER;
                    end
                    else
                        parse_state <= P_IDLE;
                end

                P_NUMBER:
                begin
                    if (parse_digit)
                    begin
                        manual_acc <=
                            append_digit(
                                manual_acc,
                                parse_digit_value
                            );
                    end

                    else if (parse_space)
                    begin
                        parse_state <= P_NUMBER_DONE;
                    end

                    else if (parse_eol)
                    begin
                        cmd_manual <= 1'b1;
                        cmd_manual_duty <= manual_acc;

                        parse_state <= P_IDLE;
                    end

                    else
                    begin
                        parse_state <= P_IDLE;
                    end
                end

                P_NUMBER_DONE:
                begin
                    if (parse_space)
                        parse_state <= P_NUMBER_DONE;
                    else if (parse_eol)
                    begin
                        cmd_manual <= 1'b1;
                        cmd_manual_duty <= manual_acc;

                        parse_state <= P_IDLE;
                    end
                    else
                        parse_state <= P_IDLE;
                end

                default:
                begin
                    parse_state <= P_IDLE;
                end

            endcase
        end
    end
end

endmodule
