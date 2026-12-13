#include <HX711.h>
#include <SoftwareSerial.h>

// Arduino Uno Demeter Node 1: exact classmate wiring + HC-05 Bluetooth fallback.
// Sensor HX711: DAT=D3, CLK=D2. Driver DRV8871: IN1=D8, IN2=D9. Potentiometer: A0.
// HC-05 Bluetooth: Uno D10 (RX) <- HC-05 TX, Uno D11 (TX) -> voltage divider -> HC-05 RX.
const byte HX_DATA = 3;
const byte HX_CLOCK = 2;
const byte PUMP_IN1 = 8;
const byte PUMP_IN2 = 9;
const byte TIMER_KNOB = A0;
const byte BT_RX = 10;
const byte BT_TX = 11;

HX711 scale;
SoftwareSerial btSerial(BT_RX, BT_TX);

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

String btRxBuffer;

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
  btSerial.println(frame);
  Serial.println(frame);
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

void processFrame(String line) {
  line.trim();
  if (!line.startsWith("<") || !line.endsWith(">")) return;
  String inner = line.substring(1, line.length() - 1);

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
      thresholdG = constrain(inner.substring(pUmb + 6, end).toFloat(), 200.0f, 8500.0f);
    }
    int pObj = inner.indexOf("P_OBJ:");
    if (pObj >= 0) {
      int end = inner.indexOf('|', pObj);
      targetG = constrain(inner.substring(pObj + 6, end).toFloat(), thresholdG + 50.0f, 10000.0f);
    }
    int tMax = inner.indexOf("T_MAX:");
    if (tMax >= 0) {
      int end = inner.indexOf('|', tMax);
      maxHours = constrain(inner.substring(tMax + 6, end).toFloat(), 1.0f, 720.0f);
    }
    sendFrame("ACK|SET|OK");
  }
}

void setup() {
  pinMode(PUMP_IN1, OUTPUT);
  pinMode(PUMP_IN2, OUTPUT);
  pumpOff();

  Serial.begin(9600);
  btSerial.begin(9600);

  scale.begin(HX_DATA, HX_CLOCK);
  scale.set_scale(CALIBRATION_FACTOR);
  scale.tare();

  Serial.println(F("Demeter Uno+BT listo."));
}

void loop() {
  while (btSerial.available()) {
    char c = static_cast<char>(btSerial.read());
    if (c == '\n') {
      processFrame(btRxBuffer);
      btRxBuffer = "";
    } else if (c != '\r') {
      btRxBuffer += c;
    }
  }

  int knobBucket = map(analogRead(TIMER_KNOB), 0, 1023, 1, 30);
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
    String payload = "DAT|P:" + String(currentWeightG, 1) +
                     "|T:" + String(hoursSinceWatering(), 1) +
                     "|V:" + String(pumping ? 1 : 0);
    sendFrame(payload);
  }
}
