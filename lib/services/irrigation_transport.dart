import 'package:flutter/foundation.dart';
import '../models/irrigation_state.dart';

/// Lightweight descriptor for a discovered or bonded Bluetooth Classic device.
class BluetoothDeviceSummary {
  const BluetoothDeviceSummary({
    required this.address,
    required this.name,
    this.bonded = false,
  });

  final String address;
  final String name;
  final bool bonded;

  String get displayName => name.isNotEmpty ? '$name ($address)' : address;
}

/// Common transport contract implemented by Wi-Fi and Bluetooth transports.
abstract class IrrigationTransport extends ChangeNotifier {
  IrrigationState get state;

  Future<void> connect({String? target});

  Future<void> disconnect();

  Future<void> setValve({required bool open, required int durationSec});

  Future<void> updateParameters({
    required double thresholdG,
    required double targetG,
    required double maxHours,
    required int pulseSec,
  });

  Future<void> tare();
}
