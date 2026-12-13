import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/pending_command.dart';

/// Abstraction over local JSON string storage for offline persistence.
abstract class LocalJsonStore {
  Future<String?> getString(String key);
  Future<void> setString(String key, String value);
}

/// Production local store backed by SharedPreferences.
class SharedPreferencesJsonStore implements LocalJsonStore {
  SharedPreferencesJsonStore([SharedPreferences? prefs]) : _prefs = prefs;

  SharedPreferences? _prefs;

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= await SharedPreferences.getInstance();

  @override
  Future<String?> getString(String key) async {
    final prefs = await _ensurePrefs();
    return prefs.getString(key);
  }

  @override
  Future<void> setString(String key, String value) async {
    final prefs = await _ensurePrefs();
    await prefs.setString(key, value);
  }
}

/// In-memory JSON store for deterministic unit and widget tests.
class InMemoryJsonStore implements LocalJsonStore {
  final Map<String, String> values = {};

  @override
  Future<String?> getString(String key) async => values[key];

  @override
  Future<void> setString(String key, String value) async {
    values[key] = value;
  }
}

/// Persists offline command queue and operational logs (max 100 entries).
class OfflineSyncStore {
  OfflineSyncStore({LocalJsonStore? store})
      : _store = store ?? SharedPreferencesJsonStore();

  static const String _commandsKey = 'demeter_pending_commands_v1';
  static const String _logsKey = 'demeter_offline_logs_v1';
  static const int maxLogs = 100;

  final LocalJsonStore _store;
  final List<PendingCommand> _pendingCommands = [];
  final List<IrrigationLogEntry> _logs = [];
  bool _loaded = false;

  List<PendingCommand> get pendingCommands =>
      List.unmodifiable(_pendingCommands);
  List<IrrigationLogEntry> get logs => List.unmodifiable(_logs);

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;

    final rawCmds = await _store.getString(_commandsKey);
    if (rawCmds != null && rawCmds.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawCmds);
        if (decoded is List) {
          _pendingCommands
            ..clear()
            ..addAll(
              decoded
                  .whereType<Map>()
                  .map((m) => PendingCommand.fromJson(Map<String, dynamic>.from(m))),
            );
        }
      } catch (_) {
        _pendingCommands.clear();
      }
    }

    final rawLogs = await _store.getString(_logsKey);
    if (rawLogs != null && rawLogs.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawLogs);
        if (decoded is List) {
          _logs
            ..clear()
            ..addAll(
              decoded
                  .whereType<Map>()
                  .map((m) => IrrigationLogEntry.fromJson(Map<String, dynamic>.from(m))),
            );
        }
      } catch (_) {
        _logs.clear();
      }
    }
  }

  Future<void> enqueueCommand(PendingCommand command) async {
    await load();
    _pendingCommands.add(command);
    await _persistCommands();
  }

  Future<void> markSynced(String id) async {
    await load();
    _pendingCommands.removeWhere((c) => c.id == id);
    await _persistCommands();
  }

  Future<void> addLog(String message, {bool pendingSync = false}) async {
    await load();
    _logs.insert(
      0,
      IrrigationLogEntry(
        timestampIso: DateTime.now().toIso8601String(),
        message: message,
        pendingSync: pendingSync,
      ),
    );
    if (_logs.length > maxLogs) {
      _logs.removeRange(maxLogs, _logs.length);
    }
    await _persistLogs();
  }

  Future<void> _persistCommands() async {
    final encoded = jsonEncode(_pendingCommands.map((c) => c.toJson()).toList());
    await _store.setString(_commandsKey, encoded);
  }

  Future<void> _persistLogs() async {
    final encoded = jsonEncode(_logs.map((l) => l.toJson()).toList());
    await _store.setString(_logsKey, encoded);
  }
}
