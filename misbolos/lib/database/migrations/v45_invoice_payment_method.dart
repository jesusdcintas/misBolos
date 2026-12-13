/// Método de pago opcional por factura.
///
/// Es nulo por defecto: las facturas creadas antes de esta columna se tratan
/// en la app como «No indicar» y en el PDF no imprimen ninguna línea extra.
/// El IBAN del emisor se sigue mostrando como hasta ahora, sea cual sea el
/// método de pago.
const String v45InvoicePaymentMethod = '''
ALTER TABLE invoices ADD COLUMN payment_method TEXT;
''';
