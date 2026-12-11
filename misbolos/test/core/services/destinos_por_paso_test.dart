import 'package:flutter_test/flutter_test.dart';
import 'package:misbolos/core/services/guia_inicio.dart';

/// Para cada uno de los doce pasos de la guía, cada test fija a dónde debe
/// llevar «Hacerlo ahora» y qué tour corto le toca. Así si un futuro cambio
/// mueve un paso a otra pantalla o le empareja otro tour, se nota al momento
/// en vez de descubrirlo probando la app a mano.

typedef _EsperadoPaso = ({String ruta, Tour tour});

const _esperadoBase = <PasoGuia, _EsperadoPaso>{
  // Los cuatro primeros terminan en Perfil, pero cada uno con su tour corto:
  // así nadie puede hacer coincidir dos pasos con el mismo elemento señalado.
  PasoGuia.google: (ruta: '/profile', tour: Tour.perfilGoogle),
  PasoGuia.carpetas: (ruta: '/profile', tour: Tour.perfilCarpetas),
  PasoGuia.sincronizacion: (
    ruta: '/profile',
    tour: Tour.perfilSincronizacion,
  ),
  PasoGuia.datosFacturacion: (
    ruta: '/profile',
    tour: Tour.perfilDatosFacturacion,
  ),
  PasoGuia.numeracion: (ruta: '/settings', tour: Tour.ajustes),
  PasoGuia.cliente: (ruta: '/client/new', tour: Tour.nuevoCliente),
  PasoGuia.bolo: (ruta: '/gig/new', tour: Tour.nuevoBolo),
  // El paso del gasto abre directamente el formulario de nuevo gasto; así el
  // tour corto puede señalar el botón para subir el PDF sin depender de que la
  // pestaña de Gastos quede visible.
  PasoGuia.gasto: (ruta: '/expense/new', tour: Tour.nuevoGasto),
};

void main() {
  group('a dónde lleva cada paso y qué tour pide', () {
    for (final entry in _esperadoBase.entries) {
      test(entry.key.name, () {
        final destino = destinoDelPaso(entry.key);
        expect(destino.ruta, entry.value.ruta, reason: entry.key.name);
        expect(destino.tour, entry.value.tour, reason: entry.key.name);
      });
    }

    test('factura: con un bolo recién creado va a su detalle', () {
      final destino = destinoDelPaso(
        PasoGuia.factura,
        boloSinFacturaId: 'bolo-7',
      );
      expect(destino.ruta, '/gig/bolo-7');
      expect(destino.tour, Tour.boloAFacturar);
      expect(destino.aviso, isNull);
    });

    test('factura: sin bolo, cae en la agenda con aviso', () {
      final destino = destinoDelPaso(PasoGuia.factura);
      expect(destino.ruta, '/calendar');
      expect(destino.tour, Tour.agenda);
      expect(destino.aviso, isNotNull);
    });

    test('compartir: con la factura reciente va a su detalle', () {
      final destino = destinoDelPaso(
        PasoGuia.compartir,
        facturaRecienteId: 'fac-3',
      );
      expect(destino.ruta, '/invoice/fac-3');
      expect(destino.tour, Tour.facturaCompartir);
      expect(destino.aviso, isNull);
    });

    test('facturada: con la factura reciente va a su detalle', () {
      final destino = destinoDelPaso(
        PasoGuia.facturada,
        facturaRecienteId: 'fac-3',
      );
      expect(destino.ruta, '/invoice/fac-3');
      expect(destino.tour, Tour.facturaEmitir);
    });

    test('cobrada: con la factura reciente va a su detalle', () {
      final destino = destinoDelPaso(
        PasoGuia.cobrada,
        facturaRecienteId: 'fac-3',
      );
      expect(destino.ruta, '/invoice/fac-3');
      expect(destino.tour, Tour.facturaCobrar);
    });

    test('compartir, emitir y cobrar sin factura caen en la lista con aviso', () {
      for (final paso in const [
        PasoGuia.compartir,
        PasoGuia.facturada,
        PasoGuia.cobrada,
      ]) {
        final destino = destinoDelPaso(paso);
        expect(destino.ruta, '/finanzas', reason: paso.name);
        expect(destino.tour, Tour.facturas, reason: paso.name);
        expect(destino.aviso, isNotNull, reason: paso.name);
      }
    });

    test('los doce pasos de la guía tienen destino definido', () {
      // Red de seguridad: un enum con un valor nuevo sin destino compilaría
      // pero este test lo detecta.
      for (final paso in PasoGuia.values) {
        final destino = destinoDelPaso(
          paso,
          boloSinFacturaId: 'bolo-x',
          facturaRecienteId: 'fac-x',
        );
        expect(destino.ruta, isNotEmpty, reason: paso.name);
      }
    });
  });
}
