# Demeter Status

**Goal:** Connect Demeter Flutter app to physical ESP32 irrigation node via Bluetooth Classic (primary), Wi-Fi SoftAP (secondary), and Simulator (backup), with ISO 27400 auth and offline sync.

## Slices
- [x] **S0:** Base harness docs (`ARCHITECTURE.md`, `AGENTS.md`, `STATUS.md`).
- [x] **S1:** Dependencies, `IrrigationProtocol`, Wi-Fi/BT transports, `IrrigationController`.
- [x] **S2:** Dashboard UI (mode selector, Wi-Fi IP, BT picker, Tare) & AndroidManifest.
- [x] **S3:** Firmware sketches (`demeter_esp32_wifi_bt.ino`, `demeter_uno_bt.ino`) & wiring guide.
- [x] **S4:** Bluetooth Classic primary, auto-reconnect, Android <=11/12+ permissions.
- [x] **S5:** ISO/IEC 27400 authentication (`LoginScreen`, `AuthService`, Android Keystore).
- [x] **S6:** Offline local persistence & FIFO auto-sync queue (`OfflineSyncStore`).
- [x] **S7:** ESP32 firmware checksum verification, USB Serial commands, and 100-slot ring buffer.

## Next Step
Flash `firmware/demeter_esp32_wifi_bt/demeter_esp32_wifi_bt.ino` to ESP32 DevKitC and run the classroom demo (`admin` / `12345`).
