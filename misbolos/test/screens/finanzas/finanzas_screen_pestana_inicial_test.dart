import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:misbolos/core/services/hapticos.dart';
import 'package:misbolos/core/theme/app_theme.dart';
import 'package:misbolos/models/invoice.dart';
import 'package:misbolos/providers/invoice_provider.dart';
import 'package:misbolos/screens/finanzas/finanzas_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Reproduce el fallo del paso 12: la guía manda a Finanzas con
/// `/finanzas?tab=gastos` desde una pantalla distinta del shell, y la pestaña
/// debe abrirse en Gastos e Inversiones, no en Clientes.

/// InvoicesNotifier de pega: Finanzas pide la lista al cambiar a la pestaña
/// de facturas, y sin esto reventaría al tocarse el provider.
class _FacturasDePrueba extends InvoicesNotifier {
  @override
  Future<List<Invoice>> build() async => <Invoice>[];

  @override
  Future<void> refreshFromCloud({String? reason, bool force = false}) async {}
}

/// Pantalla de inicio de pega: igual que el Dashboard, un botón dispara el
/// `context.go` a Finanzas con el parámetro.
class _InicioDePrueba extends StatelessWidget {
  final String destino;
  const _InicioDePrueba({required this.destino});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: ElevatedButton(
        onPressed: () => context.go(destino),
        child: const Text('Ir a Finanzas'),
      ),
    ),
  );
}

GoRouter _router(String destino) => GoRouter(
  initialLocation: '/',
  routes: [
    ShellRoute(
      builder: (context, state, child) => child,
      routes: [
        GoRoute(
          path: '/',
          pageBuilder: (context, state) => MaterialPage(
            key: state.pageKey,
            child: _InicioDePrueba(destino: destino),
          ),
        ),
        GoRoute(
          path: '/finanzas',
          pageBuilder: (context, state) => MaterialPage(
            key: state.pageKey,
            child: const FinanzasScreen(),
          ),
        ),
      ],
    ),
  ],
);

Future<void> _montar(WidgetTester tester, String destino) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        invoicesProvider.overrideWith(_FacturasDePrueba.new),
      ],
      child: MaterialApp.router(
        theme: AppTheme.light,
        routerConfig: _router(destino),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    Hapticos.fijarActivadosEnTests(false);
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'desde fuera del shell, context.go a /finanzas?tab=gastos abre Gastos',
    (tester) async {
      await _montar(tester, '/finanzas?tab=gastos');

      await tester.tap(find.text('Ir a Finanzas'));
      await tester.pumpAndSettle();

      // El TabController debe haber elegido la segunda pestaña: Gastos.
      final tabBar = tester.widget<TabBar>(find.byType(TabBar));
      expect(tabBar.controller!.index, PestanaFinanzas.gastos.index,
          reason: 'context.go con ?tab=gastos tiene que caer en Gastos');
    },
  );

  testWidgets(
    'sin ?tab, se queda en Facturas',
    (tester) async {
      await _montar(tester, '/finanzas');

      await tester.tap(find.text('Ir a Finanzas'));
      await tester.pumpAndSettle();

      final tabBar = tester.widget<TabBar>(find.byType(TabBar));
      expect(tabBar.controller!.index, PestanaFinanzas.facturas.index);
    },
  );

  // El caso de Clientes se cubre por `pestana_finanzas_test.dart` (nombre →
  // enum). Montar la pantalla con Clientes requiere los providers de la
  // lista de clientes, que no aportan nada a este test.
}
