import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/services/drive_document_sync_service.dart';
import '../../core/services/google_drive_service.dart';
import '../../models/app_settings.dart';
import '../../providers/assets_provider.dart';
import '../../providers/auth_controller.dart';
import '../../providers/expenses_provider.dart';
import '../../providers/invoice_provider.dart';
import '../../providers/estado_drive_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/sync_provider.dart';
import '../../services/google_auth_service.dart';
import '../../services/platform_auth_service.dart';
import '../../services/supabase_service.dart';
import '../../core/services/estado_tutorial.dart';
import '../../core/theme/app_theme_colors.dart';
import '../../widgets/tutorial/boton_ayuda_tour.dart';
import '../../widgets/tutorial/lanzador_tour.dart';
import '../../widgets/tutorial/tour.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  // Claves del tour por instancia: dos Perfil a la vez (al borrar la cuenta,
  // durante la redirección) compartían una GlobalKey global y reventaba. Una
  // por cada paso de la guía que termina aquí; así cada tour corto señala
  // su propio elemento y no todos lo mismo.
  final _claveTourSincronizacion = GlobalKey();
  final _claveTourGoogle = GlobalKey();
  final _claveTourDrive = GlobalKey();
  final _claveTourDatosFiscales = GlobalKey();

  final _driveSearchController = TextEditingController();
  List<DriveFolderResult> _driveFolderResults = [];
  bool _driveBusy = false;
  String _driveProgressLabel = '';
  double? _driveProgressValue;
  bool _driveConnectionError = false;
  bool _calendarBusy = false;
  bool _calendarError = false;
  Future<DriveConnectionCheck>? _driveConnectionFuture;
  String? _driveConnectionKey;

  @override
  void initState() {
    super.initState();
    DriveDocumentSyncService.instance.progress.addListener(
      _handleDriveProgress,
    );
  }

  @override
  void dispose() {
    DriveDocumentSyncService.instance.progress.removeListener(
      _handleDriveProgress,
    );
    _driveSearchController.dispose();
    super.dispose();
  }

  void _handleDriveProgress() {
    if (!mounted) return;
    final snapshot = DriveDocumentSyncService.instance.progress.value;
    setState(() {
      _driveBusy = snapshot.active;
      _driveProgressLabel = snapshot.label;
      _driveProgressValue = snapshot.progress;
    });
  }

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(settingsProvider);
    final googleAuth = ref.watch(googleAuthProvider);
    final mediaQuery = MediaQuery.of(context);
    final keyboardInset = mediaQuery.viewInsets.bottom;
    final bottomSafeArea = mediaQuery.padding.bottom;
    final bottomPadding =
        (keyboardInset > 0 ? keyboardInset : bottomSafeArea) +
        kBottomNavigationBarHeight +
        24;

    final pantalla = Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        title: const Text('Perfil'),
        actions: [
          BotonAyudaTour(
            tour: Tour.perfil,
            pasos: () => pasosDePerfil(
              sincronizacion: _claveTourSincronizacion,
              google: _claveTourGoogle,
              drive: _claveTourDrive,
              datosFiscales: _claveTourDatosFiscales,
            ),
          ),
        ],
      ),
      body: settingsAsync.when(
        data: (settings) {
          return SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 980;
                return ListView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPadding),
                  children: [
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1080),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildProfileHeaderCard(settings),
                            const SizedBox(height: 12),
                            KeyedSubtree(
                              key: _claveTourSincronizacion,
                              child: const _SyncSection(),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'Conexiones',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 8),
                            _buildServiceCards(settings, googleAuth, wide),
                            if (!googleAuth.isSignedIn) ...[
                              const SizedBox(height: 12),
                              _buildCloudLimitedCard(),
                            ],
                            const SizedBox(height: 12),
                            _buildAccountSecurityCard(),
                            const SizedBox(height: 12),
                            BillingFormCard(
                              settings: settings,
                              onSaved: _saveBilling,
                              tituloKey: _claveTourDatosFiscales,
                            ),
                            const SizedBox(height: 32),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
      ),
    );

    return TourPorEncargo.varios(
      // Cada paso de la guía que acaba en Perfil pide su propio tour corto:
      // así el paso 1 señala Google, el 2 la tarjeta de Drive, el 3 el estado
      // de sincronización y el 4 los datos de facturación, en vez de pintar
      // los cuatro los mismos pasos del tour completo.
      tours: {
        Tour.perfil: () => pasosDePerfil(
          sincronizacion: _claveTourSincronizacion,
          google: _claveTourGoogle,
          drive: _claveTourDrive,
          datosFiscales: _claveTourDatosFiscales,
        ),
        Tour.perfilGoogle: () => pasosDePerfilGoogle(google: _claveTourGoogle),
        Tour.perfilCarpetas: () => pasosDePerfilCarpetas(drive: _claveTourDrive),
        Tour.perfilSincronizacion: () => pasosDePerfilSincronizacion(
          sincronizacion: _claveTourSincronizacion,
        ),
        Tour.perfilDatosFacturacion: () => pasosDePerfilDatosFacturacion(
          datosFiscales: _claveTourDatosFiscales,
        ),
      },
      listo: settingsAsync.hasValue,
      child: pantalla,
    );
  }

  Widget _buildProfileHeaderCard(AppSettings settings) {
    final sync = ref.watch(syncProvider);
    final name = settings.emisorNombre.trim().isEmpty
        ? 'MisBolos'
        : settings.emisorNombre.trim();
    final mail =
        SupabaseService.instance.userEmail ?? settings.emisorEmail.trim();
    final hasCloud = SupabaseService.instance.isAuthenticated;
    final syncText = switch (sync.status) {
      SyncStatus.syncing => 'Sincronizando cambios…',
      SyncStatus.error => 'No se pudieron sincronizar algunos datos',
      SyncStatus.success => 'Todo actualizado',
      SyncStatus.idle =>
        hasCloud ? 'Sincronización activa' : 'Sin conexión en nube',
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 28,
              backgroundColor: Theme.of(context).colorScheme.primaryContainer,
              backgroundImage: settings.logoPath.isNotEmpty
                  ? FileImage(File(settings.logoPath))
                  : null,
              child: settings.logoPath.isEmpty
                  ? const Icon(Icons.person_outline, size: 30)
                  : null,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (mail.isNotEmpty)
                    Text(
                      mail,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: context.colors.textSecondary,
                      ),
                    ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        sync.status == SyncStatus.error
                            ? Icons.error_outline
                            : sync.status == SyncStatus.syncing
                            ? Icons.sync
                            : Icons.check_circle,
                        size: 16,
                        color: sync.status == SyncStatus.error
                            ? context.colors.error
                            : sync.status == SyncStatus.syncing
                            ? context.colors.warning
                            : context.colors.success,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          syncText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: sync.status == SyncStatus.error
                                ? context.colors.error
                                : sync.status == SyncStatus.syncing
                                ? context.colors.warning
                                : context.colors.success,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (sync.lastSync != null)
                    Text(
                      'Última sincronización ${_formatDate(sync.lastSync!)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.colors.textMuted,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildServiceCards(
    AppSettings settings,
    GoogleAuthState googleAuth,
    bool wide,
  ) {
    final driveState = _driveState(settings, googleAuth);
    final calendarState = _calendarState(googleAuth);
    final driveConnectionFuture = _getDriveConnectionFuture(
      settings,
      googleAuth,
    );
    final cards = [
      _serviceStatusCard(
        clave: _claveTourGoogle,
        title: 'Cuenta Google',
        icon: Icons.account_circle_outlined,
        status: googleAuth.isSignedIn ? 'Conectada' : 'No conectada',
        subtitle: googleAuth.isSignedIn
            ? (googleAuth.email ?? 'Cuenta Google conectada')
            : 'Conecta Google para Drive y Calendar.',
        tone: googleAuth.isSignedIn ? _ServiceTone.ready : _ServiceTone.neutral,
        onTap: () => googleAuth.isSignedIn
            ? _showGoogleAccountSheet(googleAuth)
            : ref.read(googleAuthProvider.notifier).signIn(),
      ),
      FutureBuilder<DriveConnectionCheck>(
        future: driveConnectionFuture,
        builder: (context, snapshot) {
          final check = snapshot.data;
          final effectiveState = check == null
              ? driveState
              : _driveStateFromConnection(check.status);
          return _serviceStatusCard(
            clave: _claveTourDrive,
            title: 'Google Drive',
            icon: Icons.add_to_drive_outlined,
            status: check == null
                ? _driveStatusText(driveState)
                : _driveStatusText(effectiveState),
            subtitle:
                check?.message ?? _driveSubtitleText(driveState, settings),
            tone: _driveTone(effectiveState),
            onTap: () => _handleDriveCardTap(effectiveState, settings),
          );
        },
      ),
      _serviceStatusCard(
        title: 'Google Calendar',
        icon: Icons.calendar_month_outlined,
        status: _calendarStatusText(calendarState),
        subtitle: _calendarSubtitleText(calendarState),
        tone: _calendarTone(calendarState),
        onTap: () => _handleCalendarCardTap(calendarState, googleAuth),
      ),
    ];

    if (wide) {
      return Row(
        children: [
          Expanded(child: cards[0]),
          const SizedBox(width: 8),
          Expanded(child: cards[1]),
          const SizedBox(width: 8),
          Expanded(child: cards[2]),
        ],
      );
    }
    return Column(
      children: [
        cards[0],
        const SizedBox(height: 8),
        cards[1],
        const SizedBox(height: 8),
        cards[2],
      ],
    );
  }

  Future<DriveConnectionCheck> _getDriveConnectionFuture(
    AppSettings settings,
    GoogleAuthState googleAuth,
  ) {
    final key = [
      googleAuth.isSignedIn,
      googleAuth.email ?? '',
      settings.driveConnected,
      settings.driveRootFolderId ?? '',
      settings.driveRootFolderName ?? '',
    ].join('|');
    if (_driveConnectionFuture == null || _driveConnectionKey != key) {
      _driveConnectionKey = key;
      _driveConnectionFuture = GoogleDriveService.instance
          .checkDriveConnectionStatus();
    }
    return _driveConnectionFuture!;
  }

  void _refreshDriveConnectionStatus() {
    _driveConnectionKey = null;
    _driveConnectionFuture = null;
  }

  Widget _serviceStatusCard({
    Key? clave,
    required String title,
    required IconData icon,
    required String status,
    required String subtitle,
    required _ServiceTone tone,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    final toneColor = switch (tone) {
      _ServiceTone.ready => context.colors.success,
      _ServiceTone.warning => context.colors.warning,
      _ServiceTone.error => context.colors.error,
      _ServiceTone.syncing => cs.primary,
      _ServiceTone.neutral => context.colors.textMuted,
    };
    return TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 260),
      tween: Tween(begin: 0, end: 1),
      curve: Curves.easeOutCubic,
      builder: (context, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(0, 6 * (1 - v)),
          child: child,
        ),
      ),
      child: Card(
        key: clave,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(icon, size: 20, color: toneColor),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        status,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: toneColor,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          color: context.colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  color: context.colors.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _saveBilling(BillingFormData data) async {
    final current = await ref.read(settingsProvider.future);
    final settings = current.copyWith(
      logoPath: data.logoPath,
      emisorNombre: data.nombre,
      emisorNIF: data.nif,
      emisorDireccion: data.direccion,
      emisorCiudad: data.ciudad,
      emisorProvincia: data.provincia,
      emisorCodigoPostal: data.codigoPostal,
      emisorEmail: data.email,
      emisorTelefono: data.telefono,
      iban: data.iban,
    );

    await ref.read(settingsProvider.notifier).save(settings);
    if (SupabaseService.instance.isAuthenticated) {
      try {
        await SupabaseService.instance.uploadSettings(settings);
        await ref
            .read(settingsProvider.notifier)
            .save(
              settings.copyWith(
                cloudSettingsSignature: SupabaseService.instance
                    .settingsSyncSignature(settings),
              ),
            );
      } catch (_) {}
    }

    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Perfil guardado')));
    }
  }

  Widget _buildCloudLimitedCard() {
    return TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 320),
      tween: Tween(begin: 0, end: 1),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, 10 * (1 - value)),
          child: child,
        ),
      ),
      child: Card(
        color: Theme.of(
          context,
        ).colorScheme.secondaryContainer.withValues(alpha: 0.38),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.cloud_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Funciones cloud limitadas',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Conecta Google para activar sincronización automática, Google Drive y calendario.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton(
                      onPressed: () =>
                          ref.read(googleAuthProvider.notifier).signIn(),
                      child: const Text('Conectar Google'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  _DriveServiceState _driveState(AppSettings settings, GoogleAuthState auth) {
    final hasFolderId = settings.driveRootFolderId?.trim().isNotEmpty ?? false;
    final hasFolderName =
        settings.driveRootFolderName?.trim().isNotEmpty ?? false;
    final folderConfigured = hasFolderId && hasFolderName;
    final googleSignedIn = auth.isSignedIn;
    final driveAuthorized = settings.driveConnected;
    if (_driveBusy) return _DriveServiceState.syncing;
    if (_driveConnectionError) return _DriveServiceState.error;
    if (!googleSignedIn || !driveAuthorized) {
      return _DriveServiceState.disconnected;
    }
    if (!folderConfigured) return _DriveServiceState.connectedUnconfigured;
    return _DriveServiceState.ready;
  }

  _DriveServiceState _driveStateFromConnection(DriveConnectionStatus status) {
    if (_driveBusy) return _DriveServiceState.syncing;
    if (_driveConnectionError) return _DriveServiceState.error;
    switch (status) {
      case DriveConnectionStatus.connected:
        return _DriveServiceState.ready;
      case DriveConnectionStatus.missingFolder:
      case DriveConnectionStatus.googleConnectedNoDrive:
      case DriveConnectionStatus.permissionMissing:
      case DriveConnectionStatus.folderNotAccessible:
        return _DriveServiceState.connectedUnconfigured;
      case DriveConnectionStatus.disconnected:
        return _DriveServiceState.disconnected;
      case DriveConnectionStatus.error:
        return _DriveServiceState.error;
    }
  }

  _CalendarServiceState _calendarState(GoogleAuthState auth) {
    if (_calendarBusy) return _CalendarServiceState.syncing;
    if (_calendarError) return _CalendarServiceState.error;
    if (!auth.isSignedIn) return _CalendarServiceState.disconnected;
    if (!auth.calendarConnected) {
      return _CalendarServiceState.connectedUnconfigured;
    }
    return _CalendarServiceState.ready;
  }

  String _driveStatusText(_DriveServiceState state) => switch (state) {
    _DriveServiceState.disconnected => 'No conectado',
    _DriveServiceState.connectedUnconfigured => 'Configuración pendiente',
    _DriveServiceState.ready => 'Listo',
    _DriveServiceState.syncing => 'Sincronizando…',
    _DriveServiceState.error => 'Error de conexión',
  };

  String _driveSubtitleText(_DriveServiceState state, AppSettings settings) {
    switch (state) {
      case _DriveServiceState.disconnected:
        return 'Conecta Drive para sincronizar documentos.';
      case _DriveServiceState.connectedUnconfigured:
        return 'Selecciona una carpeta para guardar documentos y sincronizar archivos.';
      case _DriveServiceState.ready:
        return 'Sincronización de documentos activa.';
      case _DriveServiceState.syncing:
        return _driveProgressLabel.isNotEmpty
            ? _driveProgressLabel
            : 'Aplicando cambios en Google Drive.';
      case _DriveServiceState.error:
        return 'Se requiere volver a conectar Google Drive.';
    }
  }

  _ServiceTone _driveTone(_DriveServiceState state) => switch (state) {
    _DriveServiceState.disconnected => _ServiceTone.neutral,
    _DriveServiceState.connectedUnconfigured => _ServiceTone.warning,
    _DriveServiceState.ready => _ServiceTone.ready,
    _DriveServiceState.syncing => _ServiceTone.syncing,
    _DriveServiceState.error => _ServiceTone.error,
  };

  String _calendarStatusText(_CalendarServiceState state) => switch (state) {
    _CalendarServiceState.disconnected => 'No conectado',
    _CalendarServiceState.connectedUnconfigured => 'Configuración pendiente',
    _CalendarServiceState.ready => 'Listo',
    _CalendarServiceState.syncing => 'Sincronizando…',
    _CalendarServiceState.error => 'Error de conexión',
  };

  String _calendarSubtitleText(_CalendarServiceState state) {
    switch (state) {
      case _CalendarServiceState.disconnected:
        return 'Conecta Calendar para sincronizar tu agenda de bolos.';
      case _CalendarServiceState.connectedUnconfigured:
        return 'Completa la conexión para activar la sincronización.';
      case _CalendarServiceState.ready:
        return 'Sincronización de agenda activa.';
      case _CalendarServiceState.syncing:
        return 'Aplicando cambios en Google Calendar.';
      case _CalendarServiceState.error:
        return 'Se requiere volver a conectar Google Calendar.';
    }
  }

  _ServiceTone _calendarTone(_CalendarServiceState state) => switch (state) {
    _CalendarServiceState.disconnected => _ServiceTone.neutral,
    _CalendarServiceState.connectedUnconfigured => _ServiceTone.warning,
    _CalendarServiceState.ready => _ServiceTone.ready,
    _CalendarServiceState.syncing => _ServiceTone.syncing,
    _CalendarServiceState.error => _ServiceTone.error,
  };

  Future<void> _handleDriveCardTap(
    _DriveServiceState state,
    AppSettings settings,
  ) async {
    switch (state) {
      case _DriveServiceState.disconnected:
        await _connectDrive();
        break;
      case _DriveServiceState.connectedUnconfigured:
        _showDrivePanel();
        break;
      case _DriveServiceState.error:
        await _connectDrive();
        break;
      case _DriveServiceState.ready:
      case _DriveServiceState.syncing:
        _showDrivePanel();
        break;
    }
  }

  Future<void> _handleCalendarCardTap(
    _CalendarServiceState state,
    GoogleAuthState auth,
  ) async {
    switch (state) {
      case _CalendarServiceState.disconnected:
        await _runCalendarAction(() async {
          final ok = await ref.read(googleAuthProvider.notifier).signIn();
          if (!ok) {
            throw Exception('No se pudo iniciar sesión con Google.');
          }
        }, successMessage: 'Cuenta Google conectada');
        break;
      case _CalendarServiceState.connectedUnconfigured:
      case _CalendarServiceState.error:
        await _runCalendarAction(() async {
          final ok = await ref
              .read(googleAuthProvider.notifier)
              .connectCalendarOnly();
          if (!ok) {
            throw Exception('No se pudo completar la conexión de Calendar.');
          }
        }, successMessage: 'Google Calendar conectado');
        break;
      case _CalendarServiceState.ready:
      case _CalendarServiceState.syncing:
        _showCalendarPanel(auth);
        break;
    }
  }

  void _showGoogleAccountSheet(GoogleAuthState auth) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.88,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: Column(
              children: [
                _buildSheetHeader(
                  context,
                  title: 'Cuenta Google',
                  subtitle: 'Acceso y conexión',
                ),
                const SizedBox(height: 10),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(auth.email ?? 'Cuenta conectada'),
                        const SizedBox(height: 14),
                        OutlinedButton(
                          onPressed: () {
                            Navigator.of(context).pop();
                            ref.read(googleAuthProvider.notifier).signOut();
                          },
                          child: const Text('Desconectar Google'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showDrivePanel() {
    if (ref.read(settingsProvider).valueOrNull == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      // Con Consumer, el panel se entera de que la conexión ha terminado.
      // Sin él se quedaba con los ajustes de cuando se abrió y enseñaba
      // «Drive no conectado» junto a «Cuenta conectada».
      builder: (context) => Consumer(
        builder: (context, ref, _) {
          final settings = ref.watch(settingsProvider).valueOrNull;
          if (settings == null) {
            return const SizedBox(
              height: 160,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(context).size.height * 0.88,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                child: Column(
                  children: [
                    _buildSheetHeader(
                      context,
                      title: 'Google Drive',
                      subtitle: 'Configuración y diagnóstico',
                    ),
                    const SizedBox(height: 10),
                    _buildGoogleDriveSection(settings),
                    const SizedBox(height: 10),
                    _buildDriveHelpSection(),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _showCalendarPanel(GoogleAuthState auth) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.88,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: Column(
              children: [
                _buildSheetHeader(
                  context,
                  title: 'Google Calendar',
                  subtitle: 'Sincronización de agenda',
                ),
                const SizedBox(height: 10),
                _buildCalendarSection(auth),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSheetHeader(
    BuildContext context, {
    required String title,
    required String subtitle,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAccountSecurityCard() {
    final user = SupabaseService.instance.currentUser;
    final identities = user?.identities ?? const <UserIdentity>[];
    final hasGoogle = identities.any((i) => i.provider == 'google');
    final hasEmailPassword = identities.any((i) => i.provider == 'email');
    final method = hasGoogle && hasEmailPassword
        ? 'Google + contraseña'
        : hasGoogle
        ? 'Google'
        : 'Email y contraseña';
    final passwordConfigured = hasEmailPassword;
    final email = user?.email ?? 'Sin email';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Cuenta',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Text('Email: $email'),
            const SizedBox(height: 4),
            Text('Método de acceso: $method'),
            const SizedBox(height: 4),
            Text(
              'Contraseña: ${passwordConfigured ? 'Configurada' : 'No configurada'}',
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: _sendPasswordSetupOrReset,
                  child: Text(
                    passwordConfigured
                        ? 'Cambiar contraseña'
                        : 'Crear contraseña',
                  ),
                ),
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    foregroundColor: context.colors.error,
                  ),
                  onPressed: _confirmDeleteAccount,
                  child: const Text('Eliminar cuenta'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _sendPasswordSetupOrReset() async {
    try {
      await SupabaseService.instance.requestCreateOrResetPassword();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Te hemos enviado un enlace para crear o cambiar tu contraseña.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error enviando email: $e')));
    }
  }

  Future<void> _confirmDeleteAccount() async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar cuenta'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Se eliminarán tus datos sincronizados, facturas, clientes, gastos, inversiones y configuración de esta cuenta. Esta acción no se puede deshacer.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              decoration: const InputDecoration(labelText: 'Escribe ELIMINAR'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(ctx).pop(controller.text.trim() == 'ELIMINAR'),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (confirmed != true) return;

    try {
      await SupabaseService.instance.deleteCurrentAccount();
      await ref.read(authControllerProvider.notifier).signOut();
      if (!mounted) return;
      context.go('/login');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'No se pudo eliminar la cuenta. Verifica la Edge Function delete-user-account. Error: $e',
          ),
        ),
      );
    }
  }

  Widget _buildDriveHelpSection() {
    Widget item(String title, String desc) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: RichText(
          text: TextSpan(
            style: TextStyle(fontSize: 13, color: context.colors.textSecondary),
            children: [
              TextSpan(
                text: '$title: ',
                style: TextStyle(
                  color: context.colors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              TextSpan(text: desc),
            ],
          ),
        ),
      );
    }

    return Card(
      color: context.colors.accentSoftBg.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.info_outline, size: 16),
                SizedBox(width: 6),
                Text(
                  'Ayuda rápida (Drive)',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 8),
            item(
              'Reintentar válidos',
              'vuelve a intentar subir archivos que fallaron por red o permisos.',
            ),
            item(
              'Limpiar inválidos',
              'elimina pendientes imposibles de subir (archivo ya no existe o ruta rota).',
            ),
            item(
              'Reparar facturas Drive',
              'regenera PDFs de facturas para poder subirlos de nuevo.',
            ),
            item(
              'Adjuntos rotos',
              'lista de documentos que faltan o ya no están disponibles en este dispositivo.',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCalendarSection(GoogleAuthState auth) {
    final connected = auth.calendarConnected;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Google Calendar',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              connected
                  ? 'Calendario conectado'
                  : 'Sincronización de calendario no conectada',
              style: TextStyle(color: context.colors.textSecondary),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!connected)
                  ElevatedButton.icon(
                    onPressed: () => ref
                        .read(googleAuthProvider.notifier)
                        .connectCalendarOnly(),
                    icon: const Icon(Icons.calendar_month),
                    label: const Text('Conectar Calendar'),
                  )
                else
                  OutlinedButton.icon(
                    onPressed: () =>
                        ref.read(googleAuthProvider.notifier).signOut(),
                    icon: const Icon(Icons.link_off),
                    label: const Text('Desconectar Calendar'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGoogleDriveSection(AppSettings settings) {
    final googleAuth = ref.watch(googleAuthProvider);
    final connected = settings.driveConnected;
    final hasFolder =
        (settings.driveRootFolderId?.trim().isNotEmpty ?? false) &&
        (settings.driveRootFolderName?.trim().isNotEmpty ?? false);
    final driveReady = connected && hasFolder;
    final rootName = settings.driveRootFolderName;
    final rootId = settings.driveRootFolderId;
    final accountLabel = _driveAccountLabel(settings);
    final hasDriveAccount =
        settings.driveAccountEmail?.trim().isNotEmpty == true ||
        settings.driveAccountName?.trim().isNotEmpty == true;
    final statusLabel = driveReady
        ? 'Drive listo'
        : hasFolder || hasDriveAccount
        ? 'Requiere configuración'
        : 'Drive no conectado';
    final statusBg = !driveReady && !hasFolder && !hasDriveAccount
        ? context.colors.errorBg
        : driveReady
        ? context.colors.successBg
        : context.colors.warningBg;
    final statusFg = !driveReady && !hasFolder && !hasDriveAccount
        ? context.colors.error
        : driveReady
        ? context.colors.success
        : context.colors.warning;
    final statusIcon = !driveReady && !hasFolder && !hasDriveAccount
        ? Icons.error_outline
        : driveReady
        ? Icons.check_circle
        : Icons.warning_amber_rounded;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  connected ? Icons.add_to_drive : Icons.add_to_drive_outlined,
                  color: connected
                      ? context.colors.success
                      : context.colors.accentSoft,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Google Drive',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        'Estado de cuenta y carpeta de trabajo',
                        style: TextStyle(
                          fontSize: 13,
                          color: context.colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_driveBusy)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            if (_driveBusy) ...[
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: _driveProgressValue,
                minHeight: 6,
                borderRadius: BorderRadius.circular(6),
              ),
              const SizedBox(height: 6),
              Text(
                (_driveProgressLabel.isEmpty
                        ? 'Procesando en Google Drive...'
                        : _driveProgressLabel) +
                    (_driveProgressValue != null
                        ? ' · ${(_driveProgressValue! * 100).toStringAsFixed(0)}%'
                        : ''),
                style: TextStyle(
                  fontSize: 12,
                  color: context.colors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: statusBg,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(statusIcon, size: 18, color: statusFg),
                  const SizedBox(width: 8),
                  Text(
                    statusLabel,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: statusFg,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            FutureBuilder<DriveConnectionCheck>(
              future: _getDriveConnectionFuture(settings, googleAuth),
              builder: (context, snapshot) {
                final check = snapshot.data;
                if (check == null) {
                  return Text(
                    'Diagnosticando conexión de Drive...',
                    style: TextStyle(
                      fontSize: 12,
                      color: context.colors.textSecondary,
                    ),
                  );
                }
                return Text(
                  check.message,
                  style: TextStyle(
                    fontSize: 12,
                    color: check.isConnected
                        ? context.colors.success
                        : context.colors.warning,
                    fontWeight: FontWeight.w600,
                  ),
                );
              },
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: context.colors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        connected
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        size: 18,
                        color: connected
                            ? context.colors.success
                            : context.colors.textMuted,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        connected ? 'Cuenta conectada' : 'Cuenta no conectada',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: connected
                              ? context.colors.success
                              : context.colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    connected || hasDriveAccount
                        ? accountLabel
                        : 'Conecta Google Drive para activar la sincronización documental.',
                    style: TextStyle(
                      fontSize: 12,
                      color: context.colors.textSecondary,
                    ),
                  ),
                  if (settings.lastDriveSyncAt != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Última subida: ${_formatDate(settings.lastDriveSyncAt!)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.colors.textSecondary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (!connected)
                        ElevatedButton.icon(
                          onPressed: _driveBusy ? null : _connectDrive,
                          icon: const Icon(Icons.login),
                          label: const Text('Conectar Google Drive'),
                        )
                      else ...[
                        OutlinedButton.icon(
                          onPressed: _driveBusy ? null : _connectDrive,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Reconectar cuenta'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _driveBusy ? null : _disconnectDrive,
                          icon: const Icon(Icons.logout),
                          label: const Text('Desconectar Drive'),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: context.colors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        hasFolder
                            ? Icons.check_circle
                            : Icons.warning_amber_rounded,
                        size: 18,
                        color: hasFolder
                            ? context.colors.success
                            : context.colors.warning,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        hasFolder
                            ? 'Carpeta seleccionada'
                            : 'Carpeta no seleccionada',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: hasFolder
                              ? context.colors.success
                              : context.colors.warning,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (hasFolder) ...[
                    Text(
                      rootName!,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ] else
                    Text(
                      'Selecciona dónde guardar facturas, gastos e inversiones.',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.colors.textSecondary,
                      ),
                    ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (!hasFolder) ...[
                        ElevatedButton.icon(
                          onPressed: _driveBusy
                              ? null
                              : () => _runDriveAction(
                                  () async {
                                    final setup = await GoogleDriveService
                                        .instance
                                        .setupWorkspace();
                                    if (!setup.ready) {
                                      throw Exception(
                                        setup.message ??
                                            'No se pudo crear carpeta automática.',
                                      );
                                    }
                                    ref.invalidate(settingsProvider);
                                  },
                                  progressLabel: 'Creando carpeta MisBolos...',
                                  successMessage: 'Carpeta MisBolos creada',
                                  errorPrefix:
                                      'No se pudo crear carpeta MisBolos',
                                ),
                          icon: const Icon(Icons.create_new_folder_outlined),
                          label: const Text('Crear carpeta MisBolos'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _driveBusy ? null : _searchDriveFolders,
                          icon: const Icon(Icons.folder_open),
                          label: const Text('Elegir carpeta existente'),
                        ),
                      ] else
                        ElevatedButton.icon(
                          onPressed: _driveBusy ? null : _searchDriveFolders,
                          icon: const Icon(Icons.folder_open),
                          label: const Text('Cambiar carpeta'),
                        ),
                      OutlinedButton.icon(
                        onPressed: (!_driveBusy && hasFolder)
                            ? () => _openDriveFolder(rootId!)
                            : null,
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('Ver carpeta'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _driveSearchController,
              decoration: InputDecoration(
                labelText: 'Buscar carpeta',
                hintText: 'MisBolos Test',
                suffixIcon: IconButton(
                  tooltip: 'Buscar',
                  onPressed: _driveBusy ? null : _searchDriveFolders,
                  icon: const Icon(Icons.search),
                ),
                border: const OutlineInputBorder(),
              ),
              onSubmitted: (_) => _searchDriveFolders(),
            ),
            if (_driveFolderResults.isNotEmpty) ...[
              const SizedBox(height: 8),
              ..._driveFolderResults.map(
                (folder) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(folder.name),
                  subtitle: Text(
                    folder.id,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: TextButton(
                    onPressed: _driveBusy
                        ? null
                        : () => _selectDriveFolder(folder),
                    child: const Text('Seleccionar'),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  onPressed: (!_driveBusy && driveReady)
                      ? _createDriveStructure
                      : null,
                  icon: const Icon(Icons.create_new_folder_outlined),
                  label: const Text('Crear estructura'),
                ),
                OutlinedButton.icon(
                  onPressed: (!_driveBusy && driveReady)
                      ? _uploadDocumentsToDrive
                      : null,
                  icon: const Icon(Icons.upload_file_outlined),
                  label: const Text('Subir documentos a Drive'),
                ),
                OutlinedButton.icon(
                  onPressed: (!_driveBusy && driveReady)
                      ? _syncDriveDocuments
                      : null,
                  icon: const Icon(Icons.cloud_sync_outlined),
                  label: const Text('Sincronizar documentos'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Configuración avanzada'),
              subtitle: const Text('Reparación, reintentos y diagnóstico'),
              childrenPadding: const EdgeInsets.only(bottom: 8),
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: (!_driveBusy && driveReady)
                          ? _retryPendingDriveSync
                          : null,
                      icon: const Icon(Icons.refresh_outlined),
                      label: const Text('Reintentar subidas pendientes'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _driveBusy ? null : _diagnoseDriveConnection,
                      icon: const Icon(Icons.health_and_safety_outlined),
                      label: const Text('Diagnosticar conexión'),
                    ),
                    OutlinedButton.icon(
                      onPressed: (!_driveBusy && driveReady)
                          ? _clearInvalidDrivePending
                          : null,
                      icon: const Icon(Icons.cleaning_services_outlined),
                      label: const Text('Limpiar inválidos'),
                    ),
                    OutlinedButton.icon(
                      onPressed: (!_driveBusy && driveReady)
                          ? _repairLegacyAttachments
                          : null,
                      icon: const Icon(Icons.build_circle_outlined),
                      label: const Text('Reparar adjuntos'),
                    ),
                    OutlinedButton.icon(
                      onPressed: (!_driveBusy && driveReady)
                          ? _repairPendingInvoiceDrivePdfs
                          : null,
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('Reparar facturas Drive'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => context.push('/attachments/broken'),
                      icon: const Icon(Icons.broken_image_outlined),
                      label: const Text('Adjuntos rotos'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                FutureBuilder<DriveQueueSummary>(
                  future: DriveDocumentSyncService.instance.getQueueSummary(),
                  builder: (context, snapshot) {
                    final s = snapshot.data ?? const DriveQueueSummary();
                    return Text(
                      s.totalPending > 0
                          ? 'Pendientes Drive válidos: ${s.totalPending} · facturas ${s.invoicePending} · gastos ${s.expensePending} · inversiones ${s.assetPending} · retryables ${s.retryable}'
                          : 'Sin pendientes en cola de Drive',
                      style: TextStyle(
                        fontSize: 12,
                        color: s.totalPending > 0
                            ? context.colors.warning
                            : context.colors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    );
                  },
                ),
                FutureBuilder<DriveQueueSummary>(
                  future: DriveDocumentSyncService.instance.getQueueSummary(),
                  builder: (context, snapshot) {
                    final s = snapshot.data ?? const DriveQueueSummary();
                    if (s.invalidMissingFile == 0 && s.invalidDevicePath == 0) {
                      return const SizedBox.shrink();
                    }
                    return Text(
                      'Adjuntos rotos: ${s.invalidMissingFile + s.invalidDevicePath} · no encontrado ${s.invalidMissingFile} · otro dispositivo ${s.invalidDevicePath}',
                      style: TextStyle(
                        fontSize: 11,
                        color: context.colors.textSecondary,
                      ),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'La app solo creará o reutilizará carpetas dentro de la carpeta seleccionada. No borra, mueve ni renombra archivos.',
              style: TextStyle(
                fontSize: 12,
                color: context.colors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _driveAccountLabel(AppSettings settings) {
    final email = settings.driveAccountEmail;
    final name = settings.driveAccountName;
    if (name?.isNotEmpty == true && email?.isNotEmpty == true) {
      return '$name · $email';
    }
    if (email?.isNotEmpty == true) return email!;
    if (name?.isNotEmpty == true) return name!;
    return 'Sin cuenta conectada';
  }

  Future<void> _connectDrive() async {
    await _runDriveAction(
      () async {
        await GoogleDriveService.instance.signIn();
        final setup = await GoogleDriveService.instance.setupWorkspace();
        await DriveDocumentSyncService.instance.processPendingUploads(
          reason: 'drive_connected',
        );
        // Los ajustes han cambiado y el diagnóstico anterior ya no vale.
        ref.invalidate(settingsProvider);
        ref.invalidate(estadoDriveProvider);
        _refreshDriveConnectionStatus();
        if (!mounted) return;
        if (!setup.ready) {
          _showDriveMessage(
            'Selecciona una carpeta manualmente para completar la '
            'configuración de Drive.',
          );
        } else if (!setup.estructuraCompleta) {
          // Drive está conectado: lo que falló fue alguna carpeta.
          _showDriveMessage(setup.message ?? 'Drive conectado');
        }
      },
      progressLabel: 'Conectando Google Drive y preparando espacio...',
      successMessage: 'Drive listo',
      errorPrefix: 'No se pudo conectar con Google Drive',
    );
  }

  Future<void> _disconnectDrive() async {
    await _runDriveAction(
      () async {
        await GoogleDriveService.instance.signOut();
        _driveFolderResults = [];
        ref.invalidate(settingsProvider);
      },
      progressLabel: 'Desconectando Google Drive...',
      successMessage: 'Google Drive desconectado',
      errorPrefix: 'No se pudo desconectar Google Drive',
    );
  }

  Future<void> _searchDriveFolders() async {
    await _runDriveAction(
      () async {
        final results = await GoogleDriveService.instance.searchFoldersByName(
          _driveSearchController.text,
        );
        setState(() => _driveFolderResults = results);
        if (results.isEmpty) {
          throw Exception('No se encontraron carpetas con ese nombre.');
        }
      },
      progressLabel: 'Buscando carpetas en Drive...',
      successMessage: 'Carpetas encontradas',
      errorPrefix: 'No se pudo buscar la carpeta',
    );
  }

  Future<void> _selectDriveFolder(DriveFolderResult folder) async {
    await _runDriveAction(
      () async {
        await GoogleDriveService.instance.selectRootFolder(folder);
        await DriveDocumentSyncService.instance.processPendingUploads(
          reason: 'drive_folder_selected',
        );
        ref.invalidate(settingsProvider);
      },
      progressLabel: 'Guardando carpeta seleccionada...',
      successMessage: 'Carpeta de trabajo seleccionada',
      errorPrefix: 'No se pudo seleccionar la carpeta',
    );
  }

  Future<void> _createDriveStructure() async {
    await _runDriveAction(
      () async {
        final result = await DriveDocumentSyncService.instance
            .createStructureForExistingDocuments(
              reason: 'manual_create_structure',
            );
        debugPrint(
          '[DRIVE][STRUCTURE] requested_from_profile years=${result.years.join(', ')}',
        );
        ref.invalidate(estadoDriveProvider);
        await _avisarCarpetasCreadas();
      },
      alFallar: _ofrecerRecuperarCarpeta,
      progressLabel: 'Creando carpetas en tu Drive…',
      errorPrefix: 'No se pudo crear la estructura de Drive',
    );
  }

  Future<void> _openDriveFolder(String folderId) async {
    // Sin pasar por _runDriveAction: su guardia `if (_driveBusy) return` no
    // dice nada, y entonces el botón parecía que no hacía nada.
    try {
      final revision = await GoogleDriveService.instance.revisarRaiz();
      if (!revision.sePuedeUsar) {
        if (mounted) await _ofrecerRecuperarCarpeta(revision);
        return;
      }
      await GoogleDriveService.instance.openFolder(folderId);
    } catch (e) {
      if (mounted) {
        _showDriveMessage('No se pudo abrir la carpeta de Drive: $e');
      }
    }
  }

  /// La carpeta de trabajo ya no sirve: se le ofrece al usuario rehacerla.
  Future<void> _ofrecerRecuperarCarpeta(RevisionRaizDrive revision) async {
    final eleccion = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('No encuentro tu carpeta de Drive'),
        content: Text(
          '${revision.mensaje}\n\nPuedes crear otra con el mismo nombre o '
          'elegir una carpeta que ya tengas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Ahora no'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'elegir'),
            child: const Text('Elegir otra carpeta'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, 'crear'),
            child: const Text('Crear carpeta MisBolos de nuevo'),
          ),
        ],
      ),
    );
    if (!mounted || eleccion == null) return;

    if (eleccion == 'crear') {
      await _runDriveAction(
        () async {
          final setup = await GoogleDriveService.instance.setupWorkspace();
          ref.invalidate(settingsProvider);
          ref.invalidate(estadoDriveProvider);
          _refreshDriveConnectionStatus();
          if (!setup.ready) {
            throw Exception(setup.message ?? 'No se pudo crear la carpeta.');
          }
        },
        progressLabel: 'Creando la carpeta de MisBolos…',
        successMessage: 'Carpeta de MisBolos creada de nuevo',
        errorPrefix: 'No se pudo crear la carpeta',
      );
      return;
    }
    _showDrivePanel();
  }

  Future<void> _syncDriveDocuments() async {
    final settings = await ref.read(settingsProvider.future);
    final isReady =
        settings.driveConnected &&
        (settings.driveRootFolderId?.trim().isNotEmpty ?? false);
    if (!isReady) {
      _showDriveMessage(
        'Conecta Google Drive y selecciona una carpeta antes de sincronizar.',
      );
      return;
    }
    await _runDriveAction(
      () async {
        final result = await DriveDocumentSyncService.instance
            .syncExistingDocuments(reason: 'drive_sync');
        ref.invalidate(settingsProvider);
        ref.invalidate(invoicesProvider);
        ref.invalidate(expensesProvider);
        ref.invalidate(assetsProvider);
        _showDriveMessage(
          'Documentos sincronizados: ${result.uploaded} subidos/actualizados, '
          '${result.skipped} omitidos, ${result.failed} pendientes.',
        );
      },
      progressLabel: 'Sincronizando documentos con Drive...',
      errorPrefix: 'No se pudo sincronizar documentos',
    );
  }

  Future<void> _uploadDocumentsToDrive() async {
    final settings = await ref.read(settingsProvider.future);
    final isReady =
        settings.driveConnected &&
        (settings.driveRootFolderId?.trim().isNotEmpty ?? false);
    if (!isReady) {
      _showDriveMessage(
        'Conecta Google Drive y selecciona una carpeta antes de subir documentos.',
      );
      return;
    }
    await _runDriveAction(
      () async {
        final result = await DriveDocumentSyncService.instance
            .uploadAllDocumentsToDrive(reason: 'drive_full_upload');
        ref.invalidate(settingsProvider);
        ref.invalidate(invoicesProvider);
        ref.invalidate(expensesProvider);
        ref.invalidate(assetsProvider);
        _showDriveMessage(
          'Subidos ${result.uploaded} · ya existían ${result.alreadyExists} · '
          'faltan localmente ${result.missingLocal} · errores ${result.errors}',
        );
      },
      progressLabel: 'Subiendo documentos a Drive...',
      errorPrefix: 'No se pudieron subir documentos a Drive',
    );
  }

  Future<void> _retryPendingDriveSync() async {
    await _runDriveAction(
      () async {
        final result = await DriveDocumentSyncService.instance
            .retryPendingDriveSync();
        ref.invalidate(settingsProvider);
        ref.invalidate(invoicesProvider);
        ref.invalidate(expensesProvider);
        ref.invalidate(assetsProvider);
        if (!mounted) return;
        final extra = result.recentErrors.isEmpty
            ? ''
            : '\nErrores: ${result.recentErrors.join(' | ')}';
        _showDriveMessage(
          'Reintento Drive: ${result.succeeded} ok, ${result.failed} fallos, '
          '${result.skippedByMaxAttempts} al límite.$extra',
        );
      },
      progressLabel: 'Reintentando pendientes válidos de Drive...',
      errorPrefix: 'No se pudieron reintentar pendientes de Drive',
    );
  }

  Future<void> _diagnoseDriveConnection() async {
    await _runDriveAction(
      () async {
        final status = await GoogleDriveService.instance
            .checkDriveConnectionStatus();
        ref.invalidate(settingsProvider);
        _showDriveMessage(status.message);
      },
      progressLabel: 'Diagnosticando Google Drive...',
      errorPrefix: 'No se pudo diagnosticar Google Drive',
    );
  }

  Future<void> _clearInvalidDrivePending() async {
    await _runDriveAction(
      () async {
        final removed = await DriveDocumentSyncService.instance
            .clearInvalidQueueEntries();
        _showDriveMessage('Pendientes inválidos eliminados: $removed');
      },
      progressLabel: 'Limpiando pendientes inválidos...',
      errorPrefix: 'No se pudieron limpiar pendientes inválidos',
    );
  }

  Future<void> _repairLegacyAttachments() async {
    await _runDriveAction(
      () async {
        final result = await DriveDocumentSyncService.instance
            .repairLegacyAttachmentPaths();
        _showDriveMessage(
          '${result.missing + result.unavailable} adjuntos no disponibles. Revisa adjuntos rotos.',
        );
      },
      progressLabel: 'Reparando adjuntos heredados...',
      errorPrefix: 'No se pudieron reparar adjuntos',
    );
  }

  Future<void> _repairPendingInvoiceDrivePdfs() async {
    await _runDriveAction(
      () async {
        final repaired = await DriveDocumentSyncService.instance
            .repairPendingInvoicePdfs();
        _showDriveMessage('Facturas reparadas para Drive: $repaired');
      },
      progressLabel: 'Regenerando PDFs de facturas pendientes...',
      errorPrefix: 'No se pudieron reparar facturas pendientes',
    );
  }

  Future<void> _runDriveAction(
    Future<void> Function() action, {
    String? progressLabel,
    String? successMessage,
    required String errorPrefix,

    /// Qué hacer si la carpeta de trabajo ya no sirve.
    Future<void> Function(RevisionRaizDrive)? alFallar,
  }) async {
    if (_driveBusy) return;
    setState(() {
      _driveBusy = true;
      _driveProgressLabel = progressLabel ?? 'Procesando en Google Drive...';
    });
    RevisionRaizDrive? revisionFallida;
    try {
      await action();
      _driveConnectionError = false;
      if (mounted && successMessage != null) {
        _showDriveMessage(successMessage);
      }
    } on RaizDriveNoDisponible catch (e) {
      _driveConnectionError = true;
      // Se atiende al final: si se hiciera aquí, _driveBusy seguiría activo
      // y la acción de recuperación se quedaría en nada.
      revisionFallida = e.revision;
      if (mounted && alFallar == null) _showDriveMessage(e.mensaje);
    } catch (e) {
      _driveConnectionError = true;
      if (mounted) {
        _showDriveMessage('$errorPrefix: $e');
      }
    } finally {
      _refreshDriveConnectionStatus();
      if (mounted) {
        setState(() {
          _driveBusy = false;
          _driveProgressLabel = '';
        });
      }
    }

    if (revisionFallida != null && alFallar != null && mounted) {
      await alFallar(revisionFallida);
    }
  }

  Future<void> _runCalendarAction(
    Future<void> Function() action, {
    String? successMessage,
  }) async {
    if (_calendarBusy) return;
    setState(() => _calendarBusy = true);
    try {
      await action();
      _calendarError = false;
      if (mounted && successMessage != null) {
        _showDriveMessage(successMessage);
      }
    } catch (e) {
      _calendarError = true;
      if (mounted) {
        _showDriveMessage('No se pudo conectar Google Calendar: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _calendarBusy = false);
      }
    }
  }

  void _showDriveMessage(String message, {SnackBarAction? accion}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        action: accion,
        // Con acción, Flutter deja el aviso fijo por defecto; aquí tiene que
        // irse solo, con tiempo de sobra para leerlo y pulsar.
        persist: false,
        duration: Duration(seconds: accion == null ? 4 : 8),
      ),
    );
  }

  /// El aviso de que ya están las carpetas, con un atajo para ir a verlas.
  Future<void> _avisarCarpetasCreadas() async {
    final settings = await ref.read(settingsProvider.future);
    final rootFolderId = settings.driveRootFolderId?.trim();
    if (!mounted) return;
    _showDriveMessage(
      'Carpetas listas en tu Drive',
      accion: rootFolderId == null || rootFolderId.isEmpty
          ? null
          : SnackBarAction(
              label: 'Abrir Drive',
              onPressed: () => _openDriveFolder(rootFolderId),
            ),
    );
  }

  String _formatDate(DateTime dt) {
    final local = dt.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$d/$m/$y $hh:$mm';
  }
}

enum _DriveServiceState {
  disconnected,
  connectedUnconfigured,
  ready,
  syncing,
  error,
}

enum _CalendarServiceState {
  disconnected,
  connectedUnconfigured,
  ready,
  syncing,
  error,
}

enum _ServiceTone { neutral, warning, ready, syncing, error }

// ── Google Account Section ──

// ignore: unused_element
class _GoogleSection extends ConsumerWidget {
  final GoogleAuthState auth;
  const _GoogleSection({required this.auth});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!auth.isSignedIn) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Icon(
                Icons.account_circle,
                size: 64,
                color: context.colors.textSecondary,
              ),
              const SizedBox(height: 12),
              const Text(
                'Conexiones de Google',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                'Conecta Calendar para sincronizar bolos y agenda',
                style: TextStyle(
                  fontSize: 13,
                  color: context.colors.textSecondary,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.login),
                  label: const Text('Iniciar sesión con Google'),
                  onPressed: () =>
                      ref.read(googleAuthProvider.notifier).signIn(),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                auth.photoUrl != null
                    ? CircleAvatar(
                        radius: 28,
                        backgroundImage: NetworkImage(auth.photoUrl!),
                      )
                    : const CircleAvatar(
                        radius: 28,
                        child: Icon(Icons.person, size: 28),
                      ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        auth.displayName ?? 'Usuario',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (auth.email != null)
                        Text(
                          auth.email!,
                          style: TextStyle(
                            fontSize: 13,
                            color: context.colors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          // ── Google Calendar ──
          if (auth.calendarConnected)
            ListTile(
              leading: Icon(
                Icons.calendar_month,
                color: context.colors.accentSoft,
              ),
              title: Text('Google Calendar'),
              subtitle: Text('Bolos sincronizados'),
              trailing: Icon(
                Icons.check_circle,
                color: context.colors.success,
                size: 20,
              ),
            )
          else
            ListTile(
              leading: const Icon(Icons.calendar_month, color: Colors.orange),
              title: const Text('Google Calendar'),
              subtitle: const Text('Sin sincronizar · Toca para conectar'),
              trailing: const Icon(
                Icons.warning_amber_rounded,
                color: Colors.orange,
                size: 20,
              ),
              onTap: () =>
                  ref.read(googleAuthProvider.notifier).connectCalendarOnly(),
            ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(
              Icons.info_outline,
              color: context.colors.textSecondary,
            ),
            title: Text('Sesión principal'),
            subtitle: Text(
              'Para salir de MisBolos usa "Cerrar sesión" en Sincronización en la nube.',
            ),
          ),
        ],
      ),
    );
  }
}

// ── Logo Selector ──

@visibleForTesting
class BillingFormData {
  final String logoPath;
  final String nombre;
  final String nif;
  final String email;
  final String telefono;
  final String direccion;
  final String ciudad;
  final String provincia;
  final String codigoPostal;
  final String iban;

  const BillingFormData({
    required this.logoPath,
    required this.nombre,
    required this.nif,
    required this.email,
    required this.telefono,
    required this.direccion,
    required this.ciudad,
    required this.provincia,
    required this.codigoPostal,
    required this.iban,
  });
}

@visibleForTesting
class BillingFormCard extends StatefulWidget {
  final AppSettings settings;
  final Future<void> Function(BillingFormData data) onSaved;

  /// La clave que señala el título del panel para el tour. Va pegada al
  /// texto «Datos de facturación» y no al Card entero: con un objetivo
  /// pequeño, el bocadillo del tour cabe arriba y el botón de guardar
  /// queda fuera del foco.
  final Key? tituloKey;

  const BillingFormCard({
    super.key,
    required this.settings,
    required this.onSaved,
    this.tituloKey,
  });

  @override
  State<BillingFormCard> createState() => _BillingFormCardState();
}

class _BillingFormCardState extends State<BillingFormCard> {
  late final TextEditingController _nombreController;
  late final TextEditingController _nifController;
  late final TextEditingController _emailController;
  late final TextEditingController _telefonoController;
  late final TextEditingController _direccionController;
  late final TextEditingController _ciudadController;
  late final TextEditingController _codigoPostalController;
  late final TextEditingController _provinciaController;
  late final TextEditingController _ibanController;

  late final FocusNode _nombreFocus;
  late final FocusNode _nifFocus;
  late final FocusNode _emailFocus;
  late final FocusNode _telefonoFocus;
  late final FocusNode _direccionFocus;
  late final FocusNode _ciudadFocus;
  late final FocusNode _codigoPostalFocus;
  late final FocusNode _provinciaFocus;
  late final FocusNode _ibanFocus;

  late String _logoPath;
  bool _saving = false;
  bool _dirty = false;
  bool _syncingControllers = false;

  @override
  void initState() {
    super.initState();
    _nombreController = TextEditingController(
      text: widget.settings.emisorNombre,
    );
    _nifController = TextEditingController(text: widget.settings.emisorNIF);
    _emailController = TextEditingController(text: widget.settings.emisorEmail);
    _telefonoController = TextEditingController(
      text: widget.settings.emisorTelefono,
    );
    _direccionController = TextEditingController(
      text: widget.settings.emisorDireccion,
    );
    _ciudadController = TextEditingController(
      text: widget.settings.emisorCiudad,
    );
    _codigoPostalController = TextEditingController(
      text: widget.settings.emisorCodigoPostal,
    );
    _provinciaController = TextEditingController(
      text: widget.settings.emisorProvincia,
    );
    _ibanController = TextEditingController(text: widget.settings.iban);
    for (final controller in [
      _nombreController,
      _nifController,
      _emailController,
      _telefonoController,
      _direccionController,
      _ciudadController,
      _codigoPostalController,
      _provinciaController,
      _ibanController,
    ]) {
      controller.addListener(_markDirty);
    }

    _nombreFocus = FocusNode();
    _nifFocus = FocusNode();
    _emailFocus = FocusNode();
    _telefonoFocus = FocusNode();
    _direccionFocus = FocusNode();
    _ciudadFocus = FocusNode();
    _codigoPostalFocus = FocusNode();
    _provinciaFocus = FocusNode();
    _ibanFocus = FocusNode();

    _logoPath = widget.settings.logoPath;
  }

  @override
  void didUpdateWidget(covariant BillingFormCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncIfExternalChanged(widget.settings);
  }

  @override
  void dispose() {
    for (final controller in [
      _nombreController,
      _nifController,
      _emailController,
      _telefonoController,
      _direccionController,
      _ciudadController,
      _codigoPostalController,
      _provinciaController,
      _ibanController,
    ]) {
      controller.removeListener(_markDirty);
    }
    _nombreController.dispose();
    _nifController.dispose();
    _emailController.dispose();
    _telefonoController.dispose();
    _direccionController.dispose();
    _ciudadController.dispose();
    _codigoPostalController.dispose();
    _provinciaController.dispose();
    _ibanController.dispose();

    _nombreFocus.dispose();
    _nifFocus.dispose();
    _emailFocus.dispose();
    _telefonoFocus.dispose();
    _direccionFocus.dispose();
    _ciudadFocus.dispose();
    _codigoPostalFocus.dispose();
    _provinciaFocus.dispose();
    _ibanFocus.dispose();
    super.dispose();
  }

  void _markDirty() {
    if (_syncingControllers || _dirty) return;
    _dirty = true;
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Datos de facturación',
              key: widget.tituloKey,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            _LogoSelector(
              logoPath: _logoPath,
              onPick: _pickLogo,
              onRemove: () => setState(() {
                _logoPath = '';
                _dirty = true;
              }),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final mobile = constraints.maxWidth < 760;
                if (mobile) {
                  return Column(
                    children: [
                      _fieldBox(
                        width: double.infinity,
                        child: FiscalTextField(
                          key: const ValueKey('fiscal_name'),
                          controller: _nombreController,
                          focusNode: _nombreFocus,
                          labelText: AppStrings.nombre,
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                      _fieldBox(
                        width: double.infinity,
                        child: FiscalTextField(
                          key: const ValueKey('fiscal_nif'),
                          controller: _nifController,
                          focusNode: _nifFocus,
                          labelText: 'NIF/CIF',
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                      _fieldBox(
                        width: double.infinity,
                        child: FiscalTextField(
                          key: const ValueKey('fiscal_email'),
                          controller: _emailController,
                          focusNode: _emailFocus,
                          labelText: AppStrings.email,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                      _fieldBox(
                        width: double.infinity,
                        child: FiscalTextField(
                          key: const ValueKey('fiscal_phone'),
                          controller: _telefonoController,
                          focusNode: _telefonoFocus,
                          labelText: AppStrings.telefono,
                          keyboardType: TextInputType.phone,
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                      _fieldBox(
                        width: double.infinity,
                        child: FiscalTextField(
                          key: const ValueKey('fiscal_address'),
                          controller: _direccionController,
                          focusNode: _direccionFocus,
                          labelText: AppStrings.direccion,
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                      _fieldBox(
                        width: double.infinity,
                        child: FiscalTextField(
                          key: const ValueKey('fiscal_city'),
                          controller: _ciudadController,
                          focusNode: _ciudadFocus,
                          labelText: AppStrings.ciudad,
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                      _fieldBox(
                        width: double.infinity,
                        child: FiscalTextField(
                          key: const ValueKey('fiscal_postal_code'),
                          controller: _codigoPostalController,
                          focusNode: _codigoPostalFocus,
                          labelText: AppStrings.codigoPostal,
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                      _fieldBox(
                        width: double.infinity,
                        child: FiscalTextField(
                          key: const ValueKey('fiscal_province'),
                          controller: _provinciaController,
                          focusNode: _provinciaFocus,
                          labelText: 'Provincia',
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                      _fieldBox(
                        width: double.infinity,
                        child: FiscalTextField(
                          key: const ValueKey('fiscal_iban'),
                          controller: _ibanController,
                          focusNode: _ibanFocus,
                          labelText: 'IBAN',
                          textInputAction: TextInputAction.done,
                        ),
                      ),
                    ],
                  );
                }
                return Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: FiscalTextField(
                            key: const ValueKey('fiscal_name'),
                            controller: _nombreController,
                            focusNode: _nombreFocus,
                            labelText: AppStrings.nombre,
                            textInputAction: TextInputAction.next,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: FiscalTextField(
                            key: const ValueKey('fiscal_nif'),
                            controller: _nifController,
                            focusNode: _nifFocus,
                            labelText: 'NIF/CIF',
                            textInputAction: TextInputAction.next,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: FiscalTextField(
                            key: const ValueKey('fiscal_email'),
                            controller: _emailController,
                            focusNode: _emailFocus,
                            labelText: AppStrings.email,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: FiscalTextField(
                            key: const ValueKey('fiscal_phone'),
                            controller: _telefonoController,
                            focusNode: _telefonoFocus,
                            labelText: AppStrings.telefono,
                            keyboardType: TextInputType.phone,
                            textInputAction: TextInputAction.next,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: FiscalTextField(
                            key: const ValueKey('fiscal_address'),
                            controller: _direccionController,
                            focusNode: _direccionFocus,
                            labelText: AppStrings.direccion,
                            textInputAction: TextInputAction.next,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: FiscalTextField(
                            key: const ValueKey('fiscal_city'),
                            controller: _ciudadController,
                            focusNode: _ciudadFocus,
                            labelText: AppStrings.ciudad,
                            textInputAction: TextInputAction.next,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: FiscalTextField(
                            key: const ValueKey('fiscal_postal_code'),
                            controller: _codigoPostalController,
                            focusNode: _codigoPostalFocus,
                            labelText: AppStrings.codigoPostal,
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.next,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 3,
                          child: FiscalTextField(
                            key: const ValueKey('fiscal_province'),
                            controller: _provinciaController,
                            focusNode: _provinciaFocus,
                            labelText: 'Provincia',
                            textInputAction: TextInputAction.next,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: FiscalTextField(
                            key: const ValueKey('fiscal_iban'),
                            controller: _ibanController,
                            focusNode: _ibanFocus,
                            labelText: 'IBAN',
                            textInputAction: TextInputAction.done,
                          ),
                        ),
                        const Spacer(flex: 3),
                      ],
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined),
                label: const Text('Guardar datos fiscales'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fieldBox({required double width, required Widget child}) {
    return SizedBox(width: width, child: child);
  }

  void _syncIfExternalChanged(AppSettings nextS) {
    if (_dirty || _saving) return;
    _syncingControllers = true;
    try {
      if (_logoPath != nextS.logoPath) {
        _logoPath = nextS.logoPath;
      }
      _syncController(_nombreController, _nombreFocus, nextS.emisorNombre);
      _syncController(_nifController, _nifFocus, nextS.emisorNIF);
      _syncController(_emailController, _emailFocus, nextS.emisorEmail);
      _syncController(
        _telefonoController,
        _telefonoFocus,
        nextS.emisorTelefono,
      );
      _syncController(
        _direccionController,
        _direccionFocus,
        nextS.emisorDireccion,
      );
      _syncController(_ciudadController, _ciudadFocus, nextS.emisorCiudad);
      _syncController(
        _codigoPostalController,
        _codigoPostalFocus,
        nextS.emisorCodigoPostal,
      );
      _syncController(
        _provinciaController,
        _provinciaFocus,
        nextS.emisorProvincia,
      );
      _syncController(_ibanController, _ibanFocus, nextS.iban);
    } finally {
      _syncingControllers = false;
    }
  }

  void _syncController(
    TextEditingController controller,
    FocusNode focusNode,
    String nextValue,
  ) {
    if (focusNode.hasFocus) return;
    if (controller.text == nextValue) return;
    final base = controller.selection.baseOffset.clamp(0, nextValue.length);
    final extent = controller.selection.extentOffset.clamp(0, nextValue.length);
    controller.value = TextEditingValue(
      text: nextValue,
      selection: TextSelection(baseOffset: base, extentOffset: extent),
      composing: TextRange.empty,
    );
  }

  Future<void> _pickLogo() async {
    final picker = ImagePicker();
    final image = await picker.pickImage(source: ImageSource.gallery);
    if (image == null) return;
    final dir = await getApplicationDocumentsDirectory();
    final destPath = '${dir.path}/logo.png';
    await File(image.path).copy(destPath);
    if (!mounted) return;
    setState(() {
      _logoPath = destPath;
      _dirty = true;
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.onSaved(
        BillingFormData(
          logoPath: _logoPath,
          nombre: _nombreController.text.trim(),
          nif: _nifController.text.trim(),
          email: _emailController.text.trim(),
          telefono: _telefonoController.text.trim(),
          direccion: _direccionController.text.trim(),
          ciudad: _ciudadController.text.trim(),
          provincia: _provinciaController.text.trim(),
          codigoPostal: _codigoPostalController.text.trim(),
          iban: _ibanController.text.trim(),
        ),
      );
      if (mounted) {
        setState(() => _dirty = false);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

class _LogoSelector extends StatelessWidget {
  final String logoPath;
  final VoidCallback onPick;
  final VoidCallback onRemove;

  const _LogoSelector({
    required this.logoPath,
    required this.onPick,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    Widget logoPreview = logoPath.isNotEmpty
        ? ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(
              File(logoPath),
              width: 100,
              height: 50,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) =>
                  const Icon(Icons.broken_image, size: 50),
            ),
          )
        : Container(
            width: 100,
            height: 50,
            decoration: BoxDecoration(
              border: Border.all(color: context.colors.border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.image,
                  color: context.colors.textSecondary,
                  size: 24,
                ),
                Text(
                  'Sin logo',
                  style: TextStyle(
                    fontSize: 10,
                    color: context.colors.textSecondary,
                  ),
                ),
              ],
            ),
          );

    Widget actions = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ElevatedButton.icon(
          onPressed: onPick,
          icon: const Icon(Icons.photo_library, size: 18),
          label: const Text(
            'Seleccionar logo',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
          ),
          style: ElevatedButton.styleFrom(
            minimumSize: const Size.fromHeight(44),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          ),
        ),
        if (logoPath.isNotEmpty) ...[
          const SizedBox(height: 4),
          TextButton(
            onPressed: onRemove,
            child: const Text(
              'Eliminar',
              style: TextStyle(color: AppColors.accentRed),
            ),
          ),
        ],
      ],
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 430;
            if (compact) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(child: logoPreview),
                  const SizedBox(height: 12),
                  actions,
                ],
              );
            }
            return Row(
              children: [
                logoPreview,
                const SizedBox(width: 16),
                Expanded(child: actions),
              ],
            );
          },
        ),
      ),
    );
  }
}

class FiscalTextField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String labelText;
  final TextInputType? keyboardType;
  final TextInputAction textInputAction;

  const FiscalTextField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.labelText,
    this.keyboardType,
    required this.textInputAction,
  });

  @override
  Widget build(BuildContext context) {
    final keyboardInset = MediaQuery.of(context).viewInsets.bottom;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: TextFormField(
        controller: controller,
        focusNode: focusNode,
        keyboardType: keyboardType,
        textInputAction: textInputAction,
        maxLines: 1,
        enableInteractiveSelection: true,
        scrollPadding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 24,
          bottom: keyboardInset + 120,
        ),
        onTap: () {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final textFieldContext = focusNode.context;
            if (textFieldContext == null) return;
            Scrollable.ensureVisible(
              textFieldContext,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
              alignment: 0.35,
            );
          });
        },
        onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        decoration: InputDecoration(labelText: labelText),
      ),
    );
  }
}

// ── Cloud Sync Section ──

class _SyncSection extends ConsumerWidget {
  const _SyncSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final syncState = ref.watch(syncProvider);
    final pendingCountAsync = ref.watch(syncQueuePendingCountProvider);
    final pendingCount = pendingCountAsync.valueOrNull ?? 0;
    // Usar el provider reactivo para el estado de autenticación
    final authState = ref.watch(supabaseAuthProvider);
    final isCloudAuth =
        authState.valueOrNull ?? SupabaseService.instance.isAuthenticated;
    final isSupported = PlatformAuthService.isSupported;

    final statusLabel = switch (syncState.status) {
      SyncStatus.syncing => 'Sincronizando cambios…',
      SyncStatus.error => 'No se pudieron sincronizar algunos datos',
      SyncStatus.success => 'Todo actualizado',
      SyncStatus.idle =>
        pendingCount > 0 ? 'Hay cambios pendientes' : 'Todo actualizado',
    };
    final safeMessage = _sanitizeSyncMessage(syncState.message);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isCloudAuth ? Icons.cloud_done : Icons.cloud_off,
                  color: isCloudAuth
                      ? context.colors.success
                      : context.colors.textSecondary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Sincronización en la nube',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        isCloudAuth
                            ? 'Conectado: ${SupabaseService.instance.userEmail ?? ""}'
                            : 'No conectado',
                        style: TextStyle(
                          fontSize: 13,
                          color: isCloudAuth
                              ? context.colors.success
                              : context.colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              statusLabel,
              style: TextStyle(
                fontSize: 13,
                color: context.colors.textSecondary,
              ),
            ),
            if (isCloudAuth) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    pendingCount > 0 ? Icons.schedule : Icons.check_circle,
                    size: 16,
                    color: pendingCount > 0
                        ? context.colors.warning
                        : context.colors.success,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    pendingCount > 0
                        ? '$pendingCount cambio${pendingCount == 1 ? '' : 's'} pendiente${pendingCount == 1 ? '' : 's'}'
                        : 'Sin cambios pendientes',
                    style: TextStyle(
                      fontSize: 12,
                      color: pendingCount > 0
                          ? context.colors.warning
                          : context.colors.success,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16),

            if (!isCloudAuth && isSupported) ...[
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.cloud_upload),
                  label: const Text('Conectar a la nube'),
                  onPressed: () async {
                    final success = await PlatformAuthService.instance.signIn();
                    if (success && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Conectado a la nube')),
                      );
                    }
                  },
                ),
              ),
            ] else if (!isCloudAuth && !isSupported) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: context.colors.warningBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline,
                      color: context.colors.warning,
                      size: 20,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'La sincronización en la nube solo está disponible en iOS, Android y macOS.',
                        style: TextStyle(
                          fontSize: 13,
                          color: context.colors.warning,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              if (syncState.status == SyncStatus.syncing)
                const Center(child: CircularProgressIndicator())
              else ...[
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.sync),
                    label: const Text('Sincronizar ahora'),
                    onPressed: () => ref
                        .read(syncProvider.notifier)
                        .syncAll(reason: 'manual_button'),
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: PopupMenuButton<String>(
                    tooltip: 'Más opciones',
                    onSelected: (value) async {
                      final notifier = ref.read(syncProvider.notifier);
                      if (value == 'upload') {
                        await notifier.uploadToCloud(reason: 'manual_button');
                      } else if (value == 'download') {
                        await notifier.downloadFromCloud(
                          reason: 'manual_button',
                        );
                      } else if (value == 'conflicts') {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Si detectas datos inconsistentes, usa “Descargar” para refrescar desde nube.',
                              ),
                            ),
                          );
                        }
                      }
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                        value: 'upload',
                        child: Text('Enviar cambios pendientes'),
                      ),
                      PopupMenuItem(
                        value: 'download',
                        child: Text('Actualizar desde la nube'),
                      ),
                      PopupMenuItem(
                        value: 'conflicts',
                        child: Text('Resolver conflictos'),
                      ),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(color: context.colors.border),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.tune, size: 18),
                          SizedBox(width: 8),
                          Text('Más opciones'),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.logout),
                  label: const Text('Cerrar sesión (MisBolos)'),
                  onPressed: () => _signOut(context, ref),
                ),
              ),

              // Estado de sincronización
              if (safeMessage != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: syncState.status == SyncStatus.error
                        ? context.colors.errorBg
                        : syncState.status == SyncStatus.success
                        ? context.colors.successBg
                        : context.colors.accentSoftBg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        syncState.status == SyncStatus.error
                            ? Icons.error_outline
                            : syncState.status == SyncStatus.success
                            ? Icons.check_circle_outline
                            : Icons.info_outline,
                        size: 18,
                        color: syncState.status == SyncStatus.error
                            ? context.colors.error
                            : syncState.status == SyncStatus.success
                            ? context.colors.success
                            : context.colors.accentSoft,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          safeMessage,
                          style: TextStyle(
                            fontSize: 12,
                            color: syncState.status == SyncStatus.error
                                ? context.colors.error
                                : syncState.status == SyncStatus.success
                                ? context.colors.success
                                : context.colors.accentSoft,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              // Última sincronización
              if (syncState.lastSync != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Última sincronización: ${_formatDate(syncState.lastSync!)}',
                  style: TextStyle(
                    fontSize: 11,
                    color: context.colors.textMuted,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  String _formatDate(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'Ahora mismo';
    if (diff.inMinutes < 60) return 'Hace ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'Hace ${diff.inHours} h';
    return '${dt.day}/${dt.month}/${dt.year}';
  }

  Future<void> _signOut(BuildContext context, WidgetRef ref) async {
    final ok = await ref.read(authControllerProvider.notifier).signOut();
    if (!context.mounted) return;
    if (ok) {
      ref.invalidate(syncProvider);
      ref.invalidate(invoicesProvider);
      ref.invalidate(expensesProvider);
      ref.invalidate(assetsProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sesión de MisBolos cerrada')),
      );
      context.go('/login');
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('No se pudo cerrar sesión')));
    }
  }

  String? _sanitizeSyncMessage(String? message) {
    if (message == null) return null;
    final lower = message.toLowerCase();
    if (lower.contains('failed host lookup') ||
        lower.contains('socketexception') ||
        lower.contains('network is unreachable') ||
        lower.contains('connection refused') ||
        lower.contains('timed out') ||
        lower.contains('https://') ||
        lower.contains('/rest/v1/')) {
      return 'Sin conexión a internet. Reintenta cuando vuelvas a estar conectado.';
    }
    return message;
  }
}
