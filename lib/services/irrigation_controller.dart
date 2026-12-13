import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/irrigation_state.dart';
import '../models/pending_command.dart';
import 'bluetooth_irrigation_transport.dart';
import 'irrigation_transport.dart';
import 'mock_bluetooth_service.dart';
import 'offline_sync_store.dart';
import 'wifi_irrigation_transport.dart';

/// Orchestrates the active irrigation transport (Bluetooth Classic primary, Wi-Fi secondary, Mock backup).
class IrrigationController extends ChangeNotifier {
  IrrigationController({
    ConnectionMode initialMode = ConnectionMode.bluetooth,
    WifiIrrigationTransport? wifiTransport,
    BluetoothIrrigationTransport? bluetoothTransport,
    MockBluetoothService? mockService,
    this._syncStore,
    bool startMockTimer = true,
  })  : _mode = initialMode,
        _ownsWifi = wifiTransport == null,
        _ownsBluetooth = bluetoothTransport == null,
        _ownsMock = mockService == null,
        _wifi = wifiTransport ?? WifiIrrigationTransport(),
        _bluetooth = bluetoothTransport ?? BluetoothIrrigationTransport(),
        _mock = mockService ?? MockBluetoothService(startTimer: startMockTimer) {
    _wasConnected = state.connected;
    _wifi.addListener(_onChildChanged);
    _bluetooth.addListener(_onChildChanged);
    _mock.addListener(_onChildChanged);
    _syncStore?.load().then((_) {
      if (!_disposed) notifyListeners();
    });
  }

  final bool _ownsWifi;
  final bool _ownsBluetooth;
  final bool _ownsMock;
  final WifiIrrigationTransport _wifi;
  final BluetoothIrrigationTransport _bluetooth;
  final MockBluetoothService _mock;
  final OfflineSyncStore? _syncStore;

  ConnectionMode _mode;
  String _wifiHost = '192.168.4.1';
  String? _selectedBluetoothAddress;
  bool _wasConnected = false;
  bool _isFlushingSync = false;
  bool _disposed = false;

  ConnectionMode get mode => _mode;
  String get wifiHost => _wifiHost;
  String? get selectedBluetoothAddress => _selectedBluetoothAddress;
  List<BluetoothDeviceSummary> get bluetoothDevices => _bluetooth.devices;
  bool get isScanningBluetooth => _bluetooth.isScanning;
  int get pendingSyncCount => _syncStore?.pendingCommands.length ?? 0;
  List<IrrigationLogEntry> get persistedLogs =>
      _syncStore?.logs ?? const [];

  IrrigationState get state {
    switch (_mode) {
      case ConnectionMode.wifi:
        return _wifi.state.copyWith(mode: ConnectionMode.wifi);
      case ConnectionMode.bluetooth:
        return _bluetooth.state.copyWith(mode: ConnectionMode.bluetooth);
      case ConnectionMode.mock:
        return _mock.state.copyWith(
          mode: ConnectionMode.mock,
          connectionLabel: 'Simulador Local',
        );
    }
  }

  void _onChildChanged() {
    final nowConnected = state.connected;
    if (!_wasConnected && nowConnected && _mode != ConnectionMode.mock) {
      unawaited(_flushPendingCommands());
    }
    _wasConnected = nowConnected;
    notifyListeners();
  }

  Future<void> _flushPendingCommands() async {
    final store = _syncStore;
    if (store == null || _isFlushingSync || _disposed) return;
    _isFlushingSync = true;
    try {
      await store.load();
      if (_disposed) return;
      final queue = List<PendingCommand>.from(store.pendingCommands);
      if (queue.isEmpty) return;

      var syncedCount = 0;
      for (final cmd in queue) {
        if (!state.connected || _disposed) break;
        switch (cmd.type) {
          case PendingCommandType.valve:
            await _dispatchValve(
              open: cmd.payload['open'] as bool? ?? true,
              durationSec: cmd.payload['duration_s'] as int? ?? 10,
            );
          case PendingCommandType.config:
            await _dispatchParameters(
              thresholdG:
                  (cmd.payload['threshold_g'] as num?)?.toDouble() ?? 500.0,
              targetG: (cmd.payload['target_g'] as num?)?.toDouble() ?? 1650.0,
              maxHours: (cmd.payload['max_hours'] as num?)?.toDouble() ?? 48.0,
              pulseSec: cmd.payload['duration_s'] as int? ?? 10,
            );
          case PendingCommandType.tare:
            await _dispatchTare();
        }
        if (state.lastError != null || !state.connected || _disposed) break;
        await store.markSynced(cmd.id);
        syncedCount++;
      }

      if (syncedCount > 0 && !_disposed) {
        await store.addLog('SYNC: $syncedCount comando(s) sincronizado(s)');
        if (!_disposed) notifyListeners();
      }
    } finally {
      _isFlushingSync = false;
    }
  }

  Future<void> _enqueueOffline(
    PendingCommandType type,
    Map<String, dynamic> payload,
  ) async {
    final store = _syncStore;
    if (store == null) return;
    final cmd = PendingCommand(
      id: '${DateTime.now().microsecondsSinceEpoch}-${type.name}',
      type: type,
      payload: payload,
      createdAtIso: DateTime.now().toIso8601String(),
    );
    await store.enqueueCommand(cmd);
    await store.addLog(
      'OFFLINE: Comando ${type.name} encolado para sincronización',
      pendingSync: true,
    );
    notifyListeners();
  }

  Future<void> setMode(ConnectionMode nextMode) async {
    if (_mode == nextMode) return;
    if (_mode == ConnectionMode.wifi) {
      await _wifi.disconnect();
    } else if (_mode == ConnectionMode.bluetooth) {
      await _bluetooth.disconnect();
    }
    _mode = nextMode;
    _wasConnected = state.connected;
    notifyListeners();
  }

  void setWifiHost(String host) {
    _wifiHost = host;
  }

  Future<void> connectWifi([String? host]) async {
    if (host != null) _wifiHost = host;
    await setMode(ConnectionMode.wifi);
    await _wifi.connect(target: _wifiHost);
  }

  Future<void> scanBluetooth() async {
    await setMode(ConnectionMode.bluetooth);
    await _bluetooth.scanDevices();
  }

  void selectBluetoothDevice(String? address) {
    _selectedBluetoothAddress = address;
    notifyListeners();
  }

  Future<void> connectBluetooth([String? address]) async {
    final target = address ?? _selectedBluetoothAddress;
    if (target != null) _selectedBluetoothAddress = target;
    await setMode(ConnectionMode.bluetooth);
    await _bluetooth.connect(target: target);
  }

  Future<void> disconnect() async {
    switch (_mode) {
      case ConnectionMode.wifi:
        await _wifi.disconnect();
      case ConnectionMode.bluetooth:
        await _bluetooth.disconnect();
      case ConnectionMode.mock:
        _mock.toggleConnection();
    }
  }

  Future<void> toggleConnection() async {
    if (state.connected) {
      await disconnect();
      return;
    }
    switch (_mode) {
      case ConnectionMode.wifi:
        await connectWifi(_wifiHost);
      case ConnectionMode.bluetooth:
        await connectBluetooth(_selectedBluetoothAddress);
      case ConnectionMode.mock:
        _mock.toggleConnection();
    }
  }

  Future<void> toggleManualValve() async {
    final current = state;
    if (!current.connected) {
      if (_mode != ConnectionMode.mock) {
        await _enqueueOffline(PendingCommandType.valve, {
          'open': !current.valveOpen,
          'duration_s': current.pulseDurationSec,
        });
      }
      return;
    }
    await _dispatchValve(
      open: !current.valveOpen,
      durationSec: current.pulseDurationSec,
    );
  }

  Future<void> _dispatchValve({
    required bool open,
    required int durationSec,
  }) async {
    switch (_mode) {
      case ConnectionMode.wifi:
        await _wifi.setValve(open: open, durationSec: durationSec);
      case ConnectionMode.bluetooth:
        await _bluetooth.setValve(open: open, durationSec: durationSec);
      case ConnectionMode.mock:
        _mock.toggleManualValve();
    }
  }

  Future<void> updateParameters({
    required double thresholdG,
    required double targetG,
    required double maxHours,
    required int pulseSec,
  }) async {
    if (!state.connected && _mode != ConnectionMode.mock) {
      await _enqueueOffline(PendingCommandType.config, {
        'threshold_g': thresholdG,
        'target_g': targetG,
        'max_hours': maxHours,
        'duration_s': pulseSec,
      });
      return;
    }
    await _dispatchParameters(
      thresholdG: thresholdG,
      targetG: targetG,
      maxHours: maxHours,
      pulseSec: pulseSec,
    );
  }

  Future<void> _dispatchParameters({
    required double thresholdG,
    required double targetG,
    required double maxHours,
    required int pulseSec,
  }) async {
    switch (_mode) {
      case ConnectionMode.wifi:
        await _wifi.updateParameters(
          thresholdG: thresholdG,
          targetG: targetG,
          maxHours: maxHours,
          pulseSec: pulseSec,
        );
      case ConnectionMode.bluetooth:
        await _bluetooth.updateParameters(
          thresholdG: thresholdG,
          targetG: targetG,
          maxHours: maxHours,
          pulseSec: pulseSec,
        );
      case ConnectionMode.mock:
        _mock.updateParameters(
          thresholdG: thresholdG,
          targetG: targetG,
          maxHours: maxHours,
          pulseSec: pulseSec,
        );
    }
  }

  Future<void> tare() async {
    if (!state.connected) {
      if (_mode != ConnectionMode.mock) {
        await _enqueueOffline(PendingCommandType.tare, const {});
      }
      return;
    }
    await _dispatchTare();
  }

  Future<void> _dispatchTare() async {
    switch (_mode) {
      case ConnectionMode.wifi:
        await _wifi.tare();
      case ConnectionMode.bluetooth:
        await _bluetooth.tare();
      case ConnectionMode.mock:
        // Zero out simulated weight offset to 0 g for demo parity.
        _mock.simulateEvaporation(_mock.state.currentWeightG);
    }
  }

  void simulateEvaporation([double grams = 60.0]) {
    if (_mode == ConnectionMode.mock) {
      _mock.simulateEvaporation(grams);
    }
  }

  void simulateAdvanceTime([double hours = 6.0]) {
    if (_mode == ConnectionMode.mock) {
      _mock.simulateAdvanceTime(hours);
    }
  }

  void resetMockup() {
    if (_mode == ConnectionMode.mock) {
      _mock.resetMockup();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _wifi.removeListener(_onChildChanged);
    _bluetooth.removeListener(_onChildChanged);
    _mock.removeListener(_onChildChanged);
    if (_ownsWifi) _wifi.dispose();
    if (_ownsBluetooth) _bluetooth.dispose();
    if (_ownsMock) _mock.dispose();
    super.dispose();
  }
}
