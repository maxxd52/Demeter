enum ConnectionMode { wifi, bluetooth, mock }

/// Represents the live telemetry, configuration parameters, and protocol helpers
/// for the Demeter gravimetric irrigation prototype (Node 1 <-> Mobile App).
class IrrigationState {
  static const double minThresholdG = 200;
  static const double maxThresholdG = 8500;
  static const int minPulseSec = 1;
  static const int maxPulseSec = 180;

  const IrrigationState({
    this.connected = true,
    this.mode = ConnectionMode.mock,
    this.connectionLabel = '',
    this.lastError,
    this.currentWeightG = 1420.5,
    this.thresholdWeightG = 1200.0,
    this.targetWeightG = 1650.0,
    this.hoursSinceLastWatering = 18.5,
    this.maxHoursBetweenWaterings = 48.0,
    this.pulseDurationSec = 30,
    this.valveOpen = false,
    this.autoTriggeredReason,
    this.frameHistory = const [],
  });

  final bool connected;
  final ConnectionMode mode;
  final String connectionLabel;
  final String? lastError;
  final double currentWeightG;
  final double thresholdWeightG;
  final double targetWeightG;
  final double hoursSinceLastWatering;
  final double maxHoursBetweenWaterings;
  final int pulseDurationSec;
  final bool valveOpen;
  final String? autoTriggeredReason;
  final List<String> frameHistory;

  /// Available Useful Water (ADU = CC - PMP) mapped between threshold and target.
  double get aduSpanG =>
      (targetWeightG - thresholdWeightG).clamp(1.0, 10000.0);

  /// Normalized water level between 0.0 (threshold) and 1.0 (field capacity).
  double get waterLevelRatio =>
      ((currentWeightG - thresholdWeightG) / aduSpanG).clamp(0.0, 1.0);

  /// Missing water in milliliters (1 g ≈ 1 mL) to return to Field Capacity.
  double get missingWaterMl =>
      (targetWeightG - currentWeightG).clamp(0.0, 10000.0);

  bool get isDroughtAlert => currentWeightG <= thresholdWeightG;
  bool get isTimeAlert => hoursSinceLastWatering >= maxHoursBetweenWaterings;

  IrrigationState copyWith({
    bool? connected,
    ConnectionMode? mode,
    String? connectionLabel,
    String? lastError,
    bool clearLastError = false,
    double? currentWeightG,
    double? thresholdWeightG,
    double? targetWeightG,
    double? hoursSinceLastWatering,
    double? maxHoursBetweenWaterings,
    int? pulseDurationSec,
    bool? valveOpen,
    String? autoTriggeredReason,
    bool clearAutoReason = false,
    List<String>? frameHistory,
  }) {
    return IrrigationState(
      connected: connected ?? this.connected,
      mode: mode ?? this.mode,
      connectionLabel: connectionLabel ?? this.connectionLabel,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      currentWeightG: currentWeightG ?? this.currentWeightG,
      thresholdWeightG: thresholdWeightG ?? this.thresholdWeightG,
      targetWeightG: targetWeightG ?? this.targetWeightG,
      hoursSinceLastWatering:
          hoursSinceLastWatering ?? this.hoursSinceLastWatering,
      maxHoursBetweenWaterings:
          maxHoursBetweenWaterings ?? this.maxHoursBetweenWaterings,
      pulseDurationSec: pulseDurationSec ?? this.pulseDurationSec,
      valveOpen: valveOpen ?? this.valveOpen,
      autoTriggeredReason: clearAutoReason
          ? null
          : (autoTriggeredReason ?? this.autoTriggeredReason),
      frameHistory: frameHistory ?? this.frameHistory,
    );
  }

  /// Computes a 2-digit uppercase hex XOR checksum over [payload].
  static String xorChecksum(String payload) {
    var xor = 0;
    for (final codeUnit in payload.codeUnits) {
      xor ^= codeUnit;
    }
    return xor.toRadixString(16).toUpperCase().padLeft(2, '0');
  }

  String buildTelemetryFrame() {
    final p = currentWeightG.toStringAsFixed(1);
    final t = hoursSinceLastWatering.toStringAsFixed(1);
    final v = valveOpen ? 1 : 0;
    final payload = 'DAT|P:$p|T:$t|V:$v';
    return '<$payload|CHK:${xorChecksum(payload)}>';
  }

  static String buildCommandFrame({required bool open, required int durationSec}) {
    final v = open ? 1 : 0;
    final payload = 'CMD|VALV:$v|T:$durationSec';
    return '<$payload|CHK:${xorChecksum(payload)}>';
  }

  static String buildTareFrame() {
    const payload = 'CMD|TARE:1';
    return '<$payload|CHK:${xorChecksum(payload)}>';
  }

  static String buildSetFrame({
    required double thresholdG,
    required double targetG,
    required double maxHours,
  }) {
    final payload =
        'SET|P_UMB:${thresholdG.round()}|P_OBJ:${targetG.round()}|T_MAX:${maxHours.round()}';
    return '<$payload|CHK:${xorChecksum(payload)}>';
  }
}
