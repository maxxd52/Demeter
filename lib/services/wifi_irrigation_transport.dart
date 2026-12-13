import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/irrigation_protocol.dart';
import '../models/irrigation_state.dart';
import 'irrigation_transport.dart';

/// Primary Wi-Fi HTTP JSON transport talking to Node 1 (ESP32 SoftAP/LAN).
class WifiIrrigationTransport extends IrrigationTransport {
  WifiIrrigationTransport({
    http.Client? client,
    this.pollInterval = const Duration(seconds: 2),
    this.requestTimeout = const Duration(seconds: 3),
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;
  final Duration pollInterval;
  final Duration requestTimeout;

  Timer? _pollTimer;
  String _baseUrl = 'http://192.168.4.1';
  IrrigationState _state = const IrrigationState(
    connected: false,
    mode: ConnectionMode.wifi,
    connectionLabel: '192.168.4.1',
  );

  @override
  IrrigationState get state => _state;

  String get baseUrl => _baseUrl;

  static String normalizeBaseUrl(String rawTarget) {
    final trimmed = rawTarget.trim();
    if (trimmed.isEmpty) return 'http://192.168.4.1';
    final withScheme =
        trimmed.startsWith('http://') || trimmed.startsWith('https://')
            ? trimmed
            : 'http://$trimmed';
    return withScheme.endsWith('/')
        ? withScheme.substring(0, withScheme.length - 1)
        : withScheme;
  }

  @override
  Future<void> connect({String? target}) async {
    _pollTimer?.cancel();
    _baseUrl = normalizeBaseUrl(target ?? '192.168.4.1');
    _appendFrame('SYS: Connecting Wi-Fi -> $_baseUrl');

    final ok = await _fetchStatus(markConnectedOnSuccess: true);
    if (ok) {
      _pollTimer = Timer.periodic(pollInterval, (_) {
        _fetchStatus(markConnectedOnSuccess: false);
      });
    }
    notifyListeners();
  }

  @override
  Future<void> disconnect() async {
    _pollTimer?.cancel();
    _pollTimer = null;
    _state = _state.copyWith(
      connected: false,
      valveOpen: false,
      clearAutoReason: true,
    );
    _appendFrame('SYS: Wi-Fi disconnected');
    notifyListeners();
  }

  Future<bool> _fetchStatus({required bool markConnectedOnSuccess}) async {
    try {
      final uri = Uri.parse('$_baseUrl/status');
      final response = await _client.get(uri).timeout(requestTimeout);
      if (response.statusCode != 200) {
        _setError('HTTP ${response.statusCode} en /status');
        if (markConnectedOnSuccess) {
          _state = _state.copyWith(connected: false);
        }
        notifyListeners();
        return false;
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        _setError('Respuesta JSON inválida en /status');
        notifyListeners();
        return false;
      }

      _state = IrrigationProtocol.parseJsonStatus(_state, decoded).copyWith(
        connected: true,
        mode: ConnectionMode.wifi,
        connectionLabel: _baseUrl.replaceFirst(RegExp(r'^https?://'), ''),
        clearLastError: true,
      );
      _appendFrame('RX GET /status -> ${_state.currentWeightG.toStringAsFixed(1)} g');
      notifyListeners();
      return true;
    } catch (e) {
      _setError('Error Wi-Fi: $e');
      if (markConnectedOnSuccess) {
        _state = _state.copyWith(connected: false);
      }
      notifyListeners();
      return false;
    }
  }

  @override
  Future<void> setValve({required bool open, required int durationSec}) async {
    final payload = {'open': open, 'duration_s': durationSec};
    await _postJson('/pump', payload, onSuccessJson: (json) {
      _state = IrrigationProtocol.parseJsonStatus(
        _state.copyWith(valveOpen: open),
        json,
      );
    });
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

    await _postJson(
      '/config',
      {
        'threshold_g': clampedThreshold.round(),
        'target_g': clampedTarget.round(),
        'max_hours': clampedMaxHours.round(),
        'duration_s': clampedPulse,
      },
      onSuccessJson: (_) {
        _state = _state.copyWith(
          thresholdWeightG: clampedThreshold,
          targetWeightG: clampedTarget,
          maxHoursBetweenWaterings: clampedMaxHours,
          pulseDurationSec: clampedPulse,
        );
      },
    );
  }

  @override
  Future<void> tare() async {
    await _postJson('/tare', const {}, onSuccessJson: (json) {
      _state = IrrigationProtocol.parseJsonStatus(
        _state.copyWith(currentWeightG: 0.0),
        json,
      );
    });
  }

  Future<void> _postJson(
    String path,
    Map<String, dynamic> body, {
    required void Function(Map<String, dynamic> json) onSuccessJson,
  }) async {
    try {
      final uri = Uri.parse('$_baseUrl$path');
      final encoded = jsonEncode(body);
      _appendFrame('TX POST $path $encoded');

      final response = await _client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: encoded,
          )
          .timeout(requestTimeout);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        _setError('HTTP ${response.statusCode} en $path');
        notifyListeners();
        return;
      }

      final decoded = response.body.trim().isEmpty
          ? <String, dynamic>{}
          : jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        onSuccessJson(decoded);
      }
      _state = _state.copyWith(clearLastError: true);
      _appendFrame('RX $path OK');
      notifyListeners();
    } catch (e) {
      _setError('Error Wi-Fi en $path: $e');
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

  @override
  void dispose() {
    _pollTimer?.cancel();
    if (_ownsClient) {
      _client.close();
    }
    super.dispose();
  }
}
