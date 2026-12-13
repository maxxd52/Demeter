# Demeter Architecture

## Stack & Runtime
- **Mobile App:** Flutter (Dart `^3.12.2`, Material 3, Android target, `minSdk >= 23`).
- **Hardware Node:** ESP32 DevKitC (`demeter_esp32_wifi_bt.ino`, Bluetooth Classic SPP primary + Wi-Fi SoftAP secondary).
- **Sensors & Actuators:** HX711 load cell amplifier (`GPIO4`/`GPIO5`), DRV8871 motor/pump driver (`GPIO18`/`GPIO19`), analog potentiometer (`GPIO36`).
- **Security & Offline Persistence:** Android Keystore via `flutter_secure_storage` + salted SHA-256 credentials (`ISO/IEC 27400`), local FIFO command queue & 100-entry log via `shared_preferences`.

## Layers & Dependency Direction
Strict unidirectional dependencies:
- `lib/screens/` -> `lib/services/` -> `lib/models/`
- `lib/models/` has no Flutter UI or I/O dependencies.

## Dual-Wire Protocol Contract
1. **Bluetooth Classic SPP / Serial (Primary, 115200 bps USB / SPP):**
   - Telemetry: `<DAT|P:<g>|T:<h>|V:<0|1>|CHK:<hex>>`
   - Buffered offline replay: `<BUF|T:<ts>|P:<g>|V:<0|1>|CHK:<hex>>`
   - Command: `<CMD|VALV:<0|1>|T:<sec>|CHK:<hex>>`, `<CMD|TARE:1|CHK:<hex>>`, USB `CMD:PUMP_ON`, `CMD:PUMP_OFF`, `CMD:TARE`, `CMD:STATUS`
   - Config: `<SET|P_UMB:<g>|P_OBJ:<g>|T_MAX:<h>|CHK:<hex>>`
   - Legacy fallback: plain-text `Peso (kg): <val>`, `Riego iniciado...`, `Riego terminado.`
2. **Wi-Fi HTTP JSON (Secondary/Fallback, default `http://192.168.4.1`):**
   - `GET /status` -> `{"weight_g":480.0,"threshold_g":500.0,"target_g":1650.0,"duration_s":10,"pumping":false,"hours_since":0.2}`
   - `POST /pump` -> `{"open":true,"duration_s":10}`
   - `POST /config` -> `{"threshold_g":500,"target_g":1650,"max_hours":48,"duration_s":10}`
   - `POST /tare` -> `{}`

## Verification
- Test Command: `flutter test`
- Verification Tool: `flutter test` + `flutter analyze` + `flutter build apk --debug`
