import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:demeter_app/models/irrigation_protocol.dart';
import 'package:demeter_app/models/irrigation_state.dart';
import 'package:demeter_app/services/bluetooth_irrigation_transport.dart';
import 'package:demeter_app/services/irrigation_controller.dart';
import 'package:demeter_app/services/wifi_irrigation_transport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('IrrigationProtocol.parseJsonStatus', () {
    test('parses weight_g and full telemetry fields', () {
      const base = IrrigationState();
      final next = IrrigationProtocol.parseJsonStatus(base, {
        'weight_g': 480.5,
        'threshold_g': 500.0,
        'target_g': 1650.0,
        'duration_s': 15,
        'pumping': true,
        'hours_since': 1.5,
      });

      expect(next.currentWeightG, 480.5);
      expect(next.thresholdWeightG, 500.0);
      expect(next.targetWeightG, 1650.0);
      expect(next.pulseDurationSec, 15);
      expect(next.valveOpen, isTrue);
      expect(next.hoursSinceLastWatering, 1.5);
    });

    test('converts weight_kg to grams when weight_g is absent', () {
      const base = IrrigationState();
      final next = IrrigationProtocol.parseJsonStatus(base, {
        'weight_kg': 0.45,
        'pumping': false,
      });

      expect(next.currentWeightG, closeTo(450.0, 0.01));
      expect(next.valveOpen, isFalse);
    });
  });

  group('IrrigationProtocol.parseSerialLine', () {
    test('parses valid framed <DAT|...> telemetry with matching checksum', () {
      const base = IrrigationState();
      const payload = 'DAT|P:480.0|T:0.5|V:1';
      final chk = IrrigationState.xorChecksum(payload);
      final line = '<$payload|CHK:$chk>';

      final result = IrrigationProtocol.parseSerialLine(base, line);

      expect(result.accepted, isTrue);
      expect(result.state.currentWeightG, 480.0);
      expect(result.state.hoursSinceLastWatering, 0.5);
      expect(result.state.valveOpen, isTrue);
    });

    test('rejects framed <DAT|...> with corrupted checksum', () {
      const base = IrrigationState(currentWeightG: 1200.0, valveOpen: false);
      const line = '<DAT|P:480.0|T:0.5|V:1|CHK:00>';

      final result = IrrigationProtocol.parseSerialLine(base, line);

      expect(result.accepted, isFalse);
      expect(result.state.currentWeightG, 1200.0);
      expect(result.state.valveOpen, isFalse);
    });

    test('parses <ACK|...> frames', () {
      const base = IrrigationState();
      final result = IrrigationProtocol.parseSerialLine(
        base,
        '<ACK|VALV:1|OK>',
      );

      expect(result.accepted, isTrue);
      expect(result.ackMessage, 'VALV:1|OK');
    });

    test('parses <BUF|...> buffered replay frames with valid checksum', () {
      const base = IrrigationState(currentWeightG: 500.0);
      const payload = 'BUF|T:120|P:480.0|V:0';
      final chk = IrrigationState.xorChecksum(payload);
      final result = IrrigationProtocol.parseSerialLine(
        base,
        '<$payload|CHK:$chk>',
      );

      expect(result.accepted, isTrue);
      expect(result.ackMessage, 'T:120|P:480.0|V:0');
      expect(result.state.currentWeightG, 500.0);
    });

    test('parses legacy classmate sketch output lines', () {
      const base = IrrigationState(currentWeightG: 1000.0, valveOpen: false);

      final weightResult = IrrigationProtocol.parseSerialLine(
        base,
        'Peso (kg): 0.45',
      );
      expect(weightResult.accepted, isTrue);
      expect(weightResult.state.currentWeightG, closeTo(450.0, 0.01));

      final startResult = IrrigationProtocol.parseSerialLine(
        weightResult.state,
        'Riego iniciado por peso bajo; duración ms: 5000',
      );
      expect(startResult.accepted, isTrue);
      expect(startResult.state.valveOpen, isTrue);

      final endResult = IrrigationProtocol.parseSerialLine(
        startResult.state,
        'Riego terminado.',
      );
      expect(endResult.accepted, isTrue);
      expect(endResult.state.valveOpen, isFalse);
      expect(endResult.state.hoursSinceLastWatering, 0.0);
    });
  });

  group('IrrigationState.buildTareFrame', () {
    test('builds valid XOR-checksummed tare frame', () {
      final frame = IrrigationState.buildTareFrame();
      final expectedChk = IrrigationState.xorChecksum('CMD|TARE:1');
      expect(frame, '<CMD|TARE:1|CHK:$expectedChk>');
    });
  });

  group('WifiIrrigationTransport', () {
    test('connects, fetches GET /status, and sends POST /pump, /config, /tare',
        () async {
      final recordedRequests = <String>[];
      Map<String, dynamic>? lastPumpBody;
      Map<String, dynamic>? lastConfigBody;

      final mockClient = MockClient((request) async {
        recordedRequests.add('${request.method} ${request.url.path}');
        if (request.method == 'GET' && request.url.path == '/status') {
          return http.Response(
            jsonEncode({
              'weight_g': 485.0,
              'threshold_g': 500.0,
              'target_g': 1650.0,
              'duration_s': 12,
              'pumping': false,
              'hours_since': 0.3,
            }),
            200,
          );
        }
        if (request.method == 'POST' && request.url.path == '/pump') {
          lastPumpBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'weight_g': 485.0,
              'pumping': lastPumpBody!['open'],
            }),
            200,
          );
        }
        if (request.method == 'POST' && request.url.path == '/config') {
          lastConfigBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        if (request.method == 'POST' && request.url.path == '/tare') {
          return http.Response(
            jsonEncode({'weight_g': 0.0, 'pumping': false}),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final transport = WifiIrrigationTransport(
        client: mockClient,
        pollInterval: const Duration(hours: 1),
      );
      addTearDown(transport.dispose);

      await transport.connect(target: '192.168.4.1');
      expect(transport.state.connected, isTrue);
      expect(transport.state.currentWeightG, 485.0);
      expect(transport.state.thresholdWeightG, 500.0);
      expect(transport.state.pulseDurationSec, 12);

      await transport.setValve(open: true, durationSec: 12);
      expect(lastPumpBody, {'open': true, 'duration_s': 12});
      expect(transport.state.valveOpen, isTrue);

      await transport.updateParameters(
        thresholdG: 550,
        targetG: 1700,
        maxHours: 24,
        pulseSec: 20,
      );
      expect(lastConfigBody, {
        'threshold_g': 550,
        'target_g': 1700,
        'max_hours': 24,
        'duration_s': 20,
      });

      await transport.tare();
      expect(transport.state.currentWeightG, 0.0);
      expect(recordedRequests, contains('POST /tare'));
    });

    test('sets clean error on HTTP 500 without throwing', () async {
      final mockClient = MockClient(
        (_) async => http.Response('Internal Server Error', 500),
      );
      final transport = WifiIrrigationTransport(
        client: mockClient,
        pollInterval: const Duration(hours: 1),
      );
      addTearDown(transport.dispose);

      await transport.connect(target: '192.168.4.1');

      expect(transport.state.connected, isFalse);
      expect(transport.state.lastError, isNotNull);
    });
  });

  group('IrrigationController', () {
    test('defaults to Bluetooth and switches cleanly between modes', () async {
      final mockClient = MockClient(
        (_) async => http.Response(jsonEncode({'weight_g': 500.0}), 200),
      );
      final controller = IrrigationController(
        wifiTransport: WifiIrrigationTransport(
          client: mockClient,
          pollInterval: const Duration(hours: 1),
        ),
        startMockTimer: false,
      );
      addTearDown(controller.dispose);

      expect(controller.mode, ConnectionMode.bluetooth);

      await controller.connectWifi('192.168.4.1');
      expect(controller.mode, ConnectionMode.wifi);
      expect(controller.state.connected, isTrue);

      await controller.setMode(ConnectionMode.bluetooth);
      expect(controller.mode, ConnectionMode.bluetooth);
      expect(controller.state.connected, isFalse);

      await controller.setMode(ConnectionMode.mock);
      expect(controller.mode, ConnectionMode.mock);
      expect(controller.state.connected, isTrue);
    });
  });

  group('BluetoothIrrigationTransport auto-reconnect', () {
    test('reconnects automatically after unexpected link drop', () async {
      var connectCount = 0;
      final controllers = <StreamController<Uint8List>>[];

      final transport = BluetoothIrrigationTransport(
        autoReconnect: true,
        reconnectDelay: const Duration(milliseconds: 20),
        maxReconnectAttempts: 3,
        permissionChecker: () async => true,
        linkConnector: (target) async {
          connectCount++;
          final sc = StreamController<Uint8List>();
          controllers.add(sc);
          return _FakeBluetoothLink(sc);
        },
      );
      addTearDown(() async {
        await transport.disposeAsync();
        for (final c in controllers) {
          if (!c.isClosed) await c.close();
        }
      });

      await transport.connect(target: 'AA:BB:CC:DD:EE:FF');
      expect(transport.state.connected, isTrue);
      expect(connectCount, 1);

      // Simulate unexpected drop from ESP32 side.
      await controllers.first.close();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(connectCount, greaterThanOrEqualTo(2));
      expect(transport.state.connected, isTrue);
      expect(
        transport.state.frameHistory.any((f) => f.contains('Reconectando Bluetooth')),
        isTrue,
      );
    });

    test('manual disconnect cancels auto-reconnect', () async {
      var connectCount = 0;
      final controllers = <StreamController<Uint8List>>[];

      final transport = BluetoothIrrigationTransport(
        autoReconnect: true,
        reconnectDelay: const Duration(milliseconds: 20),
        maxReconnectAttempts: 3,
        permissionChecker: () async => true,
        linkConnector: (target) async {
          connectCount++;
          final sc = StreamController<Uint8List>();
          controllers.add(sc);
          return _FakeBluetoothLink(sc);
        },
      );
      addTearDown(() async {
        await transport.disposeAsync();
        for (final c in controllers) {
          if (!c.isClosed) await c.close();
        }
      });

      await transport.connect(target: 'AA:BB:CC:DD:EE:FF');
      expect(connectCount, 1);

      await transport.disconnect();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(connectCount, 1);
      expect(transport.state.connected, isFalse);
    });

    test('continues retrying when an intermediate reconnect throws', () async {
      var attempt = 0;
      final controllers = <StreamController<Uint8List>>[];

      final transport = BluetoothIrrigationTransport(
        autoReconnect: true,
        reconnectDelay: const Duration(milliseconds: 20),
        maxReconnectAttempts: 4,
        permissionChecker: () async => true,
        linkConnector: (target) async {
          attempt++;
          if (attempt == 2) {
            throw Exception('Transient socket failure');
          }
          final sc = StreamController<Uint8List>();
          controllers.add(sc);
          return _FakeBluetoothLink(sc);
        },
      );
      addTearDown(() async {
        await transport.disposeAsync();
        for (final c in controllers) {
          if (!c.isClosed) await c.close();
        }
      });

      await transport.connect(target: 'AA:BB:CC:DD:EE:FF');
      expect(attempt, 1);
      expect(transport.state.connected, isTrue);

      await controllers.first.close();
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(attempt, 3);
      expect(transport.state.connected, isTrue);
    });
  });
}

class _FakeBluetoothLink implements BluetoothLink {
  _FakeBluetoothLink(this._controller);

  final StreamController<Uint8List> _controller;
  bool _closed = false;

  @override
  Stream<Uint8List>? get input => _controller.stream;

  @override
  bool get isConnected => !_closed;

  @override
  void writeString(String text) {}

  @override
  Future<void> close() async {
    _closed = true;
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }

  @override
  void dispose() {
    _closed = true;
    if (!_controller.isClosed) {
      _controller.close();
    }
  }
}
