import 'irrigation_state.dart';

/// Result of parsing a single serial/Bluetooth line from Node 1.
class SerialParseResult {
  const SerialParseResult({
    required this.accepted,
    required this.state,
    this.ackMessage,
  });

  final bool accepted;
  final IrrigationState state;
  final String? ackMessage;
}

/// Stateless parser for Demeter Wi-Fi HTTP JSON and Serial/Bluetooth frames.
class IrrigationProtocol {
  static final RegExp _legacyWeightRegex = RegExp(
    r'Peso\s*\(kg\):\s*(-?\d+(?:\.\d+)?)',
    caseSensitive: false,
  );

  /// Updates [current] from a decoded JSON status payload.
  static IrrigationState parseJsonStatus(
    IrrigationState current,
    Map<String, dynamic> json,
  ) {
    final double? weightG = _toDouble(json['weight_g']) ??
        (_toDouble(json['weight_kg']) != null
            ? _toDouble(json['weight_kg'])! * 1000.0
            : null);

    final double? thresholdG = _toDouble(json['threshold_g']) ??
        (_toDouble(json['threshold_kg']) != null
            ? _toDouble(json['threshold_kg'])! * 1000.0
            : null);

    final double? targetG = _toDouble(json['target_g']);
    final int? durationSec = _toInt(json['duration_s']);
    final double? hoursSince = _toDouble(json['hours_since']);
    final bool? pumping = _toBool(json['pumping']);

    return current.copyWith(
      currentWeightG: weightG?.clamp(0.0, 20000.0),
      thresholdWeightG: thresholdG?.clamp(
        IrrigationState.minThresholdG,
        IrrigationState.maxThresholdG,
      ),
      targetWeightG: targetG?.clamp(250.0, 10000.0),
      pulseDurationSec: durationSec?.clamp(
        IrrigationState.minPulseSec,
        IrrigationState.maxPulseSec,
      ),
      hoursSinceLastWatering: hoursSince?.clamp(0.0, 1000.0),
      valveOpen: pumping,
      clearLastError: true,
    );
  }

  /// Parses either a framed `<TYPE|...|CHK:XX>` line or legacy Arduino text.
  static SerialParseResult parseSerialLine(
    IrrigationState current,
    String rawLine,
  ) {
    final line = rawLine.trim();
    if (line.isEmpty) {
      return SerialParseResult(accepted: false, state: current);
    }

    if (line.startsWith('<') && line.endsWith('>')) {
      return _parseFramedLine(current, line.substring(1, line.length - 1));
    }

    // Legacy classmate sketch fallback.
    final weightMatch = _legacyWeightRegex.firstMatch(line);
    if (weightMatch != null) {
      final kg = double.tryParse(weightMatch.group(1)!);
      if (kg != null) {
        return SerialParseResult(
          accepted: true,
          state: current.copyWith(
            currentWeightG: (kg * 1000.0).clamp(0.0, 20000.0),
          ),
        );
      }
    }

    if (line.contains('Riego iniciado')) {
      return SerialParseResult(
        accepted: true,
        state: current.copyWith(
          valveOpen: true,
          autoTriggeredReason: 'Riego activo (Nodo 1)',
        ),
      );
    }

    if (line.contains('Riego terminado')) {
      return SerialParseResult(
        accepted: true,
        state: current.copyWith(
          valveOpen: false,
          hoursSinceLastWatering: 0.0,
          clearAutoReason: true,
        ),
      );
    }

    return SerialParseResult(accepted: false, state: current);
  }

  static SerialParseResult _parseFramedLine(
    IrrigationState current,
    String inner,
  ) {
    final parts = inner.split('|');
    if (parts.isEmpty) {
      return SerialParseResult(accepted: false, state: current);
    }

    final type = parts.first;
    final chkIndex = parts.indexWhere((p) => p.startsWith('CHK:'));
    if (chkIndex != -1) {
      final providedChk = parts[chkIndex].substring(4).toUpperCase();
      final payload = parts.sublist(0, chkIndex).join('|');
      final expectedChk = IrrigationState.xorChecksum(payload);
      if (providedChk != expectedChk) {
        return SerialParseResult(accepted: false, state: current);
      }
    }

    if (type == 'ACK' || type == 'BUF') {
      final ackPayload = chkIndex == -1
          ? parts.sublist(1).join('|')
          : parts.sublist(1, chkIndex).join('|');
      return SerialParseResult(
        accepted: true,
        state: current,
        ackMessage: ackPayload,
      );
    }

    if (type == 'DAT') {
      var nextWeight = current.currentWeightG;
      var nextHours = current.hoursSinceLastWatering;
      var nextValve = current.valveOpen;

      final end = chkIndex == -1 ? parts.length : chkIndex;
      for (var i = 1; i < end; i++) {
        final kv = parts[i].split(':');
        if (kv.length != 2) continue;
        final key = kv[0];
        final val = kv[1];
        if (key == 'P') {
          nextWeight = double.tryParse(val)?.clamp(0.0, 20000.0) ?? nextWeight;
        } else if (key == 'T') {
          nextHours = double.tryParse(val)?.clamp(0.0, 1000.0) ?? nextHours;
        } else if (key == 'V') {
          nextValve = val == '1';
        }
      }

      return SerialParseResult(
        accepted: true,
        state: current.copyWith(
          currentWeightG: nextWeight,
          hoursSinceLastWatering: nextHours,
          valveOpen: nextValve,
          clearLastError: true,
        ),
      );
    }

    return SerialParseResult(accepted: false, state: current);
  }

  static double? _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  static int? _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.round();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static bool? _toBool(dynamic value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      if (value == '1' || value.toLowerCase() == 'true') return true;
      if (value == '0' || value.toLowerCase() == 'false') return false;
    }
    return null;
  }
}
