import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_classic/flutter_blue_classic.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/irrigation_protocol.dart';
import '../models/irrigation_state.dart';
import 'irrigation_transport.dart';

/// Abstraction over a Bluetooth Classic SPP connection for testability.
abstract class BluetoothLink {
  Stream<Uint8List>? get input;
  bool get isConnected;
  void writeString(String text);
  Future<void> close();
  void dispose();
}

class _ClassicBluetoothLink implements BluetoothLink {
  _ClassicBluetoothLink(this._connection);

  final BluetoothConnection _connection;

  @override
  Stream<Uint8List>? get input => _connection.input;

  @override
  bool get isConnected => _connection.isConnected;

  @override
  void writeString(String text) => _connection.writeString(text);

  @override
  Future<void> close() => _connection.close();

  @override
  void dispose() => _connection.dispose();
}

/// Primary Bluetooth Classic SPP transport (ESP32 BluetoothSerial / HC-05).
class BluetoothIrrigationTransport extends IrrigationTransport {
  BluetoothIrrigationTransport({
    this._plugin,
    this.autoReconnect = true,
    this.reconnectDelay = const Duration(seconds: 3),
    this.maxReconnectAttempts = 5,
    this._permissionChecker,
    this._linkConnector,
  });

  FlutterBlueClassic? _plugin;
  final bool autoReconnect;
  final Duration reconnectDelay;
  final int maxReconnectAttempts;
  final Future<bool> Function()? _permissionChecker;
  final Future<BluetoothLink?> Function(String target)? _linkConnector;

  BluetoothLink? _connection;
  StreamSubscription<Uint8List>? _rxSub;
  StreamSubscription<BluetoothDevice>? _scanSub;
  StreamSubscription<bool>? _scanStateSub;
  Timer? _reconnectTimer;

  final List<BluetoothDeviceSummary> _devices = [];
  bool _isScanning = false;
  bool _manualDisconnect = false;
  bool _disposed = false;
  int _reconnectAttempts = 0;
  String? _lastTargetAddress;
  String _rxBuffer = '';

  IrrigationState _state = const IrrigationState(
    connected: false,
    mode: ConnectionMode.bluetooth,
    connectionLabel: 'Sin dispositivo',
  );

  @override
  IrrigationState get state => _state;

  List<BluetoothDeviceSummary> get devices => List.unmodifiable(_devices);
  bool get isScanning => _isScanning;

  bool get _isAndroidHost =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  FlutterBlueClassic _ensurePlugin() =>
      _plugin ??= FlutterBlueClassic(usesFineLocation: false);

  Future<bool> _ensurePermissions() async {
    if (_permissionChecker != null) {
      return _permissionChecker();
    }
    if (!_isAndroidHost) {
      _setError('Bluetooth Classic solo está disponible en Android.');
      notifyListeners();
      return false;
    }

    final statuses = await [
      Permission.bluetoothConnect,
      Permission.bluetoothScan,
    ].request();

    final btGranted = statuses.values.every(
      (s) => s.isGranted || s.isLimited,
    );
    if (btGranted) return true;

    // Fallback for Android 11 (API 30) and lower where location gates BT scan.
    final locationStatus = await Permission.locationWhenInUse.request();
    if (locationStatus.isGranted || locationStatus.isLimited) {
      return true;
    }

    _setError('Permisos Bluetooth denegados en Android.');
    notifyListeners();
    return false;
  }

  /// Loads bonded devices and runs a short Bluetooth Classic discovery scan.
  Future<void> scanDevices() async {
    if (!await _ensurePermissions()) return;

    try {
      final plugin = _ensurePlugin();
      if (!await plugin.isSupported) {
        _setError('Este teléfono no soporta Bluetooth.');
        notifyListeners();
        return;
      }
      if (!await plugin.isEnabled) {
        await plugin.turnOn();
      }

      _devices.clear();
      final bonded = await plugin.bondedDevices ?? const [];
      for (final d in bonded) {
        _upsertDevice(
          BluetoothDeviceSummary(
            address: d.address,
            name: d.name ?? '',
            bonded: true,
          ),
        );
      }

      await _scanSub?.cancel();
      await _scanStateSub?.cancel();

      _scanSub = plugin.scanResults.listen((d) {
        _upsertDevice(
          BluetoothDeviceSummary(
            address: d.address,
            name: d.name ?? '',
            bonded: d.bondState == BluetoothBondState.bonded,
          ),
        );
        notifyListeners();
      });

      _scanStateSub = plugin.isScanning.listen((scanning) {
        _isScanning = scanning;
        notifyListeners();
      });

      _isScanning = true;
      plugin.startScan();
      _appendFrame('SYS: Escaneando dispositivos Bluetooth...');
      notifyListeners();
    } catch (e) {
      _isScanning = false;
      _setError('Error al escanear Bluetooth: $e');
      notifyListeners();
    }
  }

  void _upsertDevice(BluetoothDeviceSummary summary) {
    final index = _devices.indexWhere((d) => d.address == summary.address);
    if (index == -1) {
      _devices.add(summary);
    } else if (_devices[index].name.isEmpty && summary.name.isNotEmpty) {
      _devices[index] = summary;
    }
  }

  @override
  Future<void> connect({String? target}) async {
    if (target == null || target.trim().isEmpty) {
      _setError('Selecciona un dispositivo Bluetooth primero.');
      notifyListeners();
      return;
    }
    if (!await _ensurePermissions()) return;

    _manualDisconnect = false;
    _lastTargetAddress = target;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;

    await _closeActiveLink(markManual: false);

    try {
      await _openLink(target);
    } catch (e) {
      _setError('Error de conexión Bluetooth: $e');
      notifyListeners();
    }
  }

  Future<bool> _openLink(String target) async {
    BluetoothLink? conn;
    if (_linkConnector != null) {
      conn = await _linkConnector(target);
    } else {
      final plugin = _ensurePlugin();
      plugin.stopScan();
      _isScanning = false;
      _appendFrame('SYS: Conectando Bluetooth a $target...');
      notifyListeners();
      final raw = await plugin.connect(target);
      if (raw != null) {
        conn = _ClassicBluetoothLink(raw);
      }
    }

    if (conn == null || !conn.isConnected) {
      _setError('No se pudo abrir socket SPP con $target.');
      notifyListeners();
      return false;
    }

    _connection = conn;
    _rxBuffer = '';
    _reconnectAttempts = 0;
    _rxSub = conn.input?.listen(
      _onBytesReceived,
      onError: (Object e) {
        _setError('Error RX Bluetooth: $e');
        _handleUnexpectedDrop();
      },
      onDone: () {
        _appendFrame('SYS: Enlace Bluetooth cerrado por el nodo');
        _handleUnexpectedDrop();
      },
    );

    final match = _devices.where((d) => d.address == target).firstOrNull;
    _state = _state.copyWith(
      connected: true,
      mode: ConnectionMode.bluetooth,
      connectionLabel: match?.name.isNotEmpty == true ? match!.name : target,
      clearLastError: true,
    );
    _appendFrame('SYS: Bluetooth conectado (${_state.connectionLabel})');
    notifyListeners();
    return true;
  }

  void _handleUnexpectedDrop() {
    _rxSub?.cancel();
    _rxSub = null;
    _connection = null;
    _state = _state.copyWith(connected: false, valveOpen: false);
    notifyListeners();

    if (_disposed || _manualDisconnect || !autoReconnect) return;
    final target = _lastTargetAddress;
    if (target == null || _reconnectAttempts >= maxReconnectAttempts) {
      if (_reconnectAttempts >= maxReconnectAttempts) {
        _setError('Reconexión Bluetooth agotada ($maxReconnectAttempts intentos).');
        notifyListeners();
      }
      return;
    }

    _reconnectAttempts++;
    _appendFrame(
      'SYS: Reconectando Bluetooth (intento $_reconnectAttempts/$maxReconnectAttempts)...',
    );
    notifyListeners();

    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(reconnectDelay, () async {
      if (_disposed || _manualDisconnect) return;
      var ok = false;
      try {
        ok = await _openLink(target);
      } catch (e) {
        _setError('Error al reconectar Bluetooth: $e');
        notifyListeners();
      }
      if (!ok && !_disposed && !_manualDisconnect) {
        _handleUnexpectedDrop();
      }
    });
  }

  void _onBytesReceived(Uint8List bytes) {
    _rxBuffer += utf8.decode(bytes, allowMalformed: true);
    var newlineIdx = _rxBuffer.indexOf('\n');
    while (newlineIdx != -1) {
      final line = _rxBuffer.substring(0, newlineIdx).trim();
      _rxBuffer = _rxBuffer.substring(newlineIdx + 1);
      if (line.isNotEmpty) {
        _handleLine(line);
      }
      newlineIdx = _rxBuffer.indexOf('\n');
    }
  }

  void _handleLine(String line) {
    _appendFrame('RX $line');
    final parsed = IrrigationProtocol.parseSerialLine(_state, line);
    if (parsed.accepted) {
      _state = parsed.state;
    }
    notifyListeners();
  }

  Future<void> _closeActiveLink({required bool markManual}) async {
    if (markManual) {
      _manualDisconnect = true;
      _reconnectTimer?.cancel();
      _reconnectTimer = null;
    }
    await _rxSub?.cancel();
    _rxSub = null;
    try {
      await _connection?.close();
    } catch (_) {}
    _connection = null;
  }

  @override
  Future<void> disconnect() async {
    await _closeActiveLink(markManual: true);
    _state = _state.copyWith(
      connected: false,
      valveOpen: false,
      clearAutoReason: true,
    );
    notifyListeners();
  }

  @override
  Future<void> setValve({required bool open, required int durationSec}) async {
    final frame = IrrigationState.buildCommandFrame(
      open: open,
      durationSec: durationSec,
    );
    await _sendLine(frame);
  }

  @override
  Future<void> updateParameters({
    required double thresholdG,
    required double targetG,
    required double maxHours,
    required int pulseSec,
  }) async {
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
    await _sendLine(frame);

    _state = _state.copyWith(
      thresholdWeightG: clampedThreshold,
      targetWeightG: clampedTarget,
      maxHoursBetweenWaterings: clampedMaxHours,
      pulseDurationSec: clampedPulse,
    );
    notifyListeners();
  }

  @override
  Future<void> tare() async {
    await _sendLine(IrrigationState.buildTareFrame());
  }

  Future<void> _sendLine(String line) async {
    final conn = _connection;
    if (conn == null || !conn.isConnected) {
      _setError('Bluetooth no conectado.');
      notifyListeners();
      return;
    }
    try {
      conn.writeString('$line\n');
      _appendFrame('TX $line');
      _state = _state.copyWith(clearLastError: true);
      notifyListeners();
    } catch (e) {
      _setError('Error enviando trama Bluetooth: $e');
      notifyListeners();
    }
  }

  void _setError(String message) {
    _state = _state.copyWith(lastError: message);
    _appendFrame('ERR: $message');
  }

  void _appendFrame(String entry) {
    final updated = [entry, ..._state.frameHistory];
    if (updated.length > 20) {
      updated.removeRange(20, updated.length);
    }
    _state = _state.copyWith(frameHistory: updated);
  }

  Future<void> disposeAsync() async {
    _disposed = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _scanSub?.cancel();
    await _scanStateSub?.cancel();
    await _rxSub?.cancel();
    _connection?.dispose();
    super.dispose();
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _scanSub?.cancel();
    _scanStateSub?.cancel();
    _rxSub?.cancel();
    _connection?.dispose();
    super.dispose();
  }
}
