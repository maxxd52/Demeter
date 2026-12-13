import 'package:flutter/material.dart';
import 'models/irrigation_state.dart';
import 'screens/splash_screen.dart';
import 'services/auth_service.dart';
import 'services/irrigation_controller.dart';
import 'services/mock_bluetooth_service.dart';
import 'services/offline_sync_store.dart';

void main() {
  runApp(const DemeterApp());
}

class DemeterApp extends StatefulWidget {
  const DemeterApp({
    super.key,
    this.controller,
    this.service,
    this.authService,
    this.splashDuration = const Duration(milliseconds: 1400),
  });

  final IrrigationController? controller;
  final MockBluetoothService? service;
  final AuthService? authService;
  final Duration splashDuration;

  @override
  State<DemeterApp> createState() => _DemeterAppState();
}

class _DemeterAppState extends State<DemeterApp> {
  late final IrrigationController _controller;
  late final AuthService _authService;
  late final bool _ownsController;
  late final bool _ownsAuthService;

  @override
  void initState() {
    super.initState();
    if (widget.controller != null) {
      _ownsController = false;
      _controller = widget.controller!;
    } else if (widget.service != null) {
      _ownsController = true;
      _controller = IrrigationController(
        initialMode: ConnectionMode.mock,
        mockService: widget.service,
      );
    } else {
      _ownsController = true;
      _controller = IrrigationController(syncStore: OfflineSyncStore());
    }

    if (widget.authService != null) {
      _ownsAuthService = false;
      _authService = widget.authService!;
    } else {
      _ownsAuthService = true;
      _authService = AuthService();
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    if (_ownsAuthService) {
      _authService.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const seedGreen = Color(0xFF1B5E20);
    final colorScheme = ColorScheme.fromSeed(
      seedColor: seedGreen,
      brightness: Brightness.light,
    );

    return MaterialApp(
      title: 'Deméter',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: colorScheme,
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF3F6F1),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFFF3F6F1),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Color(0xFFDCE5D7)),
          ),
        ),
        sliderTheme: SliderThemeData(
          activeTrackColor: colorScheme.primary,
          inactiveTrackColor: const Color(0xFFDCE5D7),
          thumbColor: colorScheme.primary,
        ),
      ),
      home: SplashScreen(
        controller: _controller,
        authService: _authService,
        duration: widget.splashDuration,
      ),
    );
  }
}
