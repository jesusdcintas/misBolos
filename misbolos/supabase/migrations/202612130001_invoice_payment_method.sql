-- Método de pago opcional por factura.
-- Admite null a propósito: las facturas creadas antes de esta columna se
-- tratan en la app como «No indicar» y no imprimen ninguna línea extra en el
-- PDF. El IBAN del emisor se sigue mostrando como hasta ahora, sea cual sea
-- el método de pago.
ALTER TABLE invoices
  ADD COLUMN IF NOT EXISTS payment_method TEXT;

ALTER TABLE invoices
  DROP CONSTRAINT IF EXISTS invoices_payment_method_check;

ALTER TABLE invoices
  ADD CONSTRAINT invoices_payment_method_check
  CHECK (payment_method IS NULL
         OR payment_method IN ('transferencia', 'efectivo', 'ninguno'));
