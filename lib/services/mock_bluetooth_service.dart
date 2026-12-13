import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/irrigation_state.dart';

/// Simulates the HC-05 Bluetooth link to Arduino Node 1 for the MVP mockup.
/// Emits 1 Hz telemetry frames and enforces the OR-rule (gravimetric or temporal).
class MockBluetoothService extends ChangeNotifier {
  MockBluetoothService({bool startTimer = true}) {
    _appendFrame('SYS: Mock HC-05 link ready (9600 bps, 8N1)');
    _appendFrame('RX ${_state.buildTelemetryFrame()}');
    if (startTimer) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    }
  }

  IrrigationState _state = const IrrigationState();
  IrrigationState get state => _state;

  Timer? _ticker;
  int _remainingPulseSec = 0;

  void _onTick() {
    if (!_state.connected) return;

    var nextWeight = _state.currentWeightG;
    var nextHours = _state.hoursSinceLastWatering;
    var nextValve = _state.valveOpen;
    var reason = _state.autoTriggeredReason;
    var clearReason = false;

    if (nextValve) {
      // Simulate ~25 mL/s dripper flow while valve is open.
      nextWeight = (nextWeight + 25.0).clamp(0.0, 10000.0);
      _remainingPulseSec = (_remainingPulseSec - 1).clamp(0, 180);

      if (nextWeight >= _state.targetWeightG || _remainingPulseSec == 0) {
        nextValve = false;
        nextHours = 0.0;
        clearReason = true;
        _appendFrame('RX <ACK|VALV:0|TARGET_REACHED>');
      }
    } else {
      // Check OR-rule: (P <= P_umbral) OR (T >= T_max)
      if (_state.isDroughtAlert) {
        nextValve = true;
        _remainingPulseSec = _state.pulseDurationSec;
        reason = 'Regla gravimétrica (P <= P_umbral)';
        _appendFrame('AUTO: $reason -> Válvula ABIERTA');
      } else if (_state.isTimeAlert) {
        nextValve = true;
        _remainingPulseSec = _state.pulseDurationSec;
        reason = 'Fail-safe temporal (T >= T_max)';
        _appendFrame('AUTO: $reason -> Válvula ABIERTA');
      }
    }

    _state = _state.copyWith(
      currentWeightG: nextWeight,
      hoursSinceLastWatering: nextHours,
      valveOpen: nextValve,
      autoTriggeredReason: reason,
      clearAutoReason: clearReason,
    );
    _appendFrame('RX ${_state.buildTelemetryFrame()}');
    notifyListeners();
  }

  void toggleConnection() {
    final nextConnected = !_state.connected;
    _state = _state.copyWith(
      connected: nextConnected,
      valveOpen: nextConnected ? _state.valveOpen : false,
      clearAutoReason: !nextConnected,
    );
    _appendFrame(
      nextConnected
          ? 'SYS: HC-05 connected to Node 1'
          : 'SYS: HC-05 disconnected (Node 1 running autonomously)',
    );
    notifyListeners();
  }

  void toggleManualValve() {
    if (!_state.connected) return;
    final open = !_state.valveOpen;
    final cmd = IrrigationState.buildCommandFrame(
      open: open,
      durationSec: _state.pulseDurationSec,
    );
    _appendFrame('TX $cmd');

    _remainingPulseSec = open ? _state.pulseDurationSec : 0;
    _state = _state.copyWith(
      valveOpen: open,
      autoTriggeredReason: open ? 'Control manual' : null,
      clearAutoReason: !open,
    );
    _appendFrame('RX <ACK|VALV:${open ? 1 : 0}|OK>');
    notifyListeners();
  }

  /// Updates Node 1 EEPROM parameters within firmware sanity bounds.
  void updateParameters({
    required double thresholdG,
    required double targetG,
    required double maxHours,
    required int pulseSec,
  }) {
    final clampedThreshold = thresholdG.clamp(
      IrrigationState.minThresholdG,
      IrrigationState.maxThresholdG,
    );
    final clampedTarget = targetG.clamp(clampedThreshold + 50.0, 10000.0);
    final clampedMaxHours = maxHours.clamp(1.0, 720.0);
    final clampedPulse = pulseSec.clamp(
      IrrigationState.minPulseSec,
      IrrigationState.maxPulseSec,
    );

    final frame = IrrigationState.buildSetFrame(
      thresholdG: clampedThreshold,
      targetG: clampedTarget,
      maxHours: clampedMaxHours,
    );
    _appendFrame('TX $frame');

    _state = _state.copyWith(
      thresholdWeightG: clampedThreshold,
      targetWeightG: clampedTarget,
      maxHoursBetweenWaterings: clampedMaxHours,
      pulseDurationSec: clampedPulse,
    );
    _appendFrame('RX <ACK|SET|EEPROM_OK>');
    notifyListeners();
  }

  /// Mockup helper: simulates evapotranspiration loss.
  void simulateEvaporation([double grams = 60.0]) {
    final nextWeight = (_state.currentWeightG - grams).clamp(200.0, 10000.0);
    _state = _state.copyWith(currentWeightG: nextWeight);
    _appendFrame('SIM: -${grams.round()} g evapotranspiration');
    notifyListeners();
  }

  /// Mockup helper: advances elapsed time since last watering.
  void simulateAdvanceTime([double hours = 6.0]) {
    final nextHours = _state.hoursSinceLastWatering + hours;
    _state = _state.copyWith(hoursSinceLastWatering: nextHours);
    _appendFrame('SIM: +${hours.toStringAsFixed(0)} h elapsed');
    notifyListeners();
  }

  void resetMockup() {
    _remainingPulseSec = 0;
    _state = const IrrigationState();
    _appendFrame('SIM: Reset to default state');
    notifyListeners();
  }

  void _appendFrame(String entry) {
    final updated = [entry, ..._state.frameHistory];
    if (updated.length > 20) {
      updated.removeRange(20, updated.length);
    }
    _state = _state.copyWith(frameHistory: updated);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }
}
