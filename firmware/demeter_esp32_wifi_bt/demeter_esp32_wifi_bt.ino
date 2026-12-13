#include <WiFi.h>
#include <WebServer.h>
#include <BluetoothSerial.h>
#include <HX711.h>

// ESP32 Demeter Node 1: Bluetooth Classic SPP (primary) + Wi-Fi SoftAP (secondary).
// GPIO4/GPIO5 are used for HX711 instead of GPIO3/GPIO2 to avoid UART0 RX / strapping-pin boot conflicts.
const byte HX_DATA = 4;
const byte HX_CLOCK = 5;
const byte PUMP_IN1 = 18;
const byte PUMP_IN2 = 19;
const byte TIMER_KNOB = 36; // ESP32 VP / GPIO36 ADC1 input (0-4095)

const char* AP_SSID = "Demeter-Riego";
const char* AP_PASS = "demeter123";
const char* BT_NAME = "Demeter-Nodo1";

HX711 scale;
WebServer server(80);
BluetoothSerial SerialBT;

const float CALIBRATION_FACTOR = -7050.0f; // Calibrate with a known mass.
const unsigned long RECHECK_MS = 30UL * 60UL * 1000UL;
const unsigned long MAX_WATER_MS = 30000UL;
const unsigned long MIN_WATER_MS = 1000UL;
const float MIN_VALID_LOAD_KG = 0.02f; // Prevents false trigger right after tare(0).

float thresholdG = 500.0f;
float targetG = 1650.0f;
float maxHours = 48.0f;
unsigned long wateringDurationMs = 5000UL;
int lastKnobBucket = -1;

float currentWeightG = 0.0f;
unsigned long lastWateringMs = 0;
unsigned long pumpStartedMs = 0;
unsigned long lastTelemetryMs = 0;
unsigned long lastScaleReadMs = 0;
bool pumping = false;
bool hasWatered = false;

const size_t MAX_RX_LINE = 128;
String btRxBuffer;
String usbRxBuffer;

// 100-slot circular SRAM buffer for offline telemetry when no BT client is connected.
const size_t RING_BUFFER_SIZE = 100;
struct TelemetryRecord {
  uint32_t tsSec;
  float weightG;
  uint8_t valve;
};
TelemetryRecord ringBuffer[RING_BUFFER_SIZE];
size_t ringHead = 0;
size_t ringCount = 0;

String computeXorHex(const String& payload) {
  uint8_t x = 0;
  for (size_t i = 0; i < payload.length(); i++) {
    x ^= static_cast<uint8_t>(payload[i]);
  }
  char buf[3];
  snprintf(buf, sizeof(buf), "%02X", x);
  return String(buf);
}

void sendFrame(const String& payload) {
  String frame = "<" + payload + "|CHK:" + computeXorHex(payload) + ">";
  if (SerialBT.hasClient()) {
    SerialBT.println(frame);
  }
  Serial.println(frame);
}

void pushOfflineRecord(float weightG, bool isPumping) {
  ringBuffer[ringHead] = {
    static_cast<uint32_t>(millis() / 1000UL),
    weightG,
    static_cast<uint8_t>(isPumping ? 1 : 0)
  };
  ringHead = (ringHead + 1) % RING_BUFFER_SIZE;
  if (ringCount < RING_BUFFER_SIZE) {
    ringCount++;
  }
}

void flushOfflineBuffer() {
  if (ringCount == 0 || !SerialBT.hasClient()) return;
  size_t start = (ringHead + RING_BUFFER_SIZE - ringCount) % RING_BUFFER_SIZE;
  for (size_t i = 0; i < ringCount; i++) {
    size_t idx = (start + i) % RING_BUFFER_SIZE;
    const TelemetryRecord& rec = ringBuffer[idx];
    String payload = "BUF|T:" + String(rec.tsSec) +
                     "|P:" + String(rec.weightG, 1) +
                     "|V:" + String(rec.valve);
    sendFrame(payload);
  }
  ringCount = 0;
}

bool verifyFrameChecksum(const String& inner) {
  int chkIdx = inner.lastIndexOf("|CHK:");
  if (chkIdx < 0) return true; // Allow unchecksummed legacy/debug frames.
  String payload = inner.substring(0, chkIdx);
  String provided = inner.substring(chkIdx + 5);
  provided.trim();
  provided.toUpperCase();
  return provided == computeXorHex(payload);
}

void pumpOff() {
  digitalWrite(PUMP_IN1, LOW);
  digitalWrite(PUMP_IN2, LOW);
  pumping = false;
}

void pumpOn(unsigned long durationMs) {
  wateringDurationMs = constrain(durationMs, MIN_WATER_MS, 180000UL);
  digitalWrite(PUMP_IN1, HIGH);
  digitalWrite(PUMP_IN2, LOW);
  pumpStartedMs = millis();
  pumping = true;
}

float hoursSinceWatering() {
  return static_cast<float>(millis() - lastWateringMs) / 3600000.0f;
}

String buildStatusJson() {
  String json = "{";
  json += "\"weight_g\":" + String(currentWeightG, 1) + ",";
  json += "\"threshold_g\":" + String(thresholdG, 1) + ",";
  json += "\"target_g\":" + String(targetG, 1) + ",";
  json += "\"duration_s\":" + String(wateringDurationMs / 1000UL) + ",";
  json += "\"pumping\":" + String(pumping ? "true" : "false") + ",";
  json += "\"hours_since\":" + String(hoursSinceWatering(), 2);
  json += "}";
  return json;
}

// Lightweight JSON field extractor to avoid external ArduinoJson dependency.
bool extractJsonNumber(const String& body, const char* key, float& outVal) {
  String pattern = "\"" + String(key) + "\":";
  int idx = body.indexOf(pattern);
  if (idx < 0) return false;
  int start = idx + pattern.length();
  while (start < (int)body.length() && body[start] == ' ') start++;
  int end = start;
  while (end < (int)body.length() && (isDigit(body[end]) || body[end] == '.' || body[end] == '-')) {
    end++;
  }
  if (end == start) return false;
  outVal = body.substring(start, end).toFloat();
  return true;
}

bool extractJsonBool(const String& body, const char* key, bool& outVal) {
  String pattern = "\"" + String(key) + "\":";
  int idx = body.indexOf(pattern);
  if (idx < 0) return false;
  String tail = body.substring(idx + pattern.length());
  tail.trim();
  if (tail.startsWith("true") || tail.startsWith("1")) {
    outVal = true;
    return true;
  }
  if (tail.startsWith("false") || tail.startsWith("0")) {
    outVal = false;
    return true;
  }
  return false;
}

void handleHttpStatus() {
  server.send(200, "application/json", buildStatusJson());
}

void handleHttpPump() {
  String body = server.arg("plain");
  bool open = false;
  float durSec = static_cast<float>(wateringDurationMs / 1000UL);
  extractJsonBool(body, "open", open);
  extractJsonNumber(body, "duration_s", durSec);
  if (open) {
    pumpOn(static_cast<unsigned long>(durSec) * 1000UL);
  } else {
    pumpOff();
  }
  server.send(200, "application/json", buildStatusJson());
}

void handleHttpConfig() {
  String body = server.arg("plain");
  float v;
  if (extractJsonNumber(body, "threshold_g", v)) thresholdG = constrain(v, 200.0f, 8500.0f);
  if (extractJsonNumber(body, "target_g", v)) targetG = constrain(v, thresholdG + 50.0f, 10000.0f);
  if (extractJsonNumber(body, "max_hours", v)) maxHours = constrain(v, 1.0f, 720.0f);
  if (extractJsonNumber(body, "duration_s", v)) {
    wateringDurationMs = constrain(static_cast<unsigned long>(v) * 1000UL, MIN_WATER_MS, 180000UL);
  }
  server.send(200, "application/json", buildStatusJson());
}

void handleHttpTare() {
  scale.tare();
  currentWeightG = 0.0f;
  server.send(200, "application/json", buildStatusJson());
}

void processSerialCommand(String line) {
  line.trim();
  if (line.length() == 0) return;

  // Plain-text USB Serial whitelist commands (ASCII only).
  if (line == "CMD:PUMP_ON") {
    pumpOn(wateringDurationMs);
    sendFrame("ACK|VALV:1|OK");
    return;
  }
  if (line == "CMD:PUMP_OFF") {
    pumpOff();
    sendFrame("ACK|VALV:0|OK");
    return;
  }
  if (line == "CMD:TARE") {
    scale.tare();
    currentWeightG = 0.0f;
    sendFrame("ACK|TARE|OK");
    return;
  }
  if (line == "CMD:STATUS") {
    String payload = "DAT|P:" + String(currentWeightG, 1) +
                     "|T:" + String(hoursSinceWatering(), 1) +
                     "|V:" + String(pumping ? 1 : 0);
    sendFrame(payload);
    return;
  }

  if (!line.startsWith("<") || !line.endsWith(">")) return;
  String inner = line.substring(1, line.length() - 1);

  if (!verifyFrameChecksum(inner)) {
    sendFrame("ERR|CHK_FAIL");
    return;
  }

  if (inner.startsWith("CMD|TARE:1")) {
    scale.tare();
    currentWeightG = 0.0f;
    sendFrame("ACK|TARE|OK");
    return;
  }

  if (inner.startsWith("CMD|VALV:")) {
    bool open = inner.indexOf("VALV:1") >= 0;
    unsigned long durSec = wateringDurationMs / 1000UL;
    int tIdx = inner.indexOf("|T:");
    if (tIdx >= 0) {
      int nextPipe = inner.indexOf('|', tIdx + 3);
      String tStr = nextPipe > 0 ? inner.substring(tIdx + 3, nextPipe) : inner.substring(tIdx + 3);
      durSec = constrain(tStr.toInt(), 1, 180);
    }
    if (open) {
      pumpOn(durSec * 1000UL);
    } else {
      pumpOff();
    }
    sendFrame("ACK|VALV:" + String(open ? 1 : 0) + "|OK");
    return;
  }

  if (inner.startsWith("SET|")) {
    int pUmb = inner.indexOf("P_UMB:");
    if (pUmb >= 0) {
      int end = inner.indexOf('|', pUmb);
      String val = end < 0 ? inner.substring(pUmb + 6) : inner.substring(pUmb + 6, end);
      thresholdG = constrain(val.toFloat(), 200.0f, 8500.0f);
    }
    int pObj = inner.indexOf("P_OBJ:");
    if (pObj >= 0) {
      int end = inner.indexOf('|', pObj);
      String val = end < 0 ? inner.substring(pObj + 6) : inner.substring(pObj + 6, end);
      targetG = constrain(val.toFloat(), thresholdG + 50.0f, 10000.0f);
    }
    int tMax = inner.indexOf("T_MAX:");
    if (tMax >= 0) {
      int end = inner.indexOf('|', tMax);
      String val = end < 0 ? inner.substring(tMax + 6) : inner.substring(tMax + 6, end);
      maxHours = constrain(val.toFloat(), 1.0f, 720.0f);
    }
    sendFrame("ACK|SET|OK");
  }
}

void setup() {
  pinMode(PUMP_IN1, OUTPUT);
  pinMode(PUMP_IN2, OUTPUT);
  pumpOff();

  Serial.begin(115200);
  analogReadResolution(12);
  scale.begin(HX_DATA, HX_CLOCK);
  scale.set_scale(CALIBRATION_FACTOR);
  scale.tare();

  WiFi.mode(WIFI_AP);
  WiFi.softAP(AP_SSID, AP_PASS);
  server.on("/status", HTTP_GET, handleHttpStatus);
  server.on("/pump", HTTP_POST, handleHttpPump);
  server.on("/config", HTTP_POST, handleHttpConfig);
  server.on("/tare", HTTP_POST, handleHttpTare);
  server.begin();

  SerialBT.begin(BT_NAME);
  Serial.println("Demeter ESP32 listo. BT: Demeter-Nodo1 | Wi-Fi AP IP: ");
  Serial.println(WiFi.softAPIP());
}

void loop() {
  server.handleClient();

  while (SerialBT.available()) {
    char c = static_cast<char>(SerialBT.read());
    if (c == '\n') {
      processSerialCommand(btRxBuffer);
      btRxBuffer = "";
    } else if (c != '\r') {
      if (btRxBuffer.length() < MAX_RX_LINE) {
        btRxBuffer += c;
      } else {
        btRxBuffer = "";
      }
    }
  }

  while (Serial.available()) {
    char c = static_cast<char>(Serial.read());
    if (c == '\n') {
      processSerialCommand(usbRxBuffer);
      usbRxBuffer = "";
    } else if (c != '\r') {
      if (usbRxBuffer.length() < MAX_RX_LINE) {
        usbRxBuffer += c;
      } else {
        usbRxBuffer = "";
      }
    }
  }

  if (SerialBT.hasClient()) {
    flushOfflineBuffer();
  }

  // Only update duration from potentiometer when physically turned.
  int knobBucket = map(analogRead(TIMER_KNOB), 0, 4095, 1, 30);
  if (lastKnobBucket == -1) {
    lastKnobBucket = knobBucket;
    wateringDurationMs = static_cast<unsigned long>(knobBucket) * 1000UL;
  } else if (abs(knobBucket - lastKnobBucket) >= 2) {
    lastKnobBucket = knobBucket;
    wateringDurationMs = static_cast<unsigned long>(knobBucket) * 1000UL;
  }

  if (pumping && (millis() - pumpStartedMs >= wateringDurationMs)) {
    pumpOff();
    lastWateringMs = millis();
    hasWatered = true;
    sendFrame("ACK|VALV:0|DONE");
  }

  if (millis() - lastScaleReadMs >= 300UL && scale.is_ready()) {
    lastScaleReadMs = millis();
    float weightKg = scale.get_units(3);
    currentWeightG = max(0.0f, weightKg * 1000.0f);

    bool intervalElapsed = !hasWatered || (millis() - lastWateringMs >= RECHECK_MS);
    if (!pumping && weightKg >= MIN_VALID_LOAD_KG && currentWeightG < thresholdG && intervalElapsed) {
      pumpOn(wateringDurationMs);
    }
  }

  if (millis() - lastTelemetryMs >= 1000UL) {
    lastTelemetryMs = millis();
    if (SerialBT.hasClient()) {
      String payload = "DAT|P:" + String(currentWeightG, 1) +
                       "|T:" + String(hoursSinceWatering(), 1) +
                       "|V:" + String(pumping ? 1 : 0);
      sendFrame(payload);
    } else {
      pushOfflineRecord(currentWeightG, pumping);
    }
  }
}
