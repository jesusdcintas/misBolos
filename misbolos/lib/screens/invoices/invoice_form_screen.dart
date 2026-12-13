import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/config/fiscal.dart';
import '../../widgets/fiscal/retencion_irpf_info.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/services/drive_document_sync_service.dart';
import '../../core/utils/currency_formatter.dart';
import '../../models/invoice.dart';
import '../../models/client.dart';
import '../../models/gig.dart';
import '../../models/app_settings.dart';
import '../../providers/invoice_provider.dart';
import '../../providers/client_provider.dart';
import '../../providers/gig_provider.dart';
import '../../repositories/gig_repository.dart';
import '../../providers/settings_provider.dart';
import '../../core/theme/app_theme_colors.dart';
import '../../core/services/hapticos.dart';
import '../../core/utils/confirmar_descartar.dart';

class InvoiceFormScreen extends ConsumerStatefulWidget {
  final String? invoiceId;
  final String? gigId;

  const InvoiceFormScreen({super.key, this.invoiceId, this.gigId});

  @override
  ConsumerState<InvoiceFormScreen> createState() => _InvoiceFormScreenState();
}

class _InvoiceFormScreenState extends ConsumerState<InvoiceFormScreen> {
  final _formKey = GlobalKey<FormState>();
  bool _isLoading = true;
  bool _isSaving = false;

  /// Valores al abrir el formulario, para saber si se ha tocado algo.
  List<Object?>? _instantanea;

  /// Tras guardar bien, salir no debe preguntar.
  bool _guardado = false;

  List<Object?> _valoresActuales() => [
    _fecha,
    _ivaRate,
    _irpfRate,
    _applyIrpf,
    _paymentMethod,
    // Las líneas se comparan por su contenido.
    _items
        .map((i) => '${i.cantidad}|${i.descripcion}|${i.precioUnitario}')
        .join('//'),
  ];

  bool get _hayCambios {
    if (_guardado || _instantanea == null) return false;
    final actuales = _valoresActuales();
    for (var i = 0; i < actuales.length; i++) {
      if (actuales[i] != _instantanea![i]) return true;
    }
    return false;
  }

  Invoice? _existingInvoice;
  Gig? _gig;
  Client? _client;
  AppSettings? _settings;

  List<_LineItemState> _items = [];
  double _ivaRate = 0.21;
  double _irpfRate = 0.0;
  bool _applyIrpf = false;
  PaymentMethod _paymentMethod = PaymentMethod.ninguno;
  DateTime _fecha = DateTime.now();

  DateTime _asDateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    try {
      final settings = await ref.read(settingsProvider.future);
      _settings = settings;
      _ivaRate = settings.ivaDefault;
      // Un valor guardado fuera de la lista (por ejemplo un 19 % antiguo) no
      // se aplica a la factura nueva: se deja la retención desactivada.
      _irpfRate = RetencionIrpf.esValida(settings.irpfDefault)
          ? settings.irpfDefault
          : 0.0;
      _applyIrpf = _irpfRate > 0;

      if (widget.invoiceId != null) {
        // Editando factura existente
        final invoice = await ref.read(
          invoiceByIdProvider(widget.invoiceId!).future,
        );
        if (invoice != null) {
          _existingInvoice = invoice;
          _gig = await ref.read(gigByIdProvider(invoice.gigId).future);
          _client = await ref.read(clientByIdProvider(invoice.clientId).future);
          _ivaRate = invoice.ivaRate;
          _irpfRate = invoice.irpfRate;
          _applyIrpf = invoice.irpfRate > 0;
          _paymentMethod = invoice.paymentMethod ?? PaymentMethod.ninguno;
          _fecha = invoice.fecha;
          _items = invoice.items
              .map(
                (item) => _LineItemState(
                  cantidad: item.cantidad,
                  descripcion: item.descripcion,
                  precioUnitario: item.precioUnitario,
                ),
              )
              .toList();
        }
      } else if (widget.gigId != null) {
        // Creando nueva factura desde gig o editando existente
        _gig = await ref.read(gigByIdProvider(widget.gigId!).future);
        if (_gig != null) {
          _client = await ref.read(clientByIdProvider(_gig!.clientId).future);

          // Verificar si ya existe una factura para este gig
          if (_gig!.invoiceId != null) {
            final existingInvoice = await ref.read(
              invoiceByIdProvider(_gig!.invoiceId!).future,
            );
            if (existingInvoice == null || existingInvoice.deletedAt != null) {
              // El bolo apunta a una factura borrada: se suelta el enlace,
              // que si no el formulario intentaba actualizarla y no pasaba
              // nada, sin decir por qué.
              final boloId = _gig!.id;
              await GigRepository.instance.desvincularFactura(boloId);
              ref.invalidate(gigByIdProvider(boloId));
              ref.invalidate(gigsProvider);
              _gig = await ref.read(gigByIdProvider(boloId).future) ?? _gig;
            } else {
              _existingInvoice = existingInvoice;
              _ivaRate = existingInvoice.ivaRate;
              _irpfRate = existingInvoice.irpfRate;
              _applyIrpf = existingInvoice.irpfRate > 0;
              _paymentMethod =
                  existingInvoice.paymentMethod ?? PaymentMethod.ninguno;
              _fecha = existingInvoice.fecha;
              _items = existingInvoice.items
                  .map(
                    (item) => _LineItemState(
                      cantidad: item.cantidad,
                      descripcion: item.descripcion,
                      precioUnitario: item.precioUnitario,
                    ),
                  )
                  .toList();
            }
          }
          _existingInvoice ??= await ref.read(
            invoiceByGigProvider(_gig!.id).future,
          );
          if (_existingInvoice != null) {
            final existingInvoice = _existingInvoice!;
            _ivaRate = existingInvoice.ivaRate;
            _irpfRate = existingInvoice.irpfRate;
            _applyIrpf = existingInvoice.irpfRate > 0;
            _paymentMethod =
                existingInvoice.paymentMethod ?? PaymentMethod.ninguno;
            _fecha = existingInvoice.fecha;
            _items = existingInvoice.items
                .map(
                  (item) => _LineItemState(
                    cantidad: item.cantidad,
                    descripcion: item.descripcion,
                    precioUnitario: item.precioUnitario,
                  ),
                )
                .toList();
          }

          // Si no hay factura existente, crear items por defecto
          if (_existingInvoice == null) {
            _fecha = _asDateOnly(_gig!.fecha);
            _items = [
              _LineItemState(
                cantidad: 1,
                descripcion: _gig!.notas?.isNotEmpty == true
                    ? _gig!.notas!.toUpperCase()
                    : 'DJ SET',
                precioUnitario: _gig!.cachet ?? 0,
              ),
            ];
          }
        }
      }

      if (_items.isEmpty) {
        _items = [
          _LineItemState(cantidad: 1, descripcion: 'DJ SET', precioUnitario: 0),
        ];
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
        _instantanea = _valoresActuales();
      }
    }
  }

  double get _subtotal => _items.fold(0, (sum, item) => sum + item.total);
  double get _ivaAmount => _subtotal * _ivaRate;
  double get _irpfAmount => _applyIrpf ? _subtotal * _irpfRate : 0;
  double get _total => _subtotal + _ivaAmount - _irpfAmount;

  @override
  Widget build(BuildContext context) {
    final isEditing = _existingInvoice != null;
    final isLocked = _existingInvoice?.isFiscallyLocked == true;
    return FormularioConCambios(
      hayCambios: _hayCambios,
      child: Scaffold(
        appBar: AppBar(
          title: Text(isEditing ? 'Editar Factura' : 'Nueva Factura'),
          actions: [
            if (!_isLoading && !_isSaving && !isLocked)
              IconButton(
                onPressed: _save,
                icon: const Icon(Icons.check),
                tooltip: 'Guardar factura',
              ),
          ],
        ),
        body: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : isLocked
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.lock_outline, size: 42),
                      const SizedBox(height: 12),
                      Text(
                        'Factura bloqueada por modo fiscal estricto',
                        style: Theme.of(context).textTheme.titleMedium,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Para corregirla, crea una factura rectificativa desde el detalle de la factura.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              )
            : Form(
                key: _formKey,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    // Info del emisor y cliente
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_settings != null)
                          Expanded(child: _buildEmisorCard()),
                        const SizedBox(width: 12),
                        if (_client != null)
                          Expanded(child: _buildClientCard()),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Fecha de factura
                    _buildFechaSelector(),
                    const SizedBox(height: 16),

                    // Líneas de factura
                    _buildSectionTitle('Líneas de factura'),
                    const SizedBox(height: 8),
                    ..._buildLineItems(),
                    const SizedBox(height: 8),
                    _buildAddLineButton(),
                    const SizedBox(height: 24),

                    // Impuestos y retención
                    _buildSectionTitle('Impuestos'),
                    const SizedBox(height: 8),
                    _buildIvaSelector(),
                    const SizedBox(height: 16),
                    _buildIrpfSection(),
                    const SizedBox(height: 24),

                    // Método de pago (aparece en el PDF junto al IBAN)
                    _buildSectionTitle('Método de pago'),
                    const SizedBox(height: 8),
                    _buildPaymentMethodSelector(),
                    const SizedBox(height: 24),

                    // Resumen de totales
                    _buildTotalsCard(),
                    const SizedBox(height: 24),

                    // Botón de guardar
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton.icon(
                        onPressed: _isSaving ? null : _save,
                        icon: _isSaving
                            ? SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onPrimary,
                                ),
                              )
                            : const Icon(Icons.save),
                        label: Text(
                          _isSaving
                              ? 'Guardando...'
                              : (_existingInvoice != null
                                    ? 'Guardar cambios'
                                    : 'Crear factura'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 32),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildSectionTitle(String title) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.bold,
        color: context.colors.accentSoft,
      ),
    );
  }

  Widget _buildFechaSelector() {
    return Card(
      child: ListTile(
        leading: Icon(Icons.calendar_today, color: context.colors.accentSoft),
        title: const Text('Fecha de factura'),
        subtitle: Text(
          '${_fecha.day.toString().padLeft(2, '0')}/${_fecha.month.toString().padLeft(2, '0')}/${_fecha.year}',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
        ),
        trailing: const Icon(Icons.edit, size: 20),
        onTap: () async {
          final picked = await showDatePicker(
            context: context,
            initialDate: _fecha,
            firstDate: DateTime(2020),
            lastDate: DateTime(2100),
            locale: const Locale('es', 'ES'),
          );
          if (picked != null) {
            setState(() => _fecha = picked);
          }
        },
      ),
    );
  }

  Widget _buildEmisorCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'EMISOR',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: context.colors.accentSoft,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _settings!.emisorNombre,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            if (_settings!.emisorNIF.isNotEmpty) Text(_settings!.emisorNIF),
            if (_settings!.emisorDireccion.isNotEmpty)
              Text(_settings!.emisorDireccion),
            if (_settings!.emisorCiudad.isNotEmpty ||
                _settings!.emisorProvincia.isNotEmpty ||
                _settings!.emisorCodigoPostal.isNotEmpty)
              Text(
                [
                  _settings!.emisorCiudad,
                  if (_settings!.emisorProvincia.isNotEmpty)
                    _settings!.emisorProvincia,
                  if (_settings!.emisorCodigoPostal.isNotEmpty)
                    _settings!.emisorCodigoPostal,
                ].where((s) => s.isNotEmpty).join(', '),
              ),
            if (_settings!.emisorEmail.isNotEmpty)
              Text(
                _settings!.emisorEmail,
                style: const TextStyle(color: Colors.blue),
              ),
            if (_settings!.emisorTelefono.isNotEmpty)
              Text(_settings!.emisorTelefono),
          ],
        ),
      ),
    );
  }

  Widget _buildClientCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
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
            const SizedBox(height: 8),
            Text(
              _client!.nombre,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            if (_client!.cifNif.isNotEmpty) Text(_client!.cifNif),
            if (_client!.direccion.isNotEmpty) Text(_client!.direccion),
            if (_client!.ciudad.isNotEmpty ||
                _client!.codigoPostal.isNotEmpty ||
                _client!.provincia.isNotEmpty)
              Text(
                [
                  _client!.ciudad,
                  if (_client!.provincia.isNotEmpty) _client!.provincia,
                  if (_client!.codigoPostal.isNotEmpty) _client!.codigoPostal,
                ].where((s) => s.isNotEmpty).join(', '),
              ),
            if (_client!.email != null && _client!.email!.isNotEmpty)
              Text(_client!.email!, style: const TextStyle(color: Colors.blue)),
            if (_client!.telefono != null && _client!.telefono!.isNotEmpty)
              Text(_client!.telefono!),
            if (_client!.whatsappPhone != null &&
                _client!.whatsappPhone!.isNotEmpty)
              Text('WhatsApp: ${_client!.whatsappPhone!}'),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildLineItems() {
    return List.generate(_items.length, (index) {
      final item = _items[index];
      return Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      'Línea ${index + 1}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  if (_items.length > 1)
                    IconButton(
                      icon: const Icon(
                        Icons.delete_outline,
                        color: AppColors.accentRed,
                      ),
                      onPressed: () => _removeItem(index),
                      constraints: const BoxConstraints(),
                      padding: EdgeInsets.zero,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: item.descripcion,
                decoration: const InputDecoration(
                  labelText: 'Descripción',
                  border: OutlineInputBorder(),
                ),
                onChanged: (value) {
                  setState(() => item.descripcion = value);
                },
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Requerido';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      initialValue: item.cantidad.toString(),
                      decoration: const InputDecoration(
                        labelText: 'Cantidad',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (value) {
                        setState(() {
                          item.cantidad = int.tryParse(value) ?? 1;
                        });
                      },
                      validator: (value) {
                        if (value == null ||
                            value.isEmpty ||
                            int.tryParse(value) == null ||
                            int.parse(value) < 1) {
                          return 'Min 1';
                        }
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      initialValue: item.precioUnitario.toStringAsFixed(2),
                      decoration: const InputDecoration(
                        labelText: 'Precio unitario (€)',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      onChanged: (value) {
                        setState(() {
                          item.precioUnitario =
                              double.tryParse(value.replaceAll(',', '.')) ?? 0;
                        });
                      },
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return 'Requerido';
                        }
                        return null;
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  'Total línea: ${CurrencyFormatter.format(item.total)}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ),
      );
    });
  }

  Widget _buildAddLineButton() {
    return OutlinedButton.icon(
      onPressed: _addItem,
      icon: const Icon(Icons.add),
      label: const Text('Añadir línea'),
    );
  }

  void _addItem() {
    setState(() {
      _items.add(
        _LineItemState(cantidad: 1, descripcion: '', precioUnitario: 0),
      );
    });
  }

  void _removeItem(int index) {
    setState(() {
      _items.removeAt(index);
    });
  }

  Widget _buildIvaSelector() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const Text('IVA:', style: TextStyle(fontWeight: FontWeight.w500)),
            const SizedBox(width: 16),
            Expanded(
              child: DropdownButtonFormField<double>(
                initialValue: _ivaRate,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                ),
                items: const [
                  DropdownMenuItem(value: 0.0, child: Text('0%')),
                  DropdownMenuItem(value: 0.04, child: Text('4%')),
                  DropdownMenuItem(value: 0.10, child: Text('10%')),
                  DropdownMenuItem(value: 0.21, child: Text('21%')),
                ],
                onChanged: (value) {
                  setState(() => _ivaRate = value ?? 0.21);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIrpfSection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Retención IRPF',
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.info_outline),
                  tooltip: '¿Qué retención me corresponde?',
                  onPressed: () => mostrarRetencionIrpfInfo(context),
                ),
                Switch(
                  value: _applyIrpf,
                  activeTrackColor: context.colors.accentSoft,
                  onChanged: (value) {
                    setState(() {
                      _applyIrpf = value;
                      if (!value) _irpfRate = 0.0;
                      if (value && _irpfRate == 0) {
                        final porDefecto =
                            _settings?.irpfDefault ?? RetencionIrpf.general;
                        _irpfRate = RetencionIrpf.esValida(porDefecto)
                            ? porDefecto
                            : RetencionIrpf.general;
                      }
                    });
                  },
                ),
              ],
            ),
            if (_applyIrpf) ...[
              const SizedBox(height: 12),
              Text(
                'Selecciona el porcentaje de retención:',
                style: TextStyle(
                  fontSize: 13,
                  color: context.colors.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: RetencionIrpf.opciones.where((r) => r > 0).map((
                  rate,
                ) {
                  final isSelected = _irpfRate == rate;
                  return ChoiceChip(
                    label: Text(RetencionIrpf.etiqueta(rate)),
                    selected: isSelected,
                    selectedColor: context.colors.accentSoft.withValues(
                      alpha: 0.2,
                    ),
                    onSelected: (selected) {
                      if (selected) {
                        setState(() => _irpfRate = rate);
                      }
                    },
                  );
                }).toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPaymentMethodSelector() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'En el PDF aparecerá una línea junto al IBAN. «No indicar» no imprime nada.',
              style: TextStyle(
                fontSize: 13,
                color: context.colors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final method in [
                  PaymentMethod.transferencia,
                  PaymentMethod.efectivo,
                  PaymentMethod.ninguno,
                ])
                  ChoiceChip(
                    key: ValueKey('payment_method_${method.name}'),
                    label: Text(method.formLabel),
                    selected: _paymentMethod == method,
                    selectedColor: context.colors.accentSoft.withValues(
                      alpha: 0.2,
                    ),
                    onSelected: (selected) {
                      if (selected) {
                        setState(() => _paymentMethod = method);
                      }
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTotalsCard() {
    return Card(
      color: context.colors.accentSoft.withValues(alpha: 0.05),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildTotalRow('Subtotal', _subtotal),
            const SizedBox(height: 8),
            _buildTotalRow(
              'IVA (${(_ivaRate * 100).toStringAsFixed(0)} %)',
              _ivaAmount,
            ),
            if (_applyIrpf && _irpfRate > 0) ...[
              const SizedBox(height: 8),
              _buildTotalRow(
                'Retención IRPF (${(_irpfRate * 100).toStringAsFixed(0)} %)',
                -_irpfAmount,
                isNegative: true,
              ),
            ],
            const Divider(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'TOTAL',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: context.colors.accentSoft,
                  ),
                ),
                Text(
                  CurrencyFormatter.format(_total),
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: context.colors.accentSoft,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTotalRow(
    String label,
    double amount, {
    bool isNegative = false,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(fontSize: 14)),
        Text(
          isNegative
              ? '-${CurrencyFormatter.format(amount.abs())}'
              : CurrencyFormatter.format(amount),
          style: TextStyle(
            fontSize: 14,
            color: isNegative ? AppColors.accentRed : null,
          ),
        ),
      ],
    );
  }

  /// Un aviso corto: si algo no se puede hacer, hay que decirlo.
  void _avisar(String mensaje) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(mensaje)));
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) {
      Hapticos.error();
      _avisar('Revisa los campos marcados en rojo.');
      return;
    }
    if (_gig == null || _client == null) {
      Hapticos.error();
      _avisar(
        _gig == null
            ? 'No encuentro el bolo de esta factura. Vuelve atrás y ábrelo '
                  'otra vez.'
            : 'El bolo no tiene cliente. Asígnale uno antes de facturar.',
      );
      return;
    }
    if (_existingInvoice?.isFiscallyLocked == true) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Factura bloqueada por modo fiscal estricto'),
          ),
        );
      }
      return;
    }

    setState(() => _isSaving = true);

    try {
      final items = _items
          .map(
            (item) => InvoiceLineItem(
              cantidad: item.cantidad,
              descripcion: item.descripcion,
              precioUnitario: item.precioUnitario,
            ),
          )
          .toList();

      final subtotal = _subtotal;
      final ivaAmount = _ivaAmount;
      final irpfAmount = _applyIrpf ? _irpfAmount : 0.0;
      final total = _total;
      final irpfRate = _applyIrpf ? _irpfRate : 0.0;

      if (_existingInvoice != null) {
        // Actualizar factura existente
        final updatedInvoice = _existingInvoice!.copyWith(
          fecha: _fecha,
          items: items,
          subtotal: subtotal,
          ivaRate: _ivaRate,
          ivaAmount: ivaAmount,
          irpfRate: irpfRate,
          irpfAmount: irpfAmount,
          total: total,
          paymentMethod: _paymentMethod,
        );
        await ref.read(invoicesProvider.notifier).updateInvoice(updatedInvoice);
        await _tryAutoSyncInvoiceToDrive(updatedInvoice.id);
      } else {
        // Crear nueva factura
        final nextNum = await ref.read(
          nextInvoiceNumberProvider(_fecha.year).future,
        );
        final invoiceDate = _gig != null ? _asDateOnly(_gig!.fecha) : _fecha;
        final invoice = Invoice(
          numero: nextNum,
          fecha: invoiceDate,
          clientId: _client!.id,
          gigId: _gig!.id,
          items: items,
          subtotal: subtotal,
          ivaRate: _ivaRate,
          ivaAmount: ivaAmount,
          irpfRate: irpfRate,
          irpfAmount: irpfAmount,
          total: total,
          paymentMethod: _paymentMethod,
        );
        await ref.read(invoicesProvider.notifier).addAndLinkToGig(invoice);
      }

      if (mounted) {
        Hapticos.exito();
        // Guardado: salir no debe preguntar por cambios sin guardar.
        _guardado = true;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Factura guardada. Pendiente de subir a Drive.'),
          ),
        );
        context.pop();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _tryAutoSyncInvoiceToDrive(String invoiceId) async {
    try {
      await DriveDocumentSyncService.instance.enqueuePendingUpload(
        entityType: 'invoice',
        entityId: invoiceId,
        targetFolderType: 'FACTURAS',
        documentType: 'invoice_pdf',
        mimeType: 'application/pdf',
        logicalPath: 'FACTURAS/$invoiceId',
      );
      unawaited(
        DriveDocumentSyncService.instance.processPendingUploads(
          reason: 'invoice_form_saved',
        ),
      );
    } catch (_) {
      // La factura ya está guardada; Drive se puede reintentar desde Perfil.
    }
  }
}

class _LineItemState {
  int cantidad;
  String descripcion;
  double precioUnitario;

  _LineItemState({
    required this.cantidad,
    required this.descripcion,
    required this.precioUnitario,
  });

  double get total => cantidad * precioUnitario;
}
