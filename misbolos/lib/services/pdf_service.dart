import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:path_provider/path_provider.dart';
import '../core/constants/app_strings.dart';
import '../models/invoice.dart';
import '../models/client.dart';
import '../models/app_event.dart';
import '../models/app_settings.dart';
import '../models/financial_summary.dart';
import '../models/gig.dart';
import '../models/pdf_theme.dart';
import '../core/utils/invoice_file_name.dart';
import '../providers/stats_provider.dart';
import '../repositories/app_event_repository.dart';

class _InvoicePagePlan {
  final int pageNumber;
  final int totalPages;
  final List<InvoiceLineItem> items;

  const _InvoicePagePlan({
    required this.pageNumber,
    required this.totalPages,
    required this.items,
  });
}

class PdfService {
  /// Etiqueta del IVA que se imprime en el PDF. Devuelve «IVA (21 %)» para
  /// el tipo real de la factura (21, 10, 0…). Público para los tests: el
  /// texto que llega al PDF luego viaja como índices de glifos y no se puede
  /// buscar en bytes.
  static String taxLabel(double ivaRate) =>
      'IVA (${(ivaRate * 100).round()} %)';

  /// Etiqueta de la retención de IRPF que se imprime en el PDF.
  static String irpfLabel(double irpfRate) =>
      'Retención IRPF (${(irpfRate * 100).toStringAsFixed(0)} %)';

  /// Texto completo de la línea del método de pago, o `null` si no hay que
  /// imprimir ninguna. [PaymentMethod.ninguno] y un valor ausente comparten
  /// significado: no se añade nada al PDF.
  static String? paymentMethodLine(PaymentMethod? method) {
    if (method == null || method == PaymentMethod.ninguno) return null;
    return 'Método de pago: ${method.publicLabel}';
  }

  static const _white = PdfColors.white;
  static const _pageMarginTop = 34.0;
  static const _pageMarginBottom = 28.0;
  static const _pageMarginSide = 42.5;

  static pw.Font? _regularFont;
  static pw.Font? _boldFont;

  static Future<void> _loadFonts() async {
    if (_regularFont == null) {
      final regularData = await rootBundle.load(
        'assets/fonts/Roboto-Regular.ttf',
      );
      _regularFont = pw.Font.ttf(regularData);
    }
    if (_boldFont == null) {
      final boldData = await rootBundle.load('assets/fonts/Roboto-Bold.ttf');
      _boldFont = pw.Font.ttf(boldData);
    }
  }

  Future<File> generateInvoicePdf({
    required Invoice invoice,
    required Client client,
    required AppSettings settings,
  }) async {
    await _loadFonts();

    final pdf = pw.Document();
    final theme = PdfTheme.fromName(settings.pdfTheme);
    final primaryColor = theme.primaryColor;
    final headerBg = theme.headerBg;
    final isRectifying = invoice.isRectifying;
    final hasFiscalData =
        invoice.isFiscallyIssued ||
        (invoice.fiscalHash?.trim().isNotEmpty ?? false);
    final titleText = isRectifying ? 'FACTURA RECTIFICATIVA' : 'FACTURA';
    final dateFormat = DateFormat('dd/MM/yyyy');
    final footerText = (settings.invoiceFooter ?? '').trim();
    final pagePlans = _buildInvoicePagePlans(
      invoice: invoice,
      hasFiscalData: hasFiscalData,
      footerText: footerText,
    );

    pw.ImageProvider? logoImage;
    if (settings.logoPath.isNotEmpty) {
      final logoFile = File(settings.logoPath);
      if (await logoFile.exists()) {
        final bytes = await logoFile.readAsBytes();
        logoImage = pw.MemoryImage(bytes);
      }
    }

    for (final pagePlan in pagePlans) {
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.fromLTRB(
            _pageMarginSide,
            _pageMarginTop,
            _pageMarginSide,
            _pageMarginBottom,
          ),
          theme: pw.ThemeData.withFont(base: _regularFont, bold: _boldFont),
          build: (context) {
            return _buildInvoicePage(
              invoice: invoice,
              client: client,
              settings: settings,
              primaryColor: primaryColor,
              headerBg: headerBg,
              isRectifying: isRectifying,
              hasFiscalData: hasFiscalData,
              titleText: titleText,
              dateFormat: dateFormat,
              logoImage: logoImage,
              items: pagePlan.items,
              pageNumber: pagePlan.pageNumber,
              totalPages: pagePlan.totalPages,
            );
          },
        ),
      );
    }

    final dir = await getApplicationDocumentsDirectory();
    final fileName = buildInvoicePdfFileName(
      invoice: invoice,
      clientName: client.nombre,
    );
    final file = File('${dir.path}/$fileName');
    await file.writeAsBytes(await pdf.save());
    try {
      await AppEventRepository.instance.insert(
        AppEvent(
          entityType: 'invoice',
          entityId: invoice.id,
          eventType: 'invoice_pdf_generated',
          payload: {'numero': invoice.numero, 'path': file.path},
        ),
      );
    } catch (e) {
      debugPrint('[PdfService] Could not record PDF event: $e');
    }
    return file;
  }

  static pw.Widget _buildInvoicePage({
    required Invoice invoice,
    required Client client,
    required AppSettings settings,
    required PdfColor primaryColor,
    required PdfColor headerBg,
    required bool isRectifying,
    required bool hasFiscalData,
    required String titleText,
    required DateFormat dateFormat,
    required pw.ImageProvider? logoImage,
    required List<InvoiceLineItem> items,
    required int pageNumber,
    required int totalPages,
  }) {
    final isContinuationPage = pageNumber > 1;

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        if (isContinuationPage) ...[
          pw.Text(
            'Factura Nº ${invoice.visualNumber} (continuación)',
            style: const pw.TextStyle(
              fontSize: 9,
              color: PdfColors.grey700,
            ),
          ),
          pw.SizedBox(height: 6),
        ] else if (isRectifying) ...[
          pw.Align(
            alignment: pw.Alignment.centerLeft,
            child: logoImage != null
                ? pw.Image(
                    logoImage,
                    height: settings.logoSize,
                    fit: pw.BoxFit.contain,
                  )
                : pw.SizedBox(height: settings.logoSize),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            titleText,
            style: pw.TextStyle(
              fontSize: 36,
              fontWeight: pw.FontWeight.bold,
              color: primaryColor,
            ),
          ),
        ] else
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Expanded(
                child: pw.Align(
                  alignment: pw.Alignment.centerLeft,
                  child: logoImage != null
                      ? pw.Image(
                          logoImage,
                          height: settings.logoSize,
                          fit: pw.BoxFit.contain,
                        )
                      : pw.SizedBox(height: settings.logoSize),
                ),
              ),
              pw.Text(
                titleText,
                style: pw.TextStyle(
                  fontSize: 36,
                  fontWeight: pw.FontWeight.bold,
                  color: primaryColor,
                ),
              ),
            ],
          ),
        pw.SizedBox(height: 3),
        pw.Divider(color: PdfColors.grey400, thickness: 1),
        pw.SizedBox(height: 6),

        if (!isContinuationPage) ...[
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                flex: 2,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      AppStrings.emisor,
                      style: pw.TextStyle(
                        fontSize: 12,
                        fontWeight: pw.FontWeight.bold,
                        color: primaryColor,
                      ),
                    ),
                    pw.SizedBox(height: 6),
                    pw.Text(
                      settings.emisorNombre,
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                    pw.Text(
                      settings.emisorNIF,
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                    if (settings.emisorDireccion.isNotEmpty)
                      pw.Text(
                        settings.emisorDireccion,
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                    pw.Text(
                      [
                        settings.emisorCiudad,
                        if (settings.emisorProvincia.isNotEmpty)
                          settings.emisorProvincia,
                        if (settings.emisorCodigoPostal.isNotEmpty)
                          settings.emisorCodigoPostal,
                      ].where((s) => s.isNotEmpty).join(', '),
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                    if (settings.emisorEmail.isNotEmpty)
                      pw.Text(
                        settings.emisorEmail,
                        style: pw.TextStyle(
                          fontSize: 10,
                          color: PdfColors.blue800,
                        ),
                      ),
                    if (settings.emisorTelefono.isNotEmpty)
                      pw.Text(
                        settings.emisorTelefono,
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                  ],
                ),
              ),
              pw.SizedBox(width: 40),
              pw.Expanded(
                flex: 2,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      AppStrings.clienteHeader,
                      style: pw.TextStyle(
                        fontSize: 12,
                        fontWeight: pw.FontWeight.bold,
                        color: primaryColor,
                      ),
                    ),
                    pw.SizedBox(height: 6),
                    pw.Text(
                      client.nombre,
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                    pw.Text(
                      client.cifNif,
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                    pw.Text(
                      client.direccion,
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                    pw.Text(
                      [
                        client.ciudad,
                        if (client.provincia.isNotEmpty) client.provincia,
                        if (client.codigoPostal.isNotEmpty) client.codigoPostal,
                      ].where((s) => s.isNotEmpty).join(', '),
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                    if (client.email != null && client.email!.isNotEmpty)
                      pw.Text(
                        client.email!,
                        style: pw.TextStyle(
                          fontSize: 10,
                          color: PdfColors.blue800,
                        ),
                      ),
                    if (client.telefono != null && client.telefono!.isNotEmpty)
                      pw.Text(
                        client.telefono!,
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                  ],
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 6),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                flex: 2,
                child: pw.Row(
                  children: [
                    pw.Text(
                      'Fecha:       ',
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                    pw.Text(
                      dateFormat.format(invoice.fecha),
                      style: pw.TextStyle(
                        fontSize: 10,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              pw.SizedBox(width: 40),
              pw.Expanded(
                flex: 2,
                child: pw.Row(
                  children: [
                    pw.Text(
                      isRectifying ? 'N.º rectificativa' : 'N.º de factura',
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                    pw.SizedBox(width: 30),
                    pw.Text(
                      invoice.visualNumber,
                      style: pw.TextStyle(
                        fontSize: 10,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 4),
          if (settings.iban.trim().isNotEmpty)
            pw.Row(
              children: [
                pw.Text(
                  '${AppStrings.ibanHeader}: ',
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.Text(
                  settings.iban,
                  style: pw.TextStyle(
                    fontSize: 10,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ],
            ),
          if (PdfService.paymentMethodLine(invoice.paymentMethod) != null) ...[
            if (settings.iban.trim().isNotEmpty) pw.SizedBox(height: 2),
            pw.Text(
              PdfService.paymentMethodLine(invoice.paymentMethod)!,
              style: const pw.TextStyle(fontSize: 10),
            ),
          ],
          pw.SizedBox(height: 8),
        ],

        _buildInvoiceTable(items, headerBg),
        pw.SizedBox(height: 8),
        if (pageNumber == totalPages) ...[
          pw.SizedBox(height: 8),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Row(
                  mainAxisSize: pw.MainAxisSize.min,
                  children: [
                    pw.SizedBox(
                      width: 180,
                      child: pw.Text(
                        'Subtotal',
                        textAlign: pw.TextAlign.right,
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                    ),
                    pw.SizedBox(width: 20),
                    pw.SizedBox(
                      width: 80,
                      child: pw.Text(
                        _formatCurrency(invoice.subtotal),
                        textAlign: pw.TextAlign.right,
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                    ),
                  ],
                ),
                pw.SizedBox(height: 4),
                pw.Row(
                  mainAxisSize: pw.MainAxisSize.min,
                  children: [
                    pw.SizedBox(
                      width: 180,
                      child: pw.Text(
                        PdfService.taxLabel(invoice.ivaRate),
                        textAlign: pw.TextAlign.right,
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                    ),
                    pw.SizedBox(width: 20),
                    pw.SizedBox(
                      width: 80,
                      child: pw.Text(
                        _formatCurrency(invoice.ivaAmount),
                        textAlign: pw.TextAlign.right,
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                    ),
                  ],
                ),
                if (invoice.irpfRate > 0) ...[
                  pw.SizedBox(height: 4),
                  pw.Row(
                    mainAxisSize: pw.MainAxisSize.min,
                    children: [
                      pw.SizedBox(
                        width: 180,
                        child: pw.Text(
                          PdfService.irpfLabel(invoice.irpfRate),
                          textAlign: pw.TextAlign.right,
                          style: const pw.TextStyle(fontSize: 10),
                        ),
                      ),
                      pw.SizedBox(width: 20),
                      pw.SizedBox(
                        width: 80,
                        child: pw.Text(
                          '-${_formatCurrency(invoice.irpfAmount)}',
                          textAlign: pw.TextAlign.right,
                          style: const pw.TextStyle(fontSize: 10),
                        ),
                      ),
                    ],
                  ),
                ],
                pw.SizedBox(height: 8),
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: pw.BoxDecoration(
                    color: headerBg,
                    borderRadius: pw.BorderRadius.circular(4),
                  ),
                  child: pw.Row(
                    mainAxisSize: pw.MainAxisSize.min,
                    children: [
                      pw.SizedBox(
                        width: 100,
                        child: pw.Text(
                          'TOTAL',
                          textAlign: pw.TextAlign.center,
                          style: pw.TextStyle(
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold,
                            color: _white,
                          ),
                        ),
                      ),
                      pw.SizedBox(width: 20),
                      pw.SizedBox(
                        width: 80,
                        child: pw.Text(
                          _formatCurrency(invoice.total),
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                            fontSize: 14,
                            fontWeight: pw.FontWeight.bold,
                            color: _white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (hasFiscalData) ...[
            pw.SizedBox(height: 8),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.all(14),
              decoration: pw.BoxDecoration(
                color: PdfColors.grey100,
                borderRadius: pw.BorderRadius.circular(10),
                border: pw.Border.all(color: PdfColors.grey300, width: 0.8),
              ),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'INFORMACIÓN FISCAL',
                          style: pw.TextStyle(
                            fontSize: 11,
                            fontWeight: pw.FontWeight.bold,
                            color: primaryColor,
                          ),
                        ),
                        pw.SizedBox(height: 6),
                        pw.Text(
                          'Factura registrada con control fiscal activo',
                          style: const pw.TextStyle(fontSize: 9),
                        ),
                        pw.SizedBox(height: 8),
                        pw.Text(
                          'Hash fiscal:',
                          style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                            color: primaryColor,
                          ),
                        ),
                        pw.Text(
                          invoice.fiscalHash == null
                              ? '-'
                              : invoice.fiscalHash!.substring(
                                  0,
                                  invoice.fiscalHash!.length < 12
                                      ? invoice.fiscalHash!.length
                                      : 12,
                                ),
                          style: const pw.TextStyle(fontSize: 8),
                        ),
                        if (invoice.isFiscallyIssued) ...[
                          pw.SizedBox(height: 8),
                          pw.Text(
                            'Factura emitida con registro fiscal interno.',
                            style: pw.TextStyle(
                              fontSize: 9,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.orange800,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  pw.SizedBox(width: 16),
                  pw.Container(
                    padding: const pw.EdgeInsets.all(8),
                    decoration: pw.BoxDecoration(
                      color: _white,
                      borderRadius: pw.BorderRadius.circular(8),
                      border: pw.Border.all(
                        color: PdfColors.grey300,
                        width: 0.8,
                      ),
                    ),
                    child: pw.Column(
                      children: [
                        pw.Text(
                          'QR fiscal',
                          style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                            color: primaryColor,
                          ),
                        ),
                        pw.SizedBox(height: 6),
                        pw.BarcodeWidget(
                          barcode: pw.Barcode.qrCode(),
                          data: _buildFiscalQrData(invoice),
                          width: 78,
                          height: 78,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          if ((settings.invoiceFooter ?? '').trim().isNotEmpty) ...[
            pw.SizedBox(height: 10),
            pw.Center(
              child: pw.Text(
                settings.invoiceFooter!.trim(),
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  fontSize: 8,
                  fontStyle: pw.FontStyle.italic,
                  color: PdfColors.grey700,
                ),
              ),
            ),
          ],
        ],
        pw.SizedBox(height: 8),
        pw.Divider(color: PdfColors.grey400, thickness: 0.5),
        pw.SizedBox(height: 6),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              settings.emisorNombre.isNotEmpty
                  ? settings.emisorNombre
                  : 'Mis Bolos',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
            ),
            pw.Text(
              'Página $pageNumber de $totalPages',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
            ),
          ],
        ),
      ],
    );
  }

  static List<_InvoicePagePlan> _buildInvoicePagePlans({
    required Invoice invoice,
    required bool hasFiscalData,
    String footerText = '',
  }) {
    final items = invoice.items;
    if (items.isEmpty) {
      return [
        _InvoicePagePlan(pageNumber: 1, totalPages: 1, items: const []),
      ];
    }

    // El pie va al final de la última página. Si tiene texto, reservamos
    // algo de alto por línea para no partir una factura corta por su culpa.
    final double footerHeight = footerText.isEmpty
        ? 0
        : 16 + (footerText.split('\n').length * 11.0);

    final plans = <_InvoicePagePlan>[];
    int index = 0;
    int pageNumber = 0;
    while (index < items.length) {
      pageNumber += 1;
      final pageItems = <InvoiceLineItem>[];
      double usedHeight = pageNumber == 1 ? 170.0 : 70.0;
      const maxContentHeight = 720.0;
      final double extraHeight = 70.0 + footerHeight;

      while (index < items.length) {
        final item = items[index];
        final projectedHeight =
            usedHeight +
            _estimateInvoiceRowHeight(item.descripcion) +
            24.0 +
            extraHeight;

        if (pageItems.isNotEmpty && projectedHeight > maxContentHeight) {
          break;
        }

        pageItems.add(item);
        usedHeight += _estimateInvoiceRowHeight(item.descripcion) + 24.0;
        index += 1;
      }

      plans.add(
        _InvoicePagePlan(
          pageNumber: pageNumber,
          totalPages: 0,
          items: pageItems,
        ),
      );
    }

    final totalPages = plans.length;
    return [
      for (final plan in plans)
        _InvoicePagePlan(
          pageNumber: plan.pageNumber,
          totalPages: totalPages,
          items: plan.items,
        ),
    ];
  }

  static double _estimateInvoiceRowHeight(String description) {
    final lineCount = (description.length / 70).ceil();
    return 18.0 + (lineCount - 1) * 8.0;
  }

  static pw.Widget _buildInvoiceTable(
    List<InvoiceLineItem> items,
    PdfColor headerBg,
  ) {
    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
      columnWidths: {
        0: const pw.FlexColumnWidth(1),
        1: const pw.FlexColumnWidth(3),
        2: const pw.FlexColumnWidth(2),
        3: const pw.FlexColumnWidth(2),
      },
      children: [
        // Header
        pw.TableRow(
          decoration: pw.BoxDecoration(color: headerBg),
          children: [
            _headerCell(AppStrings.cantidad),
            _headerCell(AppStrings.descripcion),
            _headerCell(AppStrings.precioUnitario),
            _headerCell(AppStrings.importe),
          ],
        ),
        // Data rows only (no empty rows)
        for (int i = 0; i < items.length; i++)
          pw.TableRow(
            children: [
              _dataCell('${items[i].cantidad}', pw.TextAlign.center),
              _dataCell(items[i].descripcion, pw.TextAlign.left),
              _dataCell(
                _formatCurrency(items[i].precioUnitario),
                pw.TextAlign.right,
              ),
              _dataCell(
                _formatCurrency(items[i].totalLinea),
                pw.TextAlign.right,
              ),
            ],
          ),
      ],
    );
  }

  static pw.Widget _headerCell(String text) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      child: pw.Text(
        text,
        style: pw.TextStyle(
          fontSize: 9,
          fontWeight: pw.FontWeight.bold,
          color: _white,
        ),
        textAlign: pw.TextAlign.center,
      ),
    );
  }

  static pw.Widget _dataCell(String text, pw.TextAlign align) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: pw.Text(
        text,
        style: const pw.TextStyle(fontSize: 9, lineSpacing: 0.8),
        textAlign: align,
        softWrap: true,
      ),
    );
  }

  static String _formatCurrency(double amount) {
    return NumberFormat.currency(
      locale: 'es_ES',
      symbol: '€',
      decimalDigits: 2,
    ).format(amount);
  }

  static String _buildFiscalQrData(Invoice invoice) {
    final payload = <String, dynamic>{
      'app': 'MisBolos',
      'tipo_qr': 'factura_fiscal',
      'numero_factura': invoice.visualNumber,
      'tipo_factura': invoice.isRectifying ? 'rectificativa' : 'normal',
      'fecha_factura': DateFormat('yyyy-MM-dd').format(invoice.fecha),
      'total': invoice.total,
      'hash_fiscal': invoice.fiscalHash,
      if (invoice.originalInvoiceNumber?.trim().isNotEmpty ?? false)
        'factura_rectificada': invoice.originalInvoiceNumber,
    };
    return jsonEncode(payload);
  }

  // ================== RESUMEN FINANCIERO ==================

  Future<File> generateSummaryPdf({
    required FinancialPeriodSummary summary,
    FinancialSummary? fiscalSummary,
  }) async {
    await _loadFonts();

    final pdf = pw.Document();
    const primary = PdfColor.fromInt(0xFF1B2A4A);
    const success = PdfColor.fromInt(0xFF1B8A56);
    const warning = PdfColor.fromInt(0xFFB7680A);
    const purple = PdfColor.fromInt(0xFF5B2C8D);
    const grey = PdfColors.grey600;
    const headerBg = PdfColor.fromInt(0xFF1B2A4A);
    const rowAlt = PdfColor.fromInt(0xFFF5F6FA);
    final dateFormat = DateFormat('dd/MM/yyyy');

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(40),
        theme: pw.ThemeData.withFont(base: _regularFont, bold: _boldFont),
        header: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'RESUMEN FINANCIERO',
                  style: pw.TextStyle(
                    fontSize: 20,
                    fontWeight: pw.FontWeight.bold,
                    color: primary,
                  ),
                ),
                pw.Text(
                  summary.period.label,
                  style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                    color: primary,
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              'Generado el ${dateFormat.format(DateTime.now())}',
              style: const pw.TextStyle(fontSize: 9, color: grey),
            ),
            pw.Divider(color: primary, thickness: 2),
            pw.SizedBox(height: 8),
          ],
        ),
        build: (context) {
          final widgets = <pw.Widget>[];

          // === RESUMEN GENERAL ===
          widgets.add(_sectionTitle('Resumen General', primary));
          widgets.add(pw.SizedBox(height: 8));

          widgets.add(
            pw.Container(
              padding: const pw.EdgeInsets.all(14),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.grey300),
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Column(
                children: [
                  _summaryRow('Bolos', '${summary.numBolos}'),
                  _summaryRow(
                    'Facturas cobradas',
                    '${summary.numFacturasPagadas}',
                  ),
                  _summaryRow(
                    'Facturas pendientes',
                    '${summary.pendienteCount}',
                  ),
                  pw.Divider(color: PdfColors.grey300),
                  _summaryRow(
                    'Cobrado (facturas)',
                    _formatCurrency(summary.cobradoFacturas),
                    color: success,
                  ),
                  if (summary.cobradoHistorico > 0)
                    _summaryRow(
                      'Cobrado (histórico)',
                      _formatCurrency(summary.cobradoHistorico),
                      color: success,
                    ),
                  _summaryRow(
                    'Pendiente',
                    _formatCurrency(summary.pendiente),
                    color: warning,
                  ),
                  _summaryRow(
                    'Cobrado privado',
                    _formatCurrency(summary.cobradoEnB),
                    color: purple,
                  ),
                  if (summary.pendienteEnB > 0)
                    _summaryRow(
                      'Pendiente privado',
                      _formatCurrency(summary.pendienteEnB),
                      color: purple,
                    ),
                  if (summary.previstoEnB > 0)
                    _summaryRow(
                      'Previsto privado',
                      _formatCurrency(summary.previstoEnB),
                      color: purple,
                    ),
                  if (summary.previsto > 0)
                    _summaryRow(
                      'Previsto',
                      _formatCurrency(summary.previsto),
                      color: primary,
                    ),
                  pw.Divider(color: PdfColors.grey300),
                  _summaryRow(
                    'Acumulado',
                    _formatCurrency(summary.acumuladoTotal),
                    color: success,
                    bold: true,
                  ),
                  _summaryRow(
                    'Total previsto',
                    _formatCurrency(summary.totalPrevistoGlobal),
                    color: primary,
                    bold: true,
                  ),
                ],
              ),
            ),
          );

          widgets.add(pw.SizedBox(height: 16));

          // === RESUMEN FISCAL ===
          if (fiscalSummary != null) {
            widgets.add(
              _sectionTitle('Estimación de impuestos acumulados', primary),
            );
            widgets.add(pw.SizedBox(height: 8));
            widgets.add(
              pw.Container(
                padding: const pw.EdgeInsets.all(14),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey300),
                  borderRadius: pw.BorderRadius.circular(6),
                ),
                child: pw.Column(
                  children: [
                    _summaryRow(
                      'IVA repercutido bruto',
                      _formatCurrency(fiscalSummary.ivaRepercutidoBruto),
                      color: warning,
                      bold: true,
                    ),
                    pw.Divider(color: PdfColors.grey300),
                    _summaryRow(
                      'IRPF retenido en facturas',
                      _formatCurrency(fiscalSummary.irpfRetenido),
                      color: grey,
                    ),
                    _summaryRow(
                      'IRPF a ingresar este periodo',
                      _formatCurrency(fiscalSummary.irpfAIngresar),
                      color: primary,
                      bold: true,
                    ),
                    if (fiscalSummary.retencionSuperaIrpf)
                      pw.Text(
                        'Los clientes han retenido más IRPF del que '
                        'corresponde en este periodo',
                        style: pw.TextStyle(fontSize: 8, color: grey),
                      ),
                    _summaryRow(
                      'Total IRPF (retenido + a ingresar)',
                      _formatCurrency(fiscalSummary.irpfTotal),
                      color: primary,
                      bold: true,
                    ),
                  ],
                ),
              ),
            );
            widgets.add(pw.SizedBox(height: 6));
            widgets.add(
              pw.Text(
                'Estimación orientativa de lo que podrías llegar a pagar como '
                'máximo. No descontamos gastos ni inversiones para que no haya '
                'sorpresas al cierre del trimestre. Tu gestoría hará el cálculo '
                'real con las deducciones correspondientes.',
                style: pw.TextStyle(fontSize: 9, color: grey),
              ),
            );
            widgets.add(pw.SizedBox(height: 16));
          }

          // === IVA TRIMESTRAL ===
          if (summary.ivaQuarters.isNotEmpty) {
            widgets.add(_sectionTitle('IVA Trimestral', primary));
            widgets.add(pw.SizedBox(height: 8));

            for (final q in summary.ivaQuarters) {
              widgets.add(
                pw.Container(
                  margin: const pw.EdgeInsets.only(bottom: 8),
                  padding: const pw.EdgeInsets.all(12),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColors.grey300),
                    borderRadius: pw.BorderRadius.circular(6),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Text(
                            'T${q.quarter} ${q.year}',
                            style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold,
                              fontSize: 13,
                              color: primary,
                            ),
                          ),
                          pw.Text(
                            'IVA: ${_formatCurrency(q.ivaTotal)}',
                            style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                      pw.SizedBox(height: 4),
                      pw.Text(
                        'Declaración: ${dateFormat.format(q.declarationDate)}',
                        style: const pw.TextStyle(fontSize: 9, color: grey),
                      ),
                      if (q.invoices.isNotEmpty) ...[
                        pw.SizedBox(height: 8),
                        pw.Table(
                          border: pw.TableBorder.all(
                            color: PdfColors.grey300,
                            width: 0.5,
                          ),
                          columnWidths: {
                            0: const pw.FlexColumnWidth(2),
                            1: const pw.FlexColumnWidth(3),
                            2: const pw.FlexColumnWidth(2),
                            3: const pw.FlexColumnWidth(2),
                            4: const pw.FlexColumnWidth(2),
                          },
                          children: [
                            pw.TableRow(
                              decoration: const pw.BoxDecoration(
                                color: headerBg,
                              ),
                              children: [
                                _headerCell('Número'),
                                _headerCell('Cliente'),
                                _headerCell('Fecha'),
                                _headerCell('Base'),
                                _headerCell('IVA'),
                              ],
                            ),
                            for (int i = 0; i < q.invoices.length; i++)
                              pw.TableRow(
                                decoration: pw.BoxDecoration(
                                  color: i % 2 == 1 ? rowAlt : _white,
                                ),
                                children: [
                                  _dataCell(
                                    q.invoices[i].displayNumber,
                                    pw.TextAlign.center,
                                  ),
                                  _dataCell(
                                    q.invoices[i].clientName,
                                    pw.TextAlign.left,
                                  ),
                                  _dataCell(
                                    dateFormat.format(q.invoices[i].fecha),
                                    pw.TextAlign.center,
                                  ),
                                  _dataCell(
                                    _formatCurrency(q.invoices[i].base),
                                    pw.TextAlign.right,
                                  ),
                                  _dataCell(
                                    _formatCurrency(q.invoices[i].iva),
                                    pw.TextAlign.right,
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }

            widgets.add(pw.SizedBox(height: 16));
          }

          // === DESGLOSE POR PERÍODOS ===
          if (summary.subPeriods.isNotEmpty) {
            widgets.add(_sectionTitle('Desglose por Períodos', primary));
            widgets.add(pw.SizedBox(height: 8));

            widgets.add(
              pw.Table(
                border: pw.TableBorder.all(
                  color: PdfColors.grey300,
                  width: 0.5,
                ),
                columnWidths: {
                  0: const pw.FlexColumnWidth(2),
                  1: const pw.FlexColumnWidth(1),
                  2: const pw.FlexColumnWidth(2),
                  3: const pw.FlexColumnWidth(2),
                  4: const pw.FlexColumnWidth(2),
                  5: const pw.FlexColumnWidth(2),
                },
                children: [
                  pw.TableRow(
                    decoration: const pw.BoxDecoration(color: headerBg),
                    children: [
                      _headerCell('Período'),
                      _headerCell('Bolos'),
                      _headerCell('Cobrado'),
                      _headerCell('Pendiente'),
                      _headerCell('Privado'),
                      _headerCell('T. Previsto'),
                    ],
                  ),
                  for (int i = 0; i < summary.subPeriods.length; i++)
                    pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i % 2 == 1 ? rowAlt : _white,
                      ),
                      children: [
                        _dataCell(
                          summary.subPeriods[i].label,
                          pw.TextAlign.center,
                        ),
                        _dataCell(
                          '${summary.subPeriods[i].numBolos}',
                          pw.TextAlign.center,
                        ),
                        _dataCell(
                          _formatCurrency(summary.subPeriods[i].cobradoOficial),
                          pw.TextAlign.right,
                        ),
                        _dataCell(
                          _formatCurrency(summary.subPeriods[i].pendiente),
                          pw.TextAlign.right,
                        ),
                        _dataCell(
                          _formatCurrency(summary.subPeriods[i].cobradoEnB),
                          pw.TextAlign.right,
                        ),
                        _dataCell(
                          _formatCurrency(
                            summary.subPeriods[i].totalPrevistoGlobal,
                          ),
                          pw.TextAlign.right,
                        ),
                      ],
                    ),
                ],
              ),
            );

            widgets.add(pw.SizedBox(height: 16));
          }

          // === DETALLE DE BOLOS ===
          final allGigs = summary.subPeriods.expand((sp) => sp.gigs).toList();
          if (allGigs.isNotEmpty) {
            widgets.add(_sectionTitle('Detalle de Bolos', primary));
            widgets.add(pw.SizedBox(height: 8));

            widgets.add(
              pw.Table(
                border: pw.TableBorder.all(
                  color: PdfColors.grey300,
                  width: 0.5,
                ),
                columnWidths: {
                  0: const pw.FlexColumnWidth(2),
                  1: const pw.FlexColumnWidth(3),
                  2: const pw.FlexColumnWidth(2),
                  3: const pw.FlexColumnWidth(2),
                },
                children: [
                  pw.TableRow(
                    decoration: const pw.BoxDecoration(color: headerBg),
                    children: [
                      _headerCell('Fecha'),
                      _headerCell('Cliente'),
                      _headerCell('Importe'),
                      _headerCell('Estado'),
                    ],
                  ),
                  for (int i = 0; i < allGigs.length; i++)
                    pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i % 2 == 1 ? rowAlt : _white,
                      ),
                      children: [
                        _dataCell(
                          dateFormat.format(allGigs[i].fecha),
                          pw.TextAlign.center,
                        ),
                        _dataCell(allGigs[i].clientName, pw.TextAlign.left),
                        _dataCell(
                          _formatCurrency(allGigs[i].importe),
                          pw.TextAlign.right,
                        ),
                        _dataCell(allGigs[i].status.label, pw.TextAlign.center),
                      ],
                    ),
                ],
              ),
            );
          }

          return widgets;
        },
      ),
    );

    final dir = await getTemporaryDirectory();
    final safeName = summary.period.label
        .replaceAll(' ', '_')
        .replaceAll('/', '-');
    final file = File('${dir.path}/resumen_$safeName.pdf');
    await file.writeAsBytes(await pdf.save());
    return file;
  }

  static pw.Widget _sectionTitle(String text, PdfColor color) {
    return pw.Text(
      text,
      style: pw.TextStyle(
        fontSize: 14,
        fontWeight: pw.FontWeight.bold,
        color: color,
      ),
    );
  }

  static pw.Widget _summaryRow(
    String label,
    String value, {
    PdfColor? color,
    bool bold = false,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 3),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            label,
            style: pw.TextStyle(
              fontSize: 10,
              fontWeight: bold ? pw.FontWeight.bold : null,
            ),
          ),
          pw.Text(
            value,
            style: pw.TextStyle(
              fontSize: 10,
              fontWeight: bold ? pw.FontWeight.bold : null,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
