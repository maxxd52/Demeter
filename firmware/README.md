# Demeter Firmware & Wiring Guide

## Hardware Warning (DRV8871 Pump Driver)
- **Do NOT power `DRV8871 POWER+` from Arduino `5V`**. The DRV8871 requires **6.5V–45V** on `POWER+` (use an external 9V–12V DC supply for the pump) with a **common `GND`** shared with the Arduino/ESP32.

## Option 1: ESP32 (Wi-Fi Primary + Bluetooth Classic Fallback)
Sketch: `firmware/demeter_esp32_wifi_bt/demeter_esp32_wifi_bt.ino`
- **Wi-Fi AP:** SSID `Demeter-Riego`, Pass `demeter123`, IP `192.168.4.1`
- **Bluetooth Classic:** Device name `Demeter-Nodo1`
- **Pinout:**
  - `HX711 DAT` -> `GPIO 4`
  - `HX711 CLK` -> `GPIO 5`
  - `DRV8871 IN1` -> `GPIO 18`
  - `DRV8871 IN2` -> `GPIO 19`
  - `Potentiometer` -> `GPIO 34` (3.3V)

## Option 2: Arduino Uno + HC-05 (Bluetooth Classic Fallback)
Sketch: `firmware/demeter_uno_bt/demeter_uno_bt.ino`
- **Pinout (matches original circuit):**
  - `HX711 DAT` -> `D3`, `CLK` -> `D2`
  - `DRV8871 IN1` -> `D8`, `IN2` -> `D9`
  - `Potentiometer` -> `A0`
  - `HC-05 TX` -> `D10`
  - `HC-05 RX` -> `D11` (use a 1kΩ / 2kΩ voltage divider to step 5V down to 3.3V)

## Calibration
1. Leave the scale empty on power-up (auto-tares to `0 g`).
2. Place a known weight (e.g. `500 g`) and adjust `CALIBRATION_FACTOR` (`-7050.0f` default) until the app displays the exact mass.
