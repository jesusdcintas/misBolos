import 'package:flutter_test/flutter_test.dart';
import 'package:misbolos/models/invoice.dart';

void main() {
  group('PaymentMethodExtension.fromDb', () {
    test('null → null (factura antigua)', () {
      expect(PaymentMethodExtension.fromDb(null), isNull);
    });

    test('cadena vacía → null', () {
      expect(PaymentMethodExtension.fromDb(''), isNull);
      expect(PaymentMethodExtension.fromDb('   '), isNull);
    });

    test('valores válidos se mapean a su enum', () {
      expect(
        PaymentMethodExtension.fromDb('transferencia'),
        PaymentMethod.transferencia,
      );
      expect(
        PaymentMethodExtension.fromDb('efectivo'),
        PaymentMethod.efectivo,
      );
      expect(
        PaymentMethodExtension.fromDb('ninguno'),
        PaymentMethod.ninguno,
      );
    });

    test('un valor desconocido no revienta: se trata como null', () {
      expect(PaymentMethodExtension.fromDb('tarjeta'), isNull);
      expect(PaymentMethodExtension.fromDb('bizum'), isNull);
    });
  });

  group('invoicePaymentMethodPayload (upload a Supabase)', () {
    test('sin valor: no aparece la clave en el payload', () {
      // Así, un dispositivo que todavía no conoce la columna no pisa en la
      // nube el método que haya puesto otro.
      expect(invoicePaymentMethodPayload(null), isEmpty);
    });

    test('con valor: la clave viaja con su dbValue', () {
      expect(invoicePaymentMethodPayload(PaymentMethod.transferencia), {
        'payment_method': 'transferencia',
      });
      expect(invoicePaymentMethodPayload(PaymentMethod.efectivo), {
        'payment_method': 'efectivo',
      });
      expect(invoicePaymentMethodPayload(PaymentMethod.ninguno), {
        'payment_method': 'ninguno',
      });
    });
  });

  group('Invoice.toMap / fromMap (SQLite local)', () {
    Invoice baseInvoice({PaymentMethod? paymentMethod}) => Invoice(
          numero: 42,
          fecha: DateTime(2026, 12, 13),
          clientId: 'c1',
          gigId: 'g1',
          items: [
            InvoiceLineItem(
              cantidad: 1,
              descripcion: 'DJ SET',
              precioUnitario: 200,
            ),
          ],
          subtotal: 200,
          ivaRate: 0.21,
          irpfRate: 0,
          paymentMethod: paymentMethod,
        );

    test('conserva el método de pago al serializar y deserializar', () {
      for (final method in PaymentMethod.values) {
        final original = baseInvoice(paymentMethod: method);
        final back = Invoice.fromMap(original.toMap());
        expect(back.paymentMethod, method);
      }
    });

    test('una factura antigua (sin valor) se lee como null', () {
      final original = baseInvoice();
      final back = Invoice.fromMap(original.toMap());
      expect(back.paymentMethod, isNull);
    });

    test('cambiar el método de pago no toca número ni estado', () {
      final original = baseInvoice(paymentMethod: PaymentMethod.ninguno);
      final cambiada = original.copyWith(
        paymentMethod: PaymentMethod.transferencia,
      );
      expect(cambiada.numero, original.numero);
      expect(cambiada.status, original.status);
      expect(cambiada.id, original.id);
      expect(cambiada.paymentMethod, PaymentMethod.transferencia);
    });
  });
}
