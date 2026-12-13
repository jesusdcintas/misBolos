import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/date_formatter.dart';
import '../../models/client.dart';
import '../../models/invoice.dart';
import '../../models/invoice_email_log.dart';
import '../../models/gig.dart';
import '../../providers/invoice_provider.dart';
import '../../models/invoice_counter.dart';
import 'invoices_list_screen.dart';
import '../../providers/invoice_email_log_provider.dart';
import '../../providers/client_provider.dart';
import '../../providers/gig_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/tutorial_provider.dart';
import '../../services/pdf_service.dart';
import '../../services/notification_service.dart';
import '../../services/google_auth_service.dart';
import '../../services/google_calendar_service.dart';
import '../../widgets/common/acciones_factura.dart';
import '../../core/services/estado_tutorial.dart';
import '../../widgets/tutorial/lanzador_tour.dart';
import '../../widgets/tutorial/tour.dart';
import '../../widgets/common/serpentina_celebration.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme_colors.dart';
import '../../core/services/hapticos.dart';

class InvoiceDetailScreen extends ConsumerStatefulWidget {
  final String invoiceId;
  const InvoiceDetailScreen({super.key, required this.invoiceId});

  @override
  ConsumerState<InvoiceDetailScreen> createState() =>
      _InvoiceDetailScreenState();
}

class _InvoiceDetailScreenState extends ConsumerState<InvoiceDetailScreen> {
  static const _pageAnimDuration = Duration(milliseconds: 250);

  // Claves del tour por instancia, y solo en la factura que se está viendo:
  // el PageView monta varias páginas a la vez, y una GlobalKey global repetida
  // en dos de ellas reventaba.
  final GlobalKey _claveGuiaCompartir = GlobalKey();
  final GlobalKey _claveGuiaFacturada = GlobalKey();
  final GlobalKey _claveGuiaCobrada = GlobalKey();

  List<PasoTour> _pasosGuiaCompartir() => [
    PasoTour(
      clave: _claveGuiaCompartir,
      texto:
          'Comparte el PDF por WhatsApp, por AirDrop o como prefieras. '
          'Justo debajo lo tienes también por correo.',
    ),
  ];

  List<PasoTour> _pasosGuiaFacturada() => [
    PasoTour(
      clave: _claveGuiaFacturada,
      texto:
          'Marca la factura como facturada cuando se la hayas mandado al '
          'cliente. Así sabes lo que te deben.',
    ),
  ];

  List<PasoTour> _pasosGuiaCobrada() => [
    PasoTour(
      clave: _claveGuiaCobrada,
      texto:
          'Cuando te paguen, márcala como cobrada. En la lista también '
          'puedes deslizarla a la derecha.',
    ),
  ];

  PageController? _pageController;
  bool _controllerReady = false;
  int _currentIndex = 0;

  @override
  void dispose() {
    _pageController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final allInvoices =
        ref.watch(invoicesProvider).valueOrNull ?? const <Invoice>[];
    final invoices = [...allInvoices]
      ..sort((a, b) {
        final byNumber = b.numero.compareTo(a.numero);
        if (byNumber != 0) return byNumber;
        return b.fecha.compareTo(a.fecha);
      });

    if (invoices.isEmpty) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Factura no encontrada')),
      );
    }

    final currentIndex = invoices.indexWhere(
      (inv) => inv.id == widget.invoiceId,
    );
    if (currentIndex < 0) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Factura no encontrada')),
      );
    }
    final currentInvoice = invoices[currentIndex];
    final currentInvoiceId = currentInvoice.id;

    if (!_controllerReady) {
      _controllerReady = true;
      _currentIndex = currentIndex;
      _pageController = PageController(initialPage: currentIndex);
    } else if (((_pageController?.hasClients ?? false)
            ? _pageController?.page?.round()
            : _currentIndex) !=
        currentIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !(_pageController?.hasClients ?? false)) return;
        _pageController?.jumpToPage(currentIndex);
      });
      _currentIndex = currentIndex;
    }

    Future<void> goPrevious() async {
      if (_currentIndex <= 0) return;
      await _pageController!.previousPage(
        duration: _pageAnimDuration,
        curve: Curves.easeOutCubic,
      );
    }

    Future<void> goNext() async {
      if (_currentIndex >= invoices.length - 1) return;
      await _pageController!.nextPage(
        duration: _pageAnimDuration,
        curve: Curves.easeOutCubic,
      );
    }

    // Esta pantalla sabe enseñar tres tours de la guía, según cuál se haya
    // pedido: compartir, marcar como facturada o marcar como cobrada.
    return TourPorEncargo.varios(
      tours: {
        Tour.facturaCompartir: _pasosGuiaCompartir,
        Tour.facturaEmitir: _pasosGuiaFacturada,
        Tour.facturaCobrar: _pasosGuiaCobrada,
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'Volver',
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/finanzas');
              }
            },
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(currentInvoice.visualNumber),
              Text(
                'Factura ${currentIndex + 1} de ${invoices.length}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Factura anterior',
              onPressed: currentIndex == 0 ? null : goPrevious,
              icon: const Icon(Icons.arrow_back_ios_new),
            ),
            IconButton(
              tooltip: 'Factura siguiente',
              onPressed: currentIndex == invoices.length - 1 ? null : goNext,
              icon: const Icon(Icons.arrow_forward_ios),
            ),
          ],
        ),
        body: PageView.builder(
          controller: _pageController,
          itemCount: invoices.length,
          physics: const BouncingScrollPhysics(),
          onPageChanged: (index) {
            setState(() => _currentIndex = index);
            final targetId = invoices[index].id;
            if (targetId != currentInvoiceId) {
              context.replace('/invoice/$targetId');
            }
          },
          itemBuilder: (context, index) {
            final activa = index == _currentIndex;
            return _InvoiceDetailContent(
              invoiceId: invoices[index].id,
              invoice: invoices[index],
              claveCompartir: activa ? _claveGuiaCompartir : null,
              claveFacturada: activa ? _claveGuiaFacturada : null,
              claveCobrada: activa ? _claveGuiaCobrada : null,
            );
          },
        ),
      ),
    );
  }
}

class _InvoiceDetailContent extends ConsumerWidget {
  final String invoiceId;
  final Invoice invoice;

  /// Solo las trae la página que se está viendo, para que la misma clave no
  /// quede montada en dos páginas del PageView a la vez.
  final GlobalKey? claveCompartir;
  final GlobalKey? claveFacturada;
  final GlobalKey? claveCobrada;

  const _InvoiceDetailContent({
    required this.invoiceId,
    required this.invoice,
    this.claveCompartir,
    this.claveFacturada,
    this.claveCobrada,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clientAsync = ref.watch(clientByIdProvider(invoice.clientId));
    final settingsAsync = ref.watch(settingsProvider);
    final emailSendState = ref.watch(invoiceEmailSendProvider);
    final emailLogsAsync = ref.watch(invoiceEmailLogsProvider(invoice.id));
    final relatedRectificatives =
        ref
            .watch(invoicesProvider)
            .valueOrNull
            ?.where(
              (candidate) =>
                  candidate.rectifiesInvoiceId == invoice.id &&
                  candidate.deletedAt == null,
            )
            .toList(growable: false) ??
        const <Invoice>[];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Preview card
        Card(
          // Sin el margen horizontal del tema, para alinearse con los
          // botones de ancho completo de más abajo.
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      invoice.displayName.toUpperCase(),
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: context.colors.accentSoft,
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (invoice.isRectifying)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: context.colors.accentSoftBg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'RECTIFICATIVA',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: context.colors.accentSoft,
                              ),
                            ),
                          ),
                        const SizedBox(height: 4),
                        Text(
                          invoice.visualNumber,
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                if (invoice.isRectifying) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: context.colors.warningBg,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Factura rectificativa',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                            color: context.colors.warning,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Factura rectificada: ${invoice.originalInvoiceNumber ?? '-'}',
                        ),
                        if (invoice.originalInvoiceDate != null)
                          Text(
                            'Fecha factura original: ${DateFormatter.display(invoice.originalInvoiceDate!)}',
                          ),
                        Text(
                          'Motivo: ${invoice.rectificationReasonType?.label ?? 'Sin motivo'}',
                        ),
                        Text(
                          'Tipo de rectificación: ${invoice.rectificationType == RectificationType.difference ? 'Diferencias' : 'Sustitución'}',
                        ),
                        if ((invoice.rectificationReasonDescription ?? '')
                            .trim()
                            .isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(invoice.rectificationReasonDescription!.trim()),
                        ],
                      ],
                    ),
                  ),
                ],
                const Divider(),
                const SizedBox(height: 8),

                // Emisor / Cliente
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            AppStrings.emisor,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: context.colors.accentSoft,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 4),
                          settingsAsync.when(
                            data: (s) => Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.emisorNombre,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                if (s.emisorNIF.isNotEmpty)
                                  Text(
                                    s.emisorNIF,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                if (s.emisorDireccion.isNotEmpty)
                                  Text(
                                    s.emisorDireccion,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                if (s.emisorCiudad.isNotEmpty ||
                                    s.emisorProvincia.isNotEmpty ||
                                    s.emisorCodigoPostal.isNotEmpty)
                                  Text(
                                    [
                                      s.emisorCiudad,
                                      if (s.emisorProvincia.isNotEmpty)
                                        s.emisorProvincia,
                                      if (s.emisorCodigoPostal.isNotEmpty)
                                        s.emisorCodigoPostal,
                                    ].where((str) => str.isNotEmpty).join(', '),
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                if (s.emisorEmail.isNotEmpty)
                                  Text(
                                    s.emisorEmail,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Colors.blue,
                                    ),
                                  ),
                                if (s.emisorTelefono.isNotEmpty)
                                  Text(
                                    s.emisorTelefono,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                              ],
                            ),
                            loading: () => const SizedBox(),
                            error: (_, __) => const SizedBox(),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            AppStrings.clienteHeader,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: context.colors.accentSoft,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 4),
                          clientAsync.when(
                            data: (c) => Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  c?.nombre ?? '',
                                  style: const TextStyle(fontSize: 12),
                                ),
                                if (c?.cifNif.isNotEmpty == true)
                                  Text(
                                    c!.cifNif,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                if (c?.direccion.isNotEmpty == true)
                                  Text(
                                    c!.direccion,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                if (c?.ciudad.isNotEmpty == true ||
                                    c?.codigoPostal.isNotEmpty == true ||
                                    c?.provincia.isNotEmpty == true)
                                  Text(
                                    [
                                      c?.ciudad ?? '',
                                      if (c?.provincia.isNotEmpty == true)
                                        c!.provincia,
                                      if (c?.codigoPostal.isNotEmpty == true)
                                        c!.codigoPostal,
                                    ].where((s) => s.isNotEmpty).join(', '),
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                if (c?.email != null && c!.email!.isNotEmpty)
                                  Text(
                                    c.email!,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Colors.blue,
                                    ),
                                  ),
                                if (c?.telefono != null &&
                                    c!.telefono!.isNotEmpty)
                                  Text(
                                    c.telefono!,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                if (c?.whatsappPhone != null &&
                                    c!.whatsappPhone!.isNotEmpty)
                                  Text(
                                    'WhatsApp: ${c.whatsappPhone!}',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                              ],
                            ),
                            loading: () => const SizedBox(),
                            error: (_, __) => const SizedBox(),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                Text(
                  'Fecha: ${DateFormatter.display(invoice.fecha)}',
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 16),

                // Items table
                Table(
                  border: TableBorder.all(color: context.colors.border),
                  columnWidths: const {
                    0: FlexColumnWidth(1),
                    1: FlexColumnWidth(3),
                    2: FlexColumnWidth(2),
                    3: FlexColumnWidth(2),
                  },
                  children: [
                    TableRow(
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      children: [
                        _tableHeader(context, AppStrings.cantidad),
                        _tableHeader(context, AppStrings.descripcion),
                        _tableHeader(context, AppStrings.precioUnitario),
                        _tableHeader(context, AppStrings.importe),
                      ],
                    ),
                    for (final item in invoice.items)
                      TableRow(
                        children: [
                          _tableCell('${item.cantidad}', TextAlign.center),
                          _tableCell(item.descripcion, TextAlign.left),
                          _tableCell(
                            CurrencyFormatter.format(item.precioUnitario),
                            TextAlign.right,
                          ),
                          _tableCell(
                            CurrencyFormatter.format(item.totalLinea),
                            TextAlign.right,
                          ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 16),

                // Totals
                Align(
                  alignment: Alignment.centerRight,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        'Subtotal: ${CurrencyFormatter.format(invoice.subtotal)}',
                        style: const TextStyle(fontSize: 13),
                      ),
                      Text(
                        'IVA (${(invoice.ivaRate * 100).toStringAsFixed(0)} %): ${CurrencyFormatter.format(invoice.ivaAmount)}',
                        style: const TextStyle(fontSize: 13),
                      ),
                      if (invoice.irpfRate > 0)
                        Text(
                          'Retención IRPF (${(invoice.irpfRate * 100).toStringAsFixed(0)} %): -${CurrencyFormatter.format(invoice.irpfAmount)}',
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.accentRed,
                          ),
                        ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primary,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'TOTAL: ${CurrencyFormatter.format(invoice.total)}',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (invoice.paymentMethod != null &&
                    invoice.paymentMethod != PaymentMethod.ninguno) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Método de pago: ${invoice.paymentMethod!.publicLabel}',
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              ],
            ),
          ),
        ),

        const SizedBox(height: 16),

        if (relatedRectificatives.isNotEmpty) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Rectificativas asociadas',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  const SizedBox(height: 8),
                  for (final rectifying in relatedRectificatives) ...[
                    InkWell(
                      onTap: () => context.push('/invoice/${rectifying.id}'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: context.colors.accentSoftBg,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'RECTIFICATIVA',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: context.colors.accentSoft,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '${rectifying.visualNumber} · ${rectifying.rectificationReasonType?.label ?? 'Sin motivo'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],

        // Estado
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            decoration: BoxDecoration(
              color: _statusBgColor(context),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              invoice.status.label,
              style: TextStyle(
                color: _statusTextColor(context),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        if (invoice.isRectifying) ...[
          const SizedBox(height: 8),
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: context.colors.accentSoftBg,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                'Rectificativa',
                style: TextStyle(
                  color: context.colors.accentSoft,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
        if (invoice.isFiscallyIssued ||
            (invoice.fiscalHash?.isNotEmpty ?? false)) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.colors.accentSoftBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              'Estado fiscal: ${invoice.fiscalStateLabel} · Hash: ${invoice.fiscalHash == null ? '-' : invoice.fiscalHash!.substring(0, invoice.fiscalHash!.length < 12 ? invoice.fiscalHash!.length : 12)}',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
        const SizedBox(height: 16),

        if (invoice.isFiscallyLocked) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.colors.warningBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: context.colors.warning),
            ),
            child: Text(
              'Factura bloqueada por modo fiscal estricto',
              style: TextStyle(
                color: context.colors.warning,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],

        // Cambiar estado
        if (invoice.status == InvoiceStatus.borrador)
          SizedBox(
            key: claveFacturada,
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => _markAs(context, ref, InvoiceStatus.enviada),
              icon: const Icon(Icons.send),
              style: ElevatedButton.styleFrom(
                backgroundColor: context.colors.warning,
              ),
              label: const Text('Marcar como facturada'),
            ),
          ),
        if (invoice.status == InvoiceStatus.enviada)
          SizedBox(
            key: claveCobrada,
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => _markAs(context, ref, InvoiceStatus.pagada),
              icon: const Icon(Icons.check_circle),
              style: ElevatedButton.styleFrom(
                backgroundColor: context.colors.success,
              ),
              label: const Text('Marcar como cobrada'),
            ),
          ),
        if (invoice.status != InvoiceStatus.borrador &&
            !invoice.isFiscallyLocked) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _revertStatus(context, ref),
              icon: const Icon(Icons.undo),
              label: Text(
                invoice.status == InvoiceStatus.pagada
                    ? 'Revertir a pendiente de cobro'
                    : 'Revertir a borrador',
              ),
            ),
          ),
        ],
        if (invoice.status != InvoiceStatus.pagada) const SizedBox(height: 8),

        // Editar (solo en borrador)
        if (invoice.status == InvoiceStatus.borrador &&
            !invoice.isFiscallyLocked)
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => context.push('/invoice/edit/${invoice.id}'),
              icon: const Icon(Icons.edit),
              label: const Text('Editar factura'),
            ),
          ),
        if (invoice.status == InvoiceStatus.borrador &&
            !invoice.isFiscallyLocked)
          const SizedBox(height: 8),

        if (invoice.isFiscallyLocked)
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => _createRectifyingInvoice(context, ref),
              icon: const Icon(Icons.receipt_long_outlined),
              label: const Text('Crear rectificativa'),
            ),
          ),
        if (invoice.isFiscallyLocked) const SizedBox(height: 8),

        // Compartir
        SizedBox(
          key: claveCompartir,
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: () => _share(context, ref),
            icon: const Icon(Icons.share),
            label: const Text(AppStrings.compartirPDF),
          ),
        ),
        const SizedBox(height: 8),

        // Enviar por email
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: emailSendState.isLoading
                ? null
                : () => _sendByEmail(context, ref),
            icon: emailSendState.isLoading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.mark_email_read_outlined),
            style: ElevatedButton.styleFrom(
              backgroundColor: context.colors.accentSoft,
            ),
            label: const Text('Enviar por email'),
          ),
        ),
        const SizedBox(height: 8),

        const SizedBox(height: 16),

        emailLogsAsync.when(
          data: (logs) => _EmailLogSection(logs: logs),
          loading: () => const SizedBox.shrink(),
          error: (_, __) => const SizedBox.shrink(),
        ),
        const SizedBox(height: 8),

        // Eliminar factura
        if (!invoice.isFiscallyLocked)
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _deleteInvoice(context, ref),
              icon: const Icon(Icons.delete_outline, color: Colors.red),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.red,
                side: const BorderSide(color: Colors.red),
              ),
              label: const Text('Eliminar factura'),
            ),
          ),
      ],
    );
  }

  Color _statusBgColor(BuildContext context) {
    if (invoice.isRectifying && invoice.status == InvoiceStatus.pagada) {
      return context.colors.fiscalBg;
    }
    if (invoice.isRectifying && invoice.status == InvoiceStatus.enviada) {
      return context.colors.purpleBg;
    }
    switch (invoice.status) {
      case InvoiceStatus.borrador:
        return context.colors.accentSoftBg;
      case InvoiceStatus.enviada:
        return context.colors.warningBg;
      case InvoiceStatus.pagada:
        return context.colors.successBg;
    }
  }

  Color _statusTextColor(BuildContext context) {
    if (invoice.isRectifying && invoice.status == InvoiceStatus.pagada) {
      return context.colors.fiscal;
    }
    if (invoice.isRectifying && invoice.status == InvoiceStatus.enviada) {
      return context.colors.purple;
    }
    switch (invoice.status) {
      case InvoiceStatus.borrador:
        return context.colors.accentSoft;
      case InvoiceStatus.enviada:
        return context.colors.warning;
      case InvoiceStatus.pagada:
        return context.colors.success;
    }
  }

  Widget _tableHeader(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Text(
        text,
        style: TextStyle(
          color: Theme.of(context).colorScheme.onPrimary,
          fontWeight: FontWeight.bold,
          fontSize: 11,
        ),
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _tableCell(String text, TextAlign align) {
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Text(text, style: const TextStyle(fontSize: 11), textAlign: align),
    );
  }

  Future<void> _share(BuildContext context, WidgetRef ref) async {
    final box = context.findRenderObject() as RenderBox?;
    final shareOrigin = box != null
        ? box.localToGlobal(Offset.zero) & box.size
        : const Rect.fromLTWH(0, 0, 100, 100);
    try {
      final client = await ref.read(
        clientByIdProvider(invoice.clientId).future,
      );
      final settings = await ref.read(settingsProvider.future);

      if (client == null) return;

      final file = await PdfService().generateInvoicePdf(
        invoice: invoice,
        client: client,
        settings: settings,
      );

      // Paso de la guía: compartir cuenta en cuanto se abre la hoja del
      // sistema, aunque luego el usuario la cancele.
      await ref.read(tutorialProvider.notifier).marcarFacturaCompartida();

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          sharePositionOrigin: shareOrigin,
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    }
  }

  Future<void> _sendByEmail(BuildContext context, WidgetRef ref) async {
    // El flujo vive en las acciones de factura, compartido con la lista.
    await enviarFacturaPorEmail(context, ref, invoice);
  }

  Future<void> _markAs(
    BuildContext context,
    WidgetRef ref,
    InvoiceStatus status,
  ) async {
    final statusLabel = status == InvoiceStatus.enviada ? 'enviada' : 'pagada';
    Hapticos.exito();

    // Actualizar factura
    await ref.read(invoicesProvider.notifier).updateStatus(invoice.id, status);

    // Actualizar gig asociado
    final gig = await ref.read(gigByIdProvider(invoice.gigId).future);
    if (gig != null) {
      GigStatus newGigStatus;
      if (status == InvoiceStatus.enviada) {
        newGigStatus = GigStatus.facturado;
        // Programar recordatorio
        final settings = await ref.read(settingsProvider.future);
        if (settings.notificacionesActivas) {
          final client = await ref.read(
            clientByIdProvider(invoice.clientId).future,
          );
          if (client != null) {
            await NotificationService.instance.schedulePaymentReminder(
              id: invoice.numero,
              clientName: client.displayName,
              total: invoice.total,
              invoiceNumber: invoice.numero,
              scheduledDate: DateTime.now().add(
                Duration(days: settings.diasRecordatorio),
              ),
            );
          }
        }
      } else {
        newGigStatus = GigStatus.cobrado;
        // Cancelar recordatorio
        await NotificationService.instance.cancelNotification(invoice.numero);
      }

      await ref.read(gigsProvider.notifier).updateStatus(gig.id, newGigStatus);

      // Sincronizar con Google Calendar
      if (!context.mounted) return;
      await _syncGigToCalendar(
        context,
        ref,
        gig.copyWith(status: newGigStatus),
      );
    }

    if (status == InvoiceStatus.pagada && context.mounted) {
      await showCobradoSerpentina(context);
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Factura marcada como $statusLabel')),
      );
    }
  }

  Future<void> _revertStatus(BuildContext context, WidgetRef ref) async {
    InvoiceStatus newStatus;
    GigStatus newGigStatus;
    String statusLabel;

    if (invoice.status == InvoiceStatus.pagada) {
      newStatus = InvoiceStatus.enviada;
      newGigStatus = GigStatus.facturado;
      statusLabel = 'enviada';
    } else {
      newStatus = InvoiceStatus.borrador;
      newGigStatus = GigStatus.facturado;
      statusLabel = 'borrador';
    }

    // Actualizar factura
    await ref
        .read(invoicesProvider.notifier)
        .updateStatus(invoice.id, newStatus);

    // Actualizar gig asociado
    final gig = await ref.read(gigByIdProvider(invoice.gigId).future);
    if (gig != null) {
      await ref.read(gigsProvider.notifier).updateStatus(gig.id, newGigStatus);
      if (!context.mounted) return;
      await _syncGigToCalendar(
        context,
        ref,
        gig.copyWith(status: newGigStatus),
      );
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Factura revertida a $statusLabel')),
      );
    }
  }

  Future<void> _syncGigToCalendar(
    BuildContext context,
    WidgetRef ref,
    Gig gig,
  ) async {
    if (!context.mounted) return;
    final authState = ref.read(googleAuthProvider);
    if (!authState.isSignedIn) return;
    try {
      if (!context.mounted) return;
      final client = await ref.read(clientByIdProvider(gig.clientId).future);
      await GoogleCalendarService().syncGig(
        gig: gig,
        clientName: client?.displayName ?? 'Cliente',
        cachet: gig.cachet,
      );
    } catch (_) {}
  }

  Future<void> _deleteInvoice(BuildContext context, WidgetRef ref) async {
    // Si no es la última de su serie, al borrarla queda un hueco.
    final esUltima = await ref
        .read(invoiceRepositoryProvider)
        .esUltimaDeLaSerie(invoice);
    if (!context.mounted) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Eliminar factura?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Se eliminará permanentemente la factura '
              '${invoice.visualNumber}. Esta acción no se puede deshacer.',
            ),
            if (!esUltima) ...[
              const SizedBox(height: 12),
              Text(
                'Al borrar esta factura quedará un hueco en la numeración '
                '(${invoice.visualNumber}). Si el cliente ya tiene la '
                'factura, lo correcto es emitir una rectificativa en lugar '
                'de borrarla.',
                style: TextStyle(color: context.colors.warning),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );

    if (confirm == true && context.mounted) {
      var deleteFromDrive = false;
      final hasDriveFile = invoice.driveFileId?.trim().isNotEmpty == true;
      if (hasDriveFile) {
        final alsoDrive = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('¿Borrar también en Drive?'),
            content: const Text(
              'El PDF se enviará a la papelera de Drive. '
              'En MisBolos la factura se eliminará igualmente.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('No'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Sí, en Drive también'),
              ),
            ],
          ),
        );
        deleteFromDrive = alsoDrive == true;
      }
      final numerosAntes = {
        for (final f in ref.read(invoicesProvider).valueOrNull ?? <Invoice>[])
          if (f.fecha.year == invoice.fecha.year &&
              f.invoiceType == invoice.invoiceType &&
              f.id != invoice.id)
            f.id: f.numero,
      };

      await ref
          .read(invoicesProvider.notifier)
          .remove(invoice.id, deleteFromDrive: deleteFromDrive);

      if (!context.mounted) return;
      final sugerencia = esUltima
          ? const <String, int>{}
          : renumeracionParaCerrarHueco(
              numerosPorFactura: numerosAntes,
              numeroBorrado: invoice.numero,
            );

      final messenger = ScaffoldMessenger.of(context);
      context.pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            sugerencia.isEmpty
                ? 'Factura eliminada'
                : 'Factura eliminada. Queda un hueco en la numeración.',
          ),
          duration: sugerencia.isEmpty
              ? const Duration(seconds: 4)
              : const Duration(seconds: 8),
          action: sugerencia.isEmpty
              ? null
              : SnackBarAction(
                  label: 'Reenumerar para cerrar el hueco',
                  onPressed: () => mostrarDialogoReenumerar(
                    context,
                    ref,
                    year: invoice.fecha.year,
                    numerosSugeridos: sugerencia,
                  ),
                ),
        ),
      );
    }
  }

  Future<void> _createRectifyingInvoice(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final reasonController = TextEditingController();
    RectificationReasonType selectedReasonType =
        RectificationReasonType.amountCorrection;
    RectificationType selectedRectificationType =
        RectificationType.substitution;
    int step = 0;

    final result =
        await showDialog<
          ({
            RectificationReasonType reasonType,
            RectificationType rectificationType,
            String description,
          })
        >(
          context: context,
          builder: (ctx) => StatefulBuilder(
            builder: (ctx, setDialogState) {
              final isOther =
                  selectedReasonType == RectificationReasonType.other;

              Widget content;
              switch (step) {
                case 0:
                  content = Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Paso 1 de 3',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<RectificationReasonType>(
                        initialValue: selectedReasonType,
                        decoration: const InputDecoration(
                          labelText: 'Motivo de rectificación',
                        ),
                        items: RectificationReasonType.values
                            .map(
                              (value) => DropdownMenuItem(
                                value: value,
                                child: Text(value.label),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value == null) return;
                          setDialogState(() => selectedReasonType = value);
                        },
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'El motivo es obligatorio para generar la rectificativa.',
                        style: TextStyle(fontSize: 12),
                      ),
                      if (isOther) ...[
                        const SizedBox(height: 12),
                        TextField(
                          controller: reasonController,
                          onChanged: (_) => setDialogState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Descripción del motivo',
                            hintText: 'Explica el motivo concreto',
                          ),
                          minLines: 2,
                          maxLines: 4,
                        ),
                      ],
                    ],
                  );
                  break;
                case 1:
                  content = Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Paso 2 de 3',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      InkWell(
                        onTap: () => setDialogState(
                          () => selectedRectificationType =
                              RectificationType.substitution,
                        ),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color:
                                selectedRectificationType ==
                                    RectificationType.substitution
                                ? context.colors.accentSoftBg
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color:
                                  selectedRectificationType ==
                                      RectificationType.substitution
                                  ? context.colors.accentSoft
                                  : context.colors.border,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: const [
                              Row(
                                children: [
                                  Text(
                                    'Sustitución',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  SizedBox(width: 8),
                                  _RecommendedChip(),
                                ],
                              ),
                              SizedBox(height: 4),
                              Text(
                                'La nueva factura sustituye completamente a la original.',
                              ),
                            ],
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: () => setDialogState(
                          () => selectedRectificationType =
                              RectificationType.difference,
                        ),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color:
                                selectedRectificationType ==
                                    RectificationType.difference
                                ? context.colors.accentSoftBg
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color:
                                  selectedRectificationType ==
                                      RectificationType.difference
                                  ? context.colors.accentSoft
                                  : context.colors.border,
                            ),
                          ),
                          child: const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Diferencias',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              SizedBox(height: 4),
                              Text(
                                'La rectificativa refleja únicamente la diferencia respecto a la factura original.',
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                  break;
                default:
                  content = Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Paso 3 de 3',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      Text('Factura original: ${invoice.visualNumber}'),
                      Text('Motivo: ${selectedReasonType.label}'),
                      if (selectedReasonType == RectificationReasonType.other &&
                          reasonController.text.trim().isNotEmpty)
                        Text(reasonController.text.trim()),
                      Text(
                        'Tipo: ${selectedRectificationType == RectificationType.difference ? 'Diferencias' : 'Sustitución'}',
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Al crearla se generará un borrador independiente con su propia numeración rectificativa.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  );
              }

              final canAdvance =
                  !(step == 0 &&
                      selectedReasonType == RectificationReasonType.other &&
                      reasonController.text.trim().isEmpty);

              return AlertDialog(
                title: const Text('Crear rectificativa'),
                content: SizedBox(
                  width: 520,
                  child: SingleChildScrollView(child: content),
                ),
                actions: [
                  TextButton(
                    onPressed: () {
                      if (step == 0) {
                        Navigator.pop(ctx);
                      } else {
                        setDialogState(() => step -= 1);
                      }
                    },
                    child: Text(step == 0 ? 'Cancelar' : 'Atrás'),
                  ),
                  if (step < 2)
                    FilledButton(
                      onPressed: canAdvance
                          ? () => setDialogState(() => step += 1)
                          : null,
                      child: const Text('Siguiente'),
                    )
                  else
                    FilledButton(
                      onPressed: () {
                        if (selectedReasonType ==
                                RectificationReasonType.other &&
                            reasonController.text.trim().isEmpty) {
                          return;
                        }
                        final description =
                            selectedReasonType ==
                                    RectificationReasonType.other &&
                                reasonController.text.trim().isEmpty
                            ? ''
                            : reasonController.text.trim();
                        Navigator.pop(ctx, (
                          reasonType: selectedReasonType,
                          rectificationType: selectedRectificationType,
                          description: description.isNotEmpty
                              ? description
                              : selectedReasonType.label,
                        ));
                      },
                      child: const Text('Crear'),
                    ),
                ],
              );
            },
          ),
        );
    reasonController.dispose();
    if (!context.mounted || result == null) return;

    try {
      final rectifying = await ref
          .read(invoicesProvider.notifier)
          .createRectifyingInvoice(
            invoice.id,
            reasonType: result.reasonType,
            reasonDescription: result.description,
            type: result.rectificationType,
          );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Rectificativa ${rectifying.visualNumber} creada'),
        ),
      );
      context.push('/invoice/edit/${rectifying.id}');
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }
}

class _RecommendedChip extends StatelessWidget {
  const _RecommendedChip();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: context.colors.accentSoftBg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        'Recomendado',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: context.colors.accentSoft,
        ),
      ),
    );
  }
}

class _EmailLogSection extends StatelessWidget {
  final List<InvoiceEmailLog> logs;

  const _EmailLogSection({required this.logs});

  @override
  Widget build(BuildContext context) {
    if (logs.isEmpty) return const SizedBox.shrink();
    final latest = logs.first;
    final color = switch (latest.status) {
      InvoiceEmailStatus.sent => context.colors.success,
      InvoiceEmailStatus.failed => context.colors.error,
      InvoiceEmailStatus.pending => context.colors.warning,
    };
    final label = switch (latest.status) {
      InvoiceEmailStatus.sent => 'Enviada por email',
      InvoiceEmailStatus.failed => 'Email fallido',
      InvoiceEmailStatus.pending => 'Email pendiente',
    };

    return Card(
      child: ListTile(
        leading: Icon(Icons.email_outlined, color: color),
        title: Text(label),
        subtitle: Text(
          latest.status == InvoiceEmailStatus.failed &&
                  latest.errorMessage != null
              ? latest.errorMessage!
              : latest.recipientEmail,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Text(
          '${logs.length}',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: context.colors.textSecondary,
          ),
        ),
      ),
    );
  }
}
