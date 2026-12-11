import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/estado_drive.dart';
import '../core/services/google_drive_service.dart';
import '../services/google_auth_service.dart';
import 'settings_provider.dart';

/// Cómo está Drive ahora mismo: carpetas creadas y primera sincronización.
final estadoDriveProvider = FutureProvider<EstadoDrive>((ref) async {
  final settings = await ref.watch(settingsProvider.future);
  var rootId = settings.driveRootFolderId?.trim();
  final conSesionGoogle = ref.watch(googleAuthProvider).isSignedIn;

  var carpetasCreadas = await EstadoDriveStore.carpetasCreadas(rootId);

  // En un dispositivo donde todavía no se ha elegido carpeta de trabajo pero
  // la cuenta Google ya tiene una MisBolos (creada en otro dispositivo), el
  // merge de nube no baja el id a local, así que el fallback de abajo nunca
  // consultaría Drive. Antes de darlo por pendiente, se intenta adoptar la
  // raíz existente. Es una búsqueda de solo lectura: no crea nada.
  if (!carpetasCreadas && (rootId == null || rootId.isEmpty) && conSesionGoogle) {
    try {
      final adoptada = await GoogleDriveService.instance.adoptarRaizExistente();
      if (adoptada != null) {
        rootId = adoptada.id;
        carpetasCreadas = true;
        await EstadoDriveStore.marcarCarpetasCreadas(rootId);
        // Los ajustes han cambiado al guardar la raíz adoptada: avísale al
        // resto para que nadie se quede con el id vacío de antes.
        ref.invalidate(settingsProvider);
      }
    } catch (_) {
      // Sin red o sin permisos no se puede confirmar: queda como estaba.
    }
  }

  // Las carpetas pueden haberse creado en otro dispositivo: aquí no consta la
  // marca local, pero si la carpeta raíz guardada sigue viva en Drive (y no en
  // la papelera), el paso está hecho igual. Se guarda la marca para no volver
  // a preguntarlo a Drive.
  if (!carpetasCreadas &&
      (rootId?.isNotEmpty ?? false) &&
      conSesionGoogle) {
    try {
      final revision = await GoogleDriveService.instance.revisarRaiz();
      if (revision.sePuedeUsar) {
        carpetasCreadas = true;
        await EstadoDriveStore.marcarCarpetasCreadas(rootId);
      }
    } catch (_) {
      // Sin red no se puede confirmar: el paso se queda como estaba.
    }
  }

  return EstadoDrive(
    carpetasCreadas: carpetasCreadas,
    primeraSincronizacionCompleta: settings.lastCloudSyncAt != null,
  );
});
