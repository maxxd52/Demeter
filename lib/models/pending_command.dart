/// Command types that can be queued locally while the ESP32 node is offline.
enum PendingCommandType { valve, config, tare }

/// Queued command persisted locally until the node connection is restored.
class PendingCommand {
  const PendingCommand({
    required this.id,
    required this.type,
    required this.payload,
    required this.createdAtIso,
    this.pendingSync = true,
  });

  final String id;
  final PendingCommandType type;
  final Map<String, dynamic> payload;
  final String createdAtIso;
  final bool pendingSync;

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'payload': payload,
        'createdAtIso': createdAtIso,
        'pendingSync': pendingSync,
      };

  factory PendingCommand.fromJson(Map<String, dynamic> json) {
    final typeName = json['type'] as String? ?? 'tare';
    final parsedType = PendingCommandType.values.firstWhere(
      (t) => t.name == typeName,
      orElse: () => PendingCommandType.tare,
    );
    return PendingCommand(
      id: json['id'] as String? ?? '',
      type: parsedType,
      payload: Map<String, dynamic>.from(
        (json['payload'] as Map?) ?? const {},
      ),
      createdAtIso: json['createdAtIso'] as String? ?? '',
      pendingSync: json['pendingSync'] as bool? ?? true,
    );
  }
}

/// Persisted operational log entry with offline synchronization status.
class IrrigationLogEntry {
  const IrrigationLogEntry({
    required this.timestampIso,
    required this.message,
    this.pendingSync = false,
  });

  final String timestampIso;
  final String message;
  final bool pendingSync;

  Map<String, dynamic> toJson() => {
        'timestampIso': timestampIso,
        'message': message,
        'pendingSync': pendingSync,
      };

  factory IrrigationLogEntry.fromJson(Map<String, dynamic> json) {
    return IrrigationLogEntry(
      timestampIso: json['timestampIso'] as String? ?? '',
      message: json['message'] as String? ?? '',
      pendingSync: json['pendingSync'] as bool? ?? false,
    );
  }
}
