import 'dart:convert';

import 'package:demeter_app/main.dart';
import 'package:demeter_app/models/auth_user.dart';
import 'package:demeter_app/models/irrigation_state.dart';
import 'package:demeter_app/services/auth_service.dart';
import 'package:demeter_app/services/irrigation_controller.dart';
import 'package:demeter_app/services/mock_bluetooth_service.dart';
import 'package:demeter_app/services/wifi_irrigation_transport.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('IrrigationState', () {
    test('computes water level ratio and missing mL accurately', () {
      const state = IrrigationState(
        currentWeightG: 1425.0,
        thresholdWeightG: 1200.0,
        targetWeightG: 1650.0,
      );
      expect(state.aduSpanG, 450.0);
      expect(state.waterLevelRatio, closeTo(0.5, 0.001));
      expect(state.missingWaterMl, 225.0);
    });

    test('builds telemetry and command frames with XOR checksum', () {
      const state = IrrigationState(
        currentWeightG: 1420.5,
        hoursSinceLastWatering: 18.5,
        valveOpen: false,
      );
      final frame = state.buildTelemetryFrame();
      expect(frame, startsWith('<DAT|P:1420.5|T:18.5|V:0|CHK:'));
      expect(frame, endsWith('>'));

      final cmd = IrrigationState.buildCommandFrame(open: true, durationSec: 30);
      expect(cmd, startsWith('<CMD|VALV:1|T:30|CHK:'));
    });
  });

  group('DemeterApp MVP Mockup', () {
    testWidgets('shows splash screen then renders dashboard and toggles valve',
        (tester) async {
      final service = MockBluetoothService(startTimer: false);
      final auth = AuthService(
        store: InMemorySecureStore(),
        initialUser: const AuthUser(
          email: 'admin@demeter.cl',
          role: 'Operador',
          deviceId: 'ESP32-Nodo1',
        ),
      );
      addTearDown(service.dispose);
      addTearDown(auth.dispose);

      await tester.pumpWidget(
        DemeterApp(
          service: service,
          authService: auth,
          splashDuration: const Duration(milliseconds: 50),
        ),
      );

      expect(find.text('Deméter'), findsOneWidget);
      expect(find.text('Control de Riego Gravimétrico'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 60));
      await tester.pumpAndSettle();

      expect(find.text('Deméter'), findsOneWidget);
      expect(find.text('1420.5'), findsOneWidget);
      expect(find.text('CERRADA'), findsOneWidget);

      await tester.tap(find.text('Regar (30s)'));
      await tester.pump();

      expect(find.text('ABIERTA'), findsOneWidget);
      expect(find.text('Detener'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('-60 g Evaporar'),
        200.0,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('-60 g Evaporar'));
      await tester.pump();

      await tester.scrollUntilVisible(
        find.text('1360.5'),
        -200.0,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('1360.5'), findsOneWidget);
    });
  });

  group('DemeterApp Dual Transport UI', () {
    testWidgets(
        'defaults to Bluetooth, switches to Wi-Fi, connects, triggers Tare, and switches to Simulator',
        (tester) async {
      var tared = false;
      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') {
          return http.Response(
            jsonEncode({
              'weight_g': tared ? 0.0 : 480.0,
              'threshold_g': 500.0,
              'target_g': 1650.0,
              'duration_s': 10,
              'pumping': false,
              'hours_since': 0.2,
            }),
            200,
          );
        }
        if (request.url.path == '/tare') {
          tared = true;
          return http.Response(jsonEncode({'weight_g': 0.0}), 200);
        }
        return http.Response('{}', 200);
      });

      final controller = IrrigationController(
        wifiTransport: WifiIrrigationTransport(
          client: mockClient,
          pollInterval: const Duration(hours: 1),
        ),
        startMockTimer: false,
      );
      final auth = AuthService(
        store: InMemorySecureStore(),
        initialUser: const AuthUser(
          email: 'admin@demeter.cl',
          role: 'Operador',
          deviceId: 'ESP32-Nodo1',
        ),
      );
      addTearDown(controller.dispose);
      addTearDown(auth.dispose);

      await tester.pumpWidget(
        DemeterApp(
          controller: controller,
          authService: auth,
          splashDuration: const Duration(milliseconds: 50),
        ),
      );
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pumpAndSettle();

      // Defaults to Bluetooth
      expect(find.text('Bluetooth'), findsOneWidget);
      expect(find.text('Buscar HC-05 / ESP32'), findsOneWidget);

      // Switch to Wi-Fi
      await tester.tap(find.text('Wi-Fi'));
      await tester.pumpAndSettle();
      expect(find.text('192.168.4.1'), findsWidgets);
      expect(find.text('Conectar Wi-Fi'), findsOneWidget);

      await tester.tap(find.text('Conectar Wi-Fi'));
      await tester.pumpAndSettle();
      expect(find.text('480.0'), findsOneWidget);

      await tester.tap(find.text('Tarar (0 g)'));
      await tester.pumpAndSettle();
      expect(tared, isTrue);
      expect(find.text('0.0'), findsOneWidget);

      await tester.tap(find.text('Simulador'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('-60 g Evaporar'),
        200.0,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('-60 g Evaporar'), findsOneWidget);
    });
  });

  group('DemeterApp Auth Flow', () {
    testWidgets(
        'lands on LoginScreen, rejects bad credentials, logs in, and logs out',
        (tester) async {
      final auth = AuthService(store: InMemorySecureStore());
      final service = MockBluetoothService(startTimer: false);
      final controller = IrrigationController(
        initialMode: ConnectionMode.mock,
        mockService: service,
        startMockTimer: false,
      );
      addTearDown(auth.dispose);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        DemeterApp(
          controller: controller,
          authService: auth,
          splashDuration: const Duration(milliseconds: 50),
        ),
      );
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pumpAndSettle();

      expect(find.text('Iniciar Sesión'), findsOneWidget);

      await tester.enterText(
        find.byType(TextField).at(0),
        'admin',
      );
      await tester.enterText(find.byType(TextField).at(1), 'badpass');
      await tester.tap(find.text('Iniciar Sesión'));
      await tester.pumpAndSettle();

      expect(
        find.text('Credenciales inválidas. Verifica tu usuario y contraseña.'),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField).at(1), '12345');
      await tester.tap(find.text('Iniciar Sesión'));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Cerrar sesión'), findsOneWidget);

      await tester.tap(find.byTooltip('Cerrar sesión'));
      await tester.pumpAndSettle();

      expect(find.text('Iniciar Sesión'), findsOneWidget);
    });
  });
}
