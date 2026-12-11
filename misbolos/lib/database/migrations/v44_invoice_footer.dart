/// Pie de factura opcional que se imprime al final de cada factura.
///
/// Es nulo por defecto: si no se escribe nada, no se añade ningún texto al
/// PDF. Se sincroniza entre dispositivos como el resto de ajustes.
const String v44InvoiceFooter = '''
ALTER TABLE app_settings ADD COLUMN invoice_footer TEXT;
''';
