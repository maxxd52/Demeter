import 'package:flutter/material.dart';
import '../models/irrigation_state.dart';
import '../services/auth_service.dart';
import '../services/irrigation_controller.dart';
import '../services/irrigation_transport.dart';
import 'login_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.controller,
    this.authService,
  });

  final IrrigationController controller;
  final AuthService? authService;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late final TextEditingController _wifiHostController;
  late double _draftThreshold;
  late double _draftTarget;
  late double _draftMaxHours;
  late int _draftPulseSec;

  @override
  void initState() {
    super.initState();
    _wifiHostController = TextEditingController(text: widget.controller.wifiHost);
    _syncDraftsFromState();
  }

  @override
  void dispose() {
    _wifiHostController.dispose();
    super.dispose();
  }

  void _syncDraftsFromState() {
    final s = widget.controller.state;
    _draftThreshold = s.thresholdWeightG;
    _draftTarget = s.targetWeightG;
    _draftMaxHours = s.maxHoursBetweenWaterings;
    _draftPulseSec = s.pulseDurationSec;
  }

  IconData _modeIcon(ConnectionMode mode, bool connected) {
    switch (mode) {
      case ConnectionMode.wifi:
        return connected ? Icons.wifi : Icons.wifi_off;
      case ConnectionMode.bluetooth:
        return connected ? Icons.bluetooth_connected : Icons.bluetooth_disabled;
      case ConnectionMode.mock:
        return Icons.science_outlined;
    }
  }

  String _modeStatusLabel(IrrigationState s) {
    switch (s.mode) {
      case ConnectionMode.wifi:
        return s.connected ? 'Wi-Fi Conectado' : 'Wi-Fi Desconectado';
      case ConnectionMode.bluetooth:
        return s.connected ? 'BT Conectado' : 'BT Desconectado';
      case ConnectionMode.mock:
        return s.connected ? 'Simulador Activo' : 'Simulador Pausado';
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final s = widget.controller.state;
        final colorScheme = Theme.of(context).colorScheme;

        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1B5E20),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.eco_rounded,
                    size: 20,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 10),
                const Flexible(
                  child: Text(
                    'Deméter',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: ActionChip(
                  backgroundColor: s.connected
                      ? const Color(0xFFE3F2E1)
                      : colorScheme.errorContainer,
                  side: BorderSide(
                    color: s.connected
                        ? const Color(0xFF81C784)
                        : colorScheme.error.withValues(alpha: 0.4),
                  ),
                  avatar: Icon(
                    _modeIcon(s.mode, s.connected),
                    size: 16,
                    color: s.connected ? const Color(0xFF1B5E20) : colorScheme.error,
                  ),
                  label: Text(
                    _modeStatusLabel(s),
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: s.connected
                          ? const Color(0xFF1B5E20)
                          : colorScheme.onErrorContainer,
                    ),
                  ),
                  onPressed: widget.controller.toggleConnection,
                ),
              ),
              if (widget.authService != null)
                IconButton(
                  tooltip: 'Cerrar sesión',
                  icon: const Icon(Icons.logout_rounded),
                  onPressed: () async {
                    final auth = widget.authService!;
                    await auth.logout();
                    if (!context.mounted) return;
                    Navigator.of(context).pushReplacement(
                      MaterialPageRoute(
                        builder: (_) => LoginScreen(
                          authService: auth,
                          controller: widget.controller,
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _ConnectionCard(
                  mode: widget.controller.mode,
                  connected: s.connected,
                  lastError: s.lastError,
                  pendingSyncCount: widget.controller.pendingSyncCount,
                  wifiHostController: _wifiHostController,
                  bluetoothDevices: widget.controller.bluetoothDevices,
                  selectedBluetoothAddress:
                      widget.controller.selectedBluetoothAddress,
                  isScanningBluetooth: widget.controller.isScanningBluetooth,
                  onModeChanged: (m) => widget.controller.setMode(m),
                  onConnectWifi: () =>
                      widget.controller.connectWifi(_wifiHostController.text),
                  onDisconnect: () => widget.controller.disconnect(),
                  onScanBluetooth: () => widget.controller.scanBluetooth(),
                  onSelectBluetoothDevice: (addr) =>
                      widget.controller.selectBluetoothDevice(addr),
                  onConnectBluetooth: () => widget.controller.connectBluetooth(),
                ),
                const SizedBox(height: 12),
                _MockupBanner(state: s),
                const SizedBox(height: 12),
                _GravimetricCard(
                  state: s,
                  onTare: s.mode != ConnectionMode.mock || s.connected
                      ? () {
                          final wasOffline = !s.connected;
                          widget.controller.tare();
                          if (wasOffline) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Sin conexión: acción guardada en cola offline',
                                ),
                                duration: Duration(seconds: 2),
                              ),
                            );
                          }
                        }
                      : null,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: _TemporalCard(state: s)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _ValveCard(
                        state: s,
                        onToggle: () {
                          final wasOffline = !s.connected;
                          widget.controller.toggleManualValve();
                          if (wasOffline) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Sin conexión: acción guardada en cola offline',
                                ),
                                duration: Duration(seconds: 2),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                  ],
                ),
                if (s.mode == ConnectionMode.mock) ...[
                  const SizedBox(height: 12),
                  _SimulatorCard(
                    onEvaporate: () => widget.controller.simulateEvaporation(60),
                    onAdvanceTime: () =>
                        widget.controller.simulateAdvanceTime(6),
                    onReset: () {
                      widget.controller.resetMockup();
                      setState(_syncDraftsFromState);
                    },
                  ),
                ],
                const SizedBox(height: 12),
                _ParametersCard(
                  thresholdG: _draftThreshold,
                  targetG: _draftTarget,
                  maxHours: _draftMaxHours,
                  pulseSec: _draftPulseSec,
                  onThresholdChanged: (v) => setState(() {
                    _draftThreshold = v;
                    if (_draftTarget <= v + 50) {
                      _draftTarget = (v + 100).clamp(250.0, 10000.0);
                    }
                  }),
                  onTargetChanged: (v) => setState(() => _draftTarget = v),
                  onMaxHoursChanged: (v) => setState(() => _draftMaxHours = v),
                  onPulseChanged: (v) => setState(() => _draftPulseSec = v),
                  onSave: s.mode != ConnectionMode.mock || s.connected
                      ? () {
                          final wasOffline = !s.connected;
                          widget.controller.updateParameters(
                            thresholdG: _draftThreshold,
                            targetG: _draftTarget,
                            maxHours: _draftMaxHours,
                            pulseSec: _draftPulseSec,
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                wasOffline
                                    ? 'Sin conexión: acción guardada en cola offline'
                                    : 'Parámetros enviados al Nodo 1',
                              ),
                              duration: const Duration(seconds: 2),
                            ),
                          );
                        }
                      : null,
                ),
                const SizedBox(height: 12),
                _SerialLogCard(mode: s.mode, frames: s.frameHistory),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({
    required this.mode,
    required this.connected,
    required this.lastError,
    required this.pendingSyncCount,
    required this.wifiHostController,
    required this.bluetoothDevices,
    required this.selectedBluetoothAddress,
    required this.isScanningBluetooth,
    required this.onModeChanged,
    required this.onConnectWifi,
    required this.onDisconnect,
    required this.onScanBluetooth,
    required this.onSelectBluetoothDevice,
    required this.onConnectBluetooth,
  });

  final ConnectionMode mode;
  final bool connected;
  final String? lastError;
  final int pendingSyncCount;
  final TextEditingController wifiHostController;
  final List<BluetoothDeviceSummary> bluetoothDevices;
  final String? selectedBluetoothAddress;
  final bool isScanningBluetooth;
  final ValueChanged<ConnectionMode> onModeChanged;
  final VoidCallback onConnectWifi;
  final VoidCallback onDisconnect;
  final VoidCallback onScanBluetooth;
  final ValueChanged<String?> onSelectBluetoothDevice;
  final VoidCallback onConnectBluetooth;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: connected
                        ? const Color(0xFF2E7D32)
                        : cs.error,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Conexión al Nodo 1',
                  style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                if (pendingSyncCount > 0)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: cs.secondaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'Pendientes por sincronizar: $pendingSyncCount',
                      style: tt.labelSmall?.copyWith(
                        color: cs.onSecondaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ConnectionMode>(
                segments: const [
                  ButtonSegment(
                    value: ConnectionMode.bluetooth,
                    icon: Icon(Icons.bluetooth, size: 16),
                    label: Text('Bluetooth'),
                  ),
                  ButtonSegment(
                    value: ConnectionMode.wifi,
                    icon: Icon(Icons.wifi, size: 16),
                    label: Text('Wi-Fi'),
                  ),
                  ButtonSegment(
                    value: ConnectionMode.mock,
                    icon: Icon(Icons.science_outlined, size: 16),
                    label: Text('Simulador'),
                  ),
                ],
                selected: {mode},
                onSelectionChanged: (selection) {
                  if (selection.isNotEmpty) {
                    onModeChanged(selection.first);
                  }
                },
              ),
            ),
            if (mode == ConnectionMode.wifi) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: wifiHostController,
                      decoration: const InputDecoration(
                        labelText: 'IP del Nodo (ESP32 AP)',
                        hintText: '192.168.4.1',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: connected ? onDisconnect : onConnectWifi,
                    child: Text(connected ? 'Desconectar' : 'Conectar Wi-Fi'),
                  ),
                ],
              ),
            ],
            if (mode == ConnectionMode.bluetooth) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: bluetoothDevices.any(
                              (d) => d.address == selectedBluetoothAddress)
                          ? selectedBluetoothAddress
                          : null,
                      decoration: const InputDecoration(
                        labelText: 'Dispositivo HC-05 / ESP32',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: bluetoothDevices
                          .map(
                            (d) => DropdownMenuItem(
                              value: d.address,
                              child: Text(
                                d.displayName,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: onSelectBluetoothDevice,
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: isScanningBluetooth ? null : onScanBluetooth,
                    child: Text(
                      isScanningBluetooth ? 'Buscando...' : 'Buscar HC-05 / ESP32',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: connected
                      ? onDisconnect
                      : (selectedBluetoothAddress != null
                          ? onConnectBluetooth
                          : null),
                  child: Text(
                    connected ? 'Desconectar Bluetooth' : 'Conectar Bluetooth',
                  ),
                ),
              ),
            ],
            if (lastError != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: cs.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  lastError!,
                  style: tt.bodySmall?.copyWith(color: cs.onErrorContainer),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MockupBanner extends StatelessWidget {
  const _MockupBanner({required this.state});

  final IrrigationState state;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final String fallbackText;
    switch (state.mode) {
      case ConnectionMode.wifi:
        fallbackText = state.connected
            ? 'Enlace Wi-Fi activo (${state.connectionLabel})'
            : 'Modo Wi-Fi principal • Conéctate a Demeter-Riego (192.168.4.1)';
      case ConnectionMode.bluetooth:
        fallbackText = state.connected
            ? 'Enlace Bluetooth SPP activo (${state.connectionLabel})'
            : 'Modo Bluetooth de emergencia • Vincula HC-05 o ESP32';
      case ConnectionMode.mock:
        fallbackText =
            'Maqueta MVP • Nodo 1 simulado (HX711 + DS3231 + HC-05)';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: cs.secondaryContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 18, color: cs.onSecondaryContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              state.autoTriggeredReason != null
                  ? 'Disparo activo: ${state.autoTriggeredReason}'
                  : fallbackText,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: cs.onSecondaryContainer,
                    fontWeight: FontWeight.w500,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GravimetricCard extends StatelessWidget {
  const _GravimetricCard({required this.state, this.onTare});

  final IrrigationState state;
  final VoidCallback? onTare;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;

    final String statusLabel;
    final List<Color> gradientColors;
    if (state.valveOpen) {
      statusLabel = 'Regando';
      gradientColors = const [Color(0xFF01579B), Color(0xFF0288D1)];
    } else if (state.isDroughtAlert) {
      statusLabel = 'Alerta Sequía';
      gradientColors = const [Color(0xFFBF360C), Color(0xFFE65100)];
    } else {
      statusLabel = 'ADU Óptima';
      gradientColors = const [Color(0xFF1B5E20), Color(0xFF2E7D32)];
    }

    final aduPercent = (state.waterLevelRatio * 100).round();

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradientColors,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: gradientColors.first.withValues(alpha: 0.28),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Masa Gravimétrica (HX711)',
                  style: tt.titleSmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.92),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    statusLabel,
                    style: tt.labelSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            state.currentWeightG.toStringAsFixed(1),
                            style: tt.displaySmall?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'g',
                            style: tt.titleMedium?.copyWith(
                              color: Colors.white.withValues(alpha: 0.85),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      OutlinedButton.icon(
                        onPressed: onTare,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.55),
                          ),
                          backgroundColor: Colors.white.withValues(alpha: 0.12),
                          visualDensity: VisualDensity.compact,
                        ),
                        icon: const Icon(Icons.exposure_zero, size: 17),
                        label: const Text('Tarar (0 g)'),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: 72,
                  height: 72,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox(
                        width: 68,
                        height: 68,
                        child: CircularProgressIndicator(
                          value: state.waterLevelRatio,
                          strokeWidth: 7,
                          backgroundColor: Colors.white.withValues(alpha: 0.22),
                          valueColor:
                              const AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '$aduPercent%',
                            style: tt.titleSmall?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'ADU',
                            style: tt.labelSmall?.copyWith(
                              color: Colors.white.withValues(alpha: 0.8),
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: state.waterLevelRatio,
                minHeight: 8,
                backgroundColor: Colors.white.withValues(alpha: 0.22),
                valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Umbral: ${state.thresholdWeightG.round()} g',
                  style: tt.bodySmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.9),
                  ),
                ),
                Text(
                  'Objetivo (CC): ${state.targetWeightG.round()} g',
                  style: tt.bodySmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.9),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Déficit hídrico: ${state.missingWaterMl.toStringAsFixed(0)} mL a Capacidad de Campo',
                style: tt.bodySmall?.copyWith(
                  color: Colors.white.withValues(alpha: 0.95),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TemporalCard extends StatelessWidget {
  const _TemporalCard({required this.state});

  final IrrigationState state;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final ratio = (state.hoursSinceLastWatering / state.maxHoursBetweenWaterings)
        .clamp(0.0, 1.0);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE3F2E1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.schedule, size: 16, color: cs.primary),
                ),
                const SizedBox(width: 8),
                Text('Reloj RTC', style: tt.titleSmall),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              '${state.hoursSinceLastWatering.toStringAsFixed(1)} h',
              style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
            ),
            Text(
              'Máx: ${state.maxHoursBetweenWaterings.round()} h',
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(value: ratio),
          ],
        ),
      ),
    );
  }
}

class _ValveCard extends StatelessWidget {
  const _ValveCard({required this.state, required this.onToggle});

  final IrrigationState state;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final isOpen = state.valveOpen;

    return Card(
      color: isOpen ? const Color(0xFFE8F4FD) : Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: isOpen
                        ? const Color(0xFF0288D1).withValues(alpha: 0.16)
                        : const Color(0xFFEEF2EC),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    isOpen ? Icons.water_drop : Icons.water_drop_outlined,
                    size: 16,
                    color: isOpen
                        ? const Color(0xFF0277BD)
                        : cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 8),
                Text('Válvula 12V', style: tt.titleSmall),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              isOpen ? 'ABIERTA' : 'CERRADA',
              style: tt.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: isOpen ? const Color(0xFF0277BD) : cs.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonal(
                onPressed: state.mode != ConnectionMode.mock || state.connected
                    ? onToggle
                    : null,
                child: Text(isOpen ? 'Detener' : 'Regar (${state.pulseDurationSec}s)'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SimulatorCard extends StatelessWidget {
  const _SimulatorCard({
    required this.onEvaporate,
    required this.onAdvanceTime,
    required this.onReset,
  });

  final VoidCallback onEvaporate;
  final VoidCallback onAdvanceTime;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Controles del Simulador (Maqueta)', style: tt.titleSmall),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: onEvaporate,
                  icon: const Icon(Icons.wb_sunny_outlined, size: 18),
                  label: const Text('-60 g Evaporar'),
                ),
                OutlinedButton.icon(
                  onPressed: onAdvanceTime,
                  icon: const Icon(Icons.fast_forward_outlined, size: 18),
                  label: const Text('+6 h Tiempo'),
                ),
                TextButton.icon(
                  onPressed: onReset,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Reiniciar'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ParametersCard extends StatelessWidget {
  const _ParametersCard({
    required this.thresholdG,
    required this.targetG,
    required this.maxHours,
    required this.pulseSec,
    required this.onThresholdChanged,
    required this.onTargetChanged,
    required this.onMaxHoursChanged,
    required this.onPulseChanged,
    required this.onSave,
  });

  final double thresholdG;
  final double targetG;
  final double maxHours;
  final int pulseSec;
  final ValueChanged<double> onThresholdChanged;
  final ValueChanged<double> onTargetChanged;
  final ValueChanged<double> onMaxHoursChanged;
  final ValueChanged<int> onPulseChanged;
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Parámetros Nodo 1 (EEPROM)', style: tt.titleSmall),
            const SizedBox(height: 8),
            _SliderRow(
              label: 'Umbral de Sequía (P_umbral)',
              valueLabel: '${thresholdG.round()} g',
              value: thresholdG,
              min: 200,
              max: 3000,
              onChanged: onThresholdChanged,
            ),
            _SliderRow(
              label: 'Capacidad de Campo (P_objetivo)',
              valueLabel: '${targetG.round()} g',
              value: targetG.clamp(thresholdG + 50, 4000),
              min: thresholdG + 50,
              max: 4000,
              onChanged: onTargetChanged,
            ),
            _SliderRow(
              label: 'Intervalo Máximo (T_max)',
              valueLabel: '${maxHours.round()} h',
              value: maxHours,
              min: 6,
              max: 168,
              onChanged: onMaxHoursChanged,
            ),
            _SliderRow(
              label: 'Pulso de Riego (T_riego)',
              valueLabel: '$pulseSec s',
              value: pulseSec.toDouble(),
              min: 1,
              max: 180,
              onChanged: (v) => onPulseChanged(v.round()),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: onSave,
                icon: const Icon(Icons.send_outlined, size: 18),
                label: const Text('Enviar <SET> al Nodo 1'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: tt.bodySmall),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFE3F2E1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                valueLabel,
                style: tt.bodySmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFF1B5E20),
                ),
              ),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _SerialLogCard extends StatelessWidget {
  const _SerialLogCard({required this.mode, required this.frames});

  final ConnectionMode mode;
  final List<String> frames;

  Color _lineColor(String line) {
    if (line.startsWith('ERR')) return const Color(0xFFFF8A80);
    if (line.startsWith('TX')) return const Color(0xFF81D4FA);
    if (line.startsWith('RX')) return const Color(0xFFA5D6A7);
    return const Color(0xFFFFE082);
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final String title;
    switch (mode) {
      case ConnectionMode.wifi:
        title = 'Registro HTTP Wi-Fi';
      case ConnectionMode.bluetooth:
        title = 'Registro Serial Bluetooth (9600 bps)';
      case ConnectionMode.mock:
        title = 'Registro Simulador';
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.terminal, size: 17, color: Color(0xFF1B5E20)),
                const SizedBox(width: 6),
                Text(title, style: tt.titleSmall),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              height: 132,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF101C14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: ListView.builder(
                itemCount: frames.length,
                itemBuilder: (context, index) => Text(
                  frames[index],
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: _lineColor(frames[index]),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
