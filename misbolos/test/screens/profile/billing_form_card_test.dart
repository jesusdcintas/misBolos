import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:misbolos/core/theme/app_theme_colors.dart';
import 'package:misbolos/models/app_settings.dart';
import 'package:misbolos/screens/profile/profile_screen.dart';

void main() {
  testWidgets(
    'guarda provincia y código postal al pulsar Guardar',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final settings = AppSettings(
        emisorNombre: 'DJ Pepe',
        emisorNIF: '12345678A',
        emisorCiudad: 'Sevilla',
        emisorProvincia: 'Sevilla',
        emisorCodigoPostal: '41001',
      );

      BillingFormData? guardado;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: const [AppThemeColors.light]),
          home: Scaffold(
            body: SingleChildScrollView(
              child: BillingFormCard(
                settings: settings,
                onSaved: (data) async => guardado = data,
              ),
            ),
          ),
        ),
      );

      final provinciaFinder = find.byKey(const ValueKey('fiscal_province'));
      final codigoPostalFinder = find.byKey(
        const ValueKey('fiscal_postal_code'),
      );

      expect(provinciaFinder, findsOneWidget);
      expect(codigoPostalFinder, findsOneWidget);

      expect(
        tester.widget<TextField>(find.descendant(
          of: provinciaFinder,
          matching: find.byType(TextField),
        )).controller!.text,
        'Sevilla',
      );
      expect(
        tester.widget<TextField>(find.descendant(
          of: codigoPostalFinder,
          matching: find.byType(TextField),
        )).controller!.text,
        '41001',
      );

      await tester.enterText(provinciaFinder, 'Málaga');
      await tester.enterText(codigoPostalFinder, '29001');
      await tester.pump();

      await tester.ensureVisible(find.text('Guardar datos fiscales'));
      await tester.tap(find.text('Guardar datos fiscales'));
      await tester.pumpAndSettle();

      expect(guardado, isNotNull);
      expect(guardado!.provincia, 'Málaga');
      expect(guardado!.codigoPostal, '29001');
      expect(guardado!.ciudad, 'Sevilla');
      expect(guardado!.nombre, 'DJ Pepe');
    },
  );
}
