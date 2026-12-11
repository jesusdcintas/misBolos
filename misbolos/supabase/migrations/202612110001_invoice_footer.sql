-- Pie de factura opcional que se imprime al final de cada factura.
-- Admite null a propósito: si el usuario no escribe nada, no se añade texto
-- al PDF. Se sincroniza entre dispositivos como el resto de ajustes.
ALTER TABLE user_settings
  ADD COLUMN IF NOT EXISTS invoice_footer TEXT;
