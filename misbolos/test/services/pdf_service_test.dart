import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:misbolos/core/constants/app_strings.dart';
import 'package:misbolos/models/app_settings.dart';
import 'package:misbolos/models/client.dart';
import 'package:misbolos/models/invoice.dart';
import 'package:misbolos/services/pdf_service.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// Busca [needle] en cualquier stream del PDF, descomprimiendo los que vienen
/// con FlateDecode. Así los tests pueden comprobar un texto renderizado sin
/// depender del empaquetado binario.
bool _pdfContainsText(List<int> pdfBytes, String needle) {
  final raw = latin1.decode(pdfBytes, allowInvalid: true);
  if (raw.contains(needle)) return true;
  final streamRegex = RegExp(
    r'stream\r?\n(.*?)\r?\nendstream',
    dotAll: true,
  );
  for (final match in streamRegex.allMatches(raw)) {
    final streamBytes = latin1.encode(match.group(1)!);
    try {
      final decoded = ZLibCodec().decode(streamBytes);
      final decodedText = latin1.decode(decoded, allowInvalid: true);
      if (decodedText.contains(needle)) return true;
    } catch (_) {
      // Stream sin comprimir o cabecera inesperada; seguimos.
    }
  }
  return false;
}

class _FakePathProviderPlatform extends PathProviderPlatform {
  @override
  Future<String?> getApplicationDocumentsPath() async {
    return Directory.systemTemp.createTempSync('misbolos_pdf_test').path;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    PathProviderPlatform.instance = _FakePathProviderPlatform();
  });

  test('genera un PDF multipágina cuando hay muchas líneas de concepto', () async {
    final service = PdfService();
    final client = Client(
      nombre: 'Cliente de prueba',
      cifNif: 'B12345678',
      direccion: 'Calle Prueba 123',
      ciudad: 'Madrid',
      provincia: 'Madrid',
      codigoPostal: '28001',
      email: 'cliente@ejemplo.com',
      telefono: '600000000',
    );
    final settings = AppSettings(
      emisorNombre: 'Mis Bolos SL',
      emisorNIF: 'B98765432',
      emisorDireccion: 'Avenida del Sol 45',
      emisorCiudad: 'Valencia',
      emisorProvincia: 'Valencia',
      emisorCodigoPostal: '46001',
      emisorEmail: 'info@misbolos.test',
      emisorTelefono: '961000000',
      iban: 'ES12 3456 7890 1234 5678 9012',
      pdfTheme: 'clasico',
    );

    final items = List.generate(25, (index) {
      return InvoiceLineItem(
        cantidad: 1,
        descripcion:
            'Concepto de prueba muy largo para verificar el salto de página ${index + 1} y asegurar que el contenido de la tabla se distribuye en varias hojas sin perder información.',
        precioUnitario: 120.0 + index,
      );
    });

    final invoice = Invoice(
      numero: 1001,
      fecha: DateTime(2026, 8, 10),
      clientId: 'client-1',
      gigId: 'gig-1',
      items: items,
      subtotal: 25 * 120.0 + 25 * 24.0 / 2,
      ivaRate: 0.21,
      ivaAmount: 0,
      irpfRate: 0.0,
      total: 0,
    );

    final file = await service.generateInvoicePdf(
      invoice: invoice,
      client: client,
      settings: settings,
    );

    expect(await file.exists(), isTrue);

    final pdfBytes = await file.readAsBytes();
    final pdfText = latin1.decode(pdfBytes);
    final pageCountMatches = RegExp(r'/Count\s+(\d+)').allMatches(pdfText);

    expect(pageCountMatches, isNotEmpty, reason: 'El PDF no contiene un árbol de páginas válido.');

    final pageCount = int.parse(pageCountMatches.first.group(1)!);
    expect(pageCount, greaterThan(1));
  });

  test('una factura de 12 líneas ocupa como máximo dos páginas', () async {
    final service = PdfService();
    final client = Client(
      nombre: 'Cliente de prueba',
      cifNif: 'B12345678',
      direccion: 'Calle Prueba 123',
      ciudad: 'Madrid',
      provincia: 'Madrid',
      codigoPostal: '28001',
      email: 'cliente@ejemplo.com',
      telefono: '600000000',
    );
    final settings = AppSettings(
      emisorNombre: 'Mis Bolos SL',
      emisorNIF: 'B98765432',
      emisorDireccion: 'Avenida del Sol 45',
      emisorCiudad: 'Valencia',
      emisorProvincia: 'Valencia',
      emisorCodigoPostal: '46001',
      emisorEmail: 'info@misbolos.test',
      emisorTelefono: '961000000',
      iban: 'ES12 3456 7890 1234 5678 9012',
      pdfTheme: 'clasico',
    );

    final items = List.generate(12, (index) {
      return InvoiceLineItem(
        cantidad: 1,
        descripcion:
            'Concepto compacto ${index + 1} para validar la densidad de la tabla y comprobar que la factura cabe en una o dos páginas.',
        precioUnitario: 45.0 + index,
      );
    });

    final invoice = Invoice(
      numero: 41,
      fecha: DateTime(2026, 8, 10),
      clientId: 'client-1',
      gigId: 'gig-1',
      items: items,
      subtotal: 12 * 45.0,
      ivaRate: 0.21,
      ivaAmount: 0,
      irpfRate: 0.0,
      total: 0,
    );

    final file = await service.generateInvoicePdf(
      invoice: invoice,
      client: client,
      settings: settings,
    );

    final pdfBytes = await file.readAsBytes();
    final pdfText = latin1.decode(pdfBytes);
    final pageCountMatches = RegExp(r'/Count\s+(\d+)').allMatches(pdfText);

    expect(pageCountMatches, isNotEmpty);

    final pageCount = int.parse(pageCountMatches.first.group(1)!);
    expect(pageCount, lessThanOrEqualTo(2));
  });

  test('sin pie de factura configurado, el PDF no incluye ese texto', () async {
    final service = PdfService();
    final client = Client(
      nombre: 'Cliente de prueba',
      cifNif: 'B12345678',
      direccion: 'Calle Prueba 123',
      ciudad: 'Madrid',
      provincia: 'Madrid',
      codigoPostal: '28001',
      email: 'cliente@ejemplo.com',
      telefono: '600000000',
    );
    // Sin invoiceFooter: el constructor por defecto lo deja en null.
    final settings = AppSettings(
      emisorNombre: 'Mis Bolos SL',
      emisorNIF: 'B98765432',
      pdfTheme: 'clasico',
    );
    final invoice = Invoice(
      numero: 77,
      fecha: DateTime(2026, 12, 11),
      clientId: 'client-1',
      gigId: 'gig-1',
      items: [
        InvoiceLineItem(
          cantidad: 1,
          descripcion: 'Servicio musical',
          precioUnitario: 200.0,
        ),
      ],
      subtotal: 200.0,
      ivaRate: 0.21,
      ivaAmount: 42.0,
      irpfRate: 0.0,
      total: 242.0,
    );

    final file = await service.generateInvoicePdf(
      invoice: invoice,
      client: client,
      settings: settings,
    );
    final bytes = await file.readAsBytes();

    expect(
      _pdfContainsText(bytes, 'REGIMEN_PIE_TEST'),
      isFalse,
      reason: 'No debería aparecer un texto que nadie ha configurado.',
    );
  });

  test('con pie de factura, el texto aparece en el PDF generado', () async {
    final service = PdfService();
    final client = Client(
      nombre: 'Cliente de prueba',
      cifNif: 'B12345678',
      direccion: 'Calle Prueba 123',
      ciudad: 'Madrid',
      provincia: 'Madrid',
      codigoPostal: '28001',
      email: 'cliente@ejemplo.com',
      telefono: '600000000',
    );
    // Texto ASCII a propósito: así el test no depende de cómo codifique el
    // paquete pdf los caracteres acentuados dentro del stream.
    const footer = 'REGIMEN_PIE_TEST acogida al criterio de caja';
    final settings = AppSettings(
      emisorNombre: 'Mis Bolos SL',
      emisorNIF: 'B98765432',
      pdfTheme: 'clasico',
      invoiceFooter: footer,
    );
    final invoice = Invoice(
      numero: 78,
      fecha: DateTime(2026, 12, 11),
      clientId: 'client-1',
      gigId: 'gig-1',
      items: [
        InvoiceLineItem(
          cantidad: 1,
          descripcion: 'Servicio musical',
          precioUnitario: 200.0,
        ),
      ],
      subtotal: 200.0,
      ivaRate: 0.21,
      ivaAmount: 42.0,
      irpfRate: 0.0,
      total: 242.0,
    );

    final file = await service.generateInvoicePdf(
      invoice: invoice,
      client: client,
      settings: settings,
    );
    final bytes = await file.readAsBytes();

    expect(
      _pdfContainsText(bytes, 'REGIMEN_PIE_TEST'),
      isTrue,
      reason: 'El pie de factura configurado debe aparecer en el PDF.',
    );
  });

  // === Etiquetas del PDF ===
  //
  // El texto renderizado por el PDF viaja como índices de glifos TTF, así
  // que no se puede buscar literalmente en los bytes. Lo que sí se puede
  // probar directamente es el string que se le pasa al widget pw.Text: por
  // eso PdfService expone taxLabel, irpfLabel y paymentMethodLine.

  test('etiqueta del IVA: 21 % → «IVA (21 %)»', () {
    expect(PdfService.taxLabel(0.21), 'IVA (21 %)');
  });

  test('etiqueta del IVA: 10 % → «IVA (10 %)»', () {
    expect(PdfService.taxLabel(0.10), 'IVA (10 %)');
  });

  test('etiqueta del IVA: 0 % → «IVA (0 %)»', () {
    expect(PdfService.taxLabel(0.0), 'IVA (0 %)');
  });

  test('etiqueta antigua ya no se usa', () {
    expect(PdfService.taxLabel(0.21).contains('Impuesto'), isFalse);
    expect(PdfService.taxLabel(0.21).contains('ventas'), isFalse);
  });

  test('etiqueta del IRPF al 15 %: «Retención IRPF (15 %)»', () {
    expect(PdfService.irpfLabel(0.15), 'Retención IRPF (15 %)');
  });

  // === Línea del método de pago ===

  test('transferencia imprime «Método de pago: Transferencia bancaria»', () {
    expect(
      PdfService.paymentMethodLine(PaymentMethod.transferencia),
      'Método de pago: Transferencia bancaria',
    );
  });

  test('efectivo imprime «Método de pago: Efectivo»', () {
    expect(
      PdfService.paymentMethodLine(PaymentMethod.efectivo),
      'Método de pago: Efectivo',
    );
  });

  test('«ninguno» no imprime ninguna línea de método de pago', () {
    expect(PdfService.paymentMethodLine(PaymentMethod.ninguno), isNull);
  });

  test('factura antigua (null) no imprime ninguna línea de método de pago', () {
    expect(PdfService.paymentMethodLine(null), isNull);
  });

  // === El PDF se genera sin reventar con cada combinación ===

  Future<void> generarPdf({
    required double ivaRate,
    required double irpfRate,
    PaymentMethod? paymentMethod,
    String iban = 'ES12 3456 7890 1234 5678 9012',
  }) async {
    final service = PdfService();
    final client = Client(
      nombre: 'Cliente de prueba',
      cifNif: 'B12345678',
      direccion: 'Calle Prueba 123',
      ciudad: 'Madrid',
      provincia: 'Madrid',
      codigoPostal: '28001',
    );
    final settings = AppSettings(
      emisorNombre: 'Mis Bolos SL',
      emisorNIF: 'B98765432',
      pdfTheme: 'clasico',
      iban: iban,
    );
    final invoice = Invoice(
      numero: 100,
      fecha: DateTime(2026, 12, 11),
      clientId: 'client-1',
      gigId: 'gig-1',
      items: [
        InvoiceLineItem(
          cantidad: 1,
          descripcion: 'Servicio musical',
          precioUnitario: 200.0,
        ),
      ],
      subtotal: 200.0,
      ivaRate: ivaRate,
      irpfRate: irpfRate,
      paymentMethod: paymentMethod,
    );
    final file = await service.generateInvoicePdf(
      invoice: invoice,
      client: client,
      settings: settings,
    );
    expect(await file.exists(), isTrue);
  }

  test('genera PDF con IVA 21 % y sin retención', () async {
    await generarPdf(ivaRate: 0.21, irpfRate: 0);
  });

  test('genera PDF con IVA 10 % y sin retención', () async {
    await generarPdf(ivaRate: 0.10, irpfRate: 0);
  });

  test('genera PDF con IVA 0 % y sin retención', () async {
    await generarPdf(ivaRate: 0.0, irpfRate: 0);
  });

  test('genera PDF con IVA 21 % y retención 15 %', () async {
    await generarPdf(ivaRate: 0.21, irpfRate: 0.15);
  });

  for (final method in [
    PaymentMethod.transferencia,
    PaymentMethod.efectivo,
    PaymentMethod.ninguno,
  ]) {
    test('genera PDF con método ${method.name} y con IBAN', () async {
      await generarPdf(ivaRate: 0.21, irpfRate: 0, paymentMethod: method);
    });

    test('genera PDF con método ${method.name} y sin IBAN', () async {
      await generarPdf(
        ivaRate: 0.21,
        irpfRate: 0,
        paymentMethod: method,
        iban: '',
      );
    });
  }

  test('factura antigua sin método de pago (null) genera su PDF', () async {
    await generarPdf(ivaRate: 0.21, irpfRate: 0);
  });

  // === Etiquetas del PDF (constantes compartidas con el detalle) ===

  test('las constantes del PDF usan los textos pedidos', () {
    expect(AppStrings.emisor, 'EMISOR');
    expect(AppStrings.clienteHeader, 'CLIENTE');
    expect(AppStrings.ibanHeader, 'IBAN');
    expect(AppStrings.precioUnitario, 'Precio unitario');
    expect(AppStrings.importe, 'Importe');
  });
}
