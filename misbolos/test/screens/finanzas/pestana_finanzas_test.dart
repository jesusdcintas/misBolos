import 'package:flutter_test/flutter_test.dart';
import 'package:misbolos/screens/finanzas/finanzas_screen.dart';

/// La guía manda al usuario con `?tab=gastos`; el que llega por la barra de
/// abajo entra sin parámetro. La pestaña se elige por nombre, no por un número
/// de orden: si alguien cambia el orden del `TabBar`, el enum no miente.
void main() {
  test('gastos', () {
    expect(pestanaFinanzasPorNombre('gastos'), PestanaFinanzas.gastos);
  });

  test('clientes', () {
    expect(pestanaFinanzasPorNombre('clientes'), PestanaFinanzas.clientes);
  });

  test('facturas explícito', () {
    expect(pestanaFinanzasPorNombre('facturas'), PestanaFinanzas.facturas);
  });

  test('sin parámetro, cae en Facturas', () {
    expect(pestanaFinanzasPorNombre(null), PestanaFinanzas.facturas);
  });

  test('nombre desconocido, cae en Facturas y no explota', () {
    expect(pestanaFinanzasPorNombre('otro'), PestanaFinanzas.facturas);
  });

  test('el orden del enum coincide con el del TabBar', () {
    // Facturas es la primera pestaña; Gastos la segunda; Clientes la tercera.
    expect(PestanaFinanzas.facturas.index, 0);
    expect(PestanaFinanzas.gastos.index, 1);
    expect(PestanaFinanzas.clientes.index, 2);
  });
}
