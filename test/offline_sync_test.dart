import 'dart:async';
import 'dart:typed_data';

import 'package:demeter_app/models/pending_command.dart';
import 'package:demeter_app/services/bluetooth_irrigation_transport.dart';
import 'package:demeter_app/services/irrigation_controller.dart';
import 'package:demeter_app/services/offline_sync_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OfflineSyncStore', () {
    test('persists queued commands and logs across reload', () async {
      final jsonStore = InMemoryJsonStore();
      final store1 = OfflineSyncStore(store: jsonStore);
      await store1.load();

      await store1.enqueueCommand(
        PendingCommand(
          id: 'cmd-1',
          type: PendingCommandType.tare,
          payload: const {},
          createdAtIso: '2026-12-13T15:00:00Z',
        ),
      );
      await store1.addLog('OFFLINE: Tarar encolado', pendingSync: true);

      final store2 = OfflineSyncStore(store: jsonStore);
      await store2.load();

      expect(store2.pendingCommands.length, 1);
      expect(store2.pendingCommands.first.id, 'cmd-1');
      expect(store2.pendingCommands.first.type, PendingCommandType.tare);
      expect(store2.logs.length, 1);
      expect(store2.logs.first.pendingSync, isTrue);

      await store2.markSynced('cmd-1');
      expect(store2.pendingCommands, isEmpty);
    });

    test('recovers cleanly from malformed JSON in local storage', () async {
      final jsonStore = InMemoryJsonStore();
      jsonStore.values['demeter_pending_commands_v1'] = '{broken-json';
      jsonStore.values['demeter_offline_logs_v1'] = 'not-a-list';

      final store = OfflineSyncStore(store: jsonStore);
      await store.load();

      expect(store.pendingCommands, isEmpty);
      expect(store.logs, isEmpty);
    });
  });

  group('IrrigationController offline queue + auto-sync', () {
    test('queues offline commands and flushes FIFO upon Bluetooth reconnect',
        () async {
      final jsonStore = InMemoryJsonStore();
      final syncStore = OfflineSyncStore(store: jsonStore);
      await syncStore.load();

      final sentLines = <String>[];
      final sc = StreamController<Uint8List>();

      final bt = BluetoothIrrigationTransport(
        autoReconnect: false,
        permissionChecker: () async => true,
        linkConnector: (target) async => _RecordingBluetoothLink(sc, sentLines),
      );

      final controller = IrrigationController(
        bluetoothTransport: bt,
        syncStore: syncStore,
        startMockTimer: false,
      );
      addTearDown(() async {
        await sc.close();
        controller.dispose();
      });

      // While disconnected, enqueue tare and valve commands.
      await controller.tare();
      await controller.toggleManualValve();
      expect(controller.pendingSyncCount, 2);
      expect(sentLines, isEmpty);

      // Connect Bluetooth -> should flush queued commands FIFO.
      await controller.connectBluetooth('AA:BB:CC:DD:EE:FF');
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(controller.pendingSyncCount, 0);
      expect(sentLines.length, 2);
      expect(sentLines[0], startsWith('<CMD|TARE:1|CHK:'));
      expect(sentLines[1], startsWith('<CMD|VALV:1|'));
    });

    test('keeps command queued when transport errors during flush', () async {
      final jsonStore = InMemoryJsonStore();
      final syncStore = OfflineSyncStore(store: jsonStore);
      await syncStore.load();

      final sc = StreamController<Uint8List>();
      final bt = BluetoothIrrigationTransport(
        autoReconnect: false,
        permissionChecker: () async => true,
        linkConnector: (target) async => _ThrowingWriteBluetoothLink(sc),
      );

      final controller = IrrigationController(
        bluetoothTransport: bt,
        syncStore: syncStore,
        startMockTimer: false,
      );
      addTearDown(() async {
        await sc.close();
        controller.dispose();
      });

      await controller.tare();
      expect(controller.pendingSyncCount, 1);

      await controller.connectBluetooth('AA:BB:CC:DD:EE:FF');
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(controller.pendingSyncCount, 1);
      expect(controller.state.lastError, isNotNull);
    });
  });
}

class _ThrowingWriteBluetoothLink implements BluetoothLink {
  _ThrowingWriteBluetoothLink(this._controller);

  final StreamController<Uint8List> _controller;
  bool _closed = false;

  @override
  Stream<Uint8List>? get input => _controller.stream;

  @override
  bool get isConnected => !_closed;

  @override
  void writeString(String text) {
    throw StateError('Simulated write failure');
  }

  @override
  Future<void> close() async {
    _closed = true;
  }

  @override
  void dispose() {
    _closed = true;
  }
}

class _RecordingBluetoothLink implements BluetoothLink {
  _RecordingBluetoothLink(this._controller, this._sentLines);

  final StreamController<Uint8List> _controller;
  final List<String> _sentLines;
  bool _closed = false;

  @override
  Stream<Uint8List>? get input => _controller.stream;

  @override
  bool get isConnected => !_closed;

  @override
  void writeString(String text) {
    _sentLines.add(text.trim());
  }

  @override
  Future<void> close() async {
    _closed = true;
  }

  @override
  void dispose() {
    _closed = true;
  }
}
