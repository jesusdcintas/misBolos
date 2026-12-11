import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/app_theme_colors.dart';
import '../../providers/invoice_provider.dart';
import '../../providers/tutorial_provider.dart';
import '../invoices/invoices_list_screen.dart';
import 'gastos_inversiones_screen.dart';
import '../clients/clients_list_screen.dart';
import '../../core/services/estado_tutorial.dart';
import '../../widgets/tutorial/boton_ayuda_tour.dart';

/// Las pestañas de Finanzas, en el orden en que salen pintadas.
///
/// Identificarlas por nombre y no por índice evita que un «tab=clientes»
/// acabe en Gastos si alguien cambia el orden del `TabBar`.
enum PestanaFinanzas { facturas, gastos, clientes }

PestanaFinanzas pestanaFinanzasPorNombre(String? nombre) => switch (nombre) {
  'gastos' => PestanaFinanzas.gastos,
  'clientes' => PestanaFinanzas.clientes,
  _ => PestanaFinanzas.facturas,
};

/// Qué pestaña de Finanzas se está viendo. La usan los tours de Facturas y de
/// Gastos, que no deben saltar hasta que su pestaña esté a la vista.
final finanzasTabProvider = StateProvider<int>((ref) => 0);

class FinanzasScreen extends ConsumerStatefulWidget {
  const FinanzasScreen({super.key});

  @override
  ConsumerState<FinanzasScreen> createState() => _FinanzasScreenState();
}

class _FinanzasScreenState extends ConsumerState<FinanzasScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  /// El último `?tab=...` que se aplicó. Si la URI vuelve a entrar con el
  /// mismo valor, no se vuelve a mover la pestaña. Así los toques del usuario
  /// mandan, pero un cambio de parámetro siempre se respeta.
  String? _ultimoTabAplicado;

  /// Si la pestaña inicial ya se decidió a partir de lo que la guía había
  /// encargado. Sin este freno, cuando la guía pide Gastos y el usuario entra
  /// en Clientes, al volver a /finanzas el encargo todavía viva le llevaría
  /// otra vez a Gastos aunque él prefiriera lo que acaba de elegir.
  bool _pestanaInicialDecidida = false;

  @override
  void initState() {
    super.initState();
    // El controlador es nuestro: así la pestaña inicial y el aviso de cambio
    // funcionan siempre. (Con DefaultTabController, el controlador quedaba por
    // debajo y este State no llegaba a verlo.)
    _tabController = TabController(length: 3, vsync: this);

    // La pestaña inicial se decide en initState, antes del primer build: así
    // el primer frame ya pinta la correcta. Por fiabilidad se usan DOS
    // fuentes y la primera que resuelva manda:
    //
    //   1) El tour pendiente que la guía deja apuntado en `tutorialProvider`
    //      justo antes de navegar. Esto no depende de la URI ni de que se
    //      dispare didChangeDependencies: con un read basta.
    //
    //   2) El parámetro `?tab=...` de la URI, como respaldo para enlaces
    //      profundos u otras entradas sin tour encargado.
    final destinoPorTour = _pestanaPorTourPendiente();
    if (destinoPorTour != null) {
      _aplicarPestanaInicial(destinoPorTour, origen: 'tour_pendiente');
      _tabController.addListener(_onTabChanged);
      return;
    }
    _tabController.addListener(_onTabChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final uri = GoRouterState.of(context).uri;
    final tab = uri.queryParameters['tab'];
    _logPestana('didChangeDependencies', uri: uri, tab: tab);
    if (tab == null) return;
    if (tab == _ultimoTabAplicado) return;
    _ultimoTabAplicado = tab;
    final inicial = pestanaFinanzasPorNombre(tab).index;
    _aplicarPestanaInicial(inicial, origen: 'uri_tab=$tab');
  }

  int? _pestanaPorTourPendiente() {
    final datos = ref.read(tutorialProvider).valueOrNull;
    final pendiente = datos?.tourPendiente;
    if (pendiente == null) return null;
    if (!(datos?.encargoVigente(pendiente) ?? false)) return null;
    return switch (pendiente) {
      Tour.gastos => PestanaFinanzas.gastos.index,
      Tour.facturas => PestanaFinanzas.facturas.index,
      _ => null,
    };
  }

  void _aplicarPestanaInicial(int inicial, {required String origen}) {
    _pestanaInicialDecidida = true;
    _logPestana('aplicar', origen: origen, pestanaCalculada: inicial);
    if (_tabController.index != inicial) {
      _tabController.removeListener(_onTabChanged);
      _tabController.index = inicial;
      _tabController.addListener(_onTabChanged);
    }
    // Riverpod se queja si se modifica un provider en mitad de initState o
    // didChangeDependencies, así que se difiere al post-frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(finanzasTabProvider.notifier).state = inicial;
      _logPestana(
        'aplicado',
        pestanaCalculada: inicial,
        pestanaControlador: _tabController.index,
      );
    });
  }

  void _logPestana(
    String fase, {
    Uri? uri,
    String? tab,
    String? origen,
    int? pestanaCalculada,
    int? pestanaControlador,
  }) {
    if (!kDebugMode) return;
    debugPrint(
      '[Finanzas] fase=$fase'
      '${uri == null ? '' : ' uri=$uri'}'
      '${tab == null ? '' : ' tab=$tab'}'
      '${origen == null ? '' : ' origen=$origen'}'
      '${pestanaCalculada == null ? '' : ' calc=$pestanaCalculada'}'
      '${pestanaControlador == null ? '' : ' controller=$pestanaControlador'}'
      ' decidida=$_pestanaInicialDecidida',
    );
  }

  void _onTabChanged() {
    if (_tabController.indexIsChanging) return;
    ref.read(finanzasTabProvider.notifier).state = _tabController.index;
    if (_tabController.index != 0) return;
    unawaited(
      ref
          .read(invoicesProvider.notifier)
          .refreshFromCloud(reason: 'finanzas_tab_facturas'),
    );
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final scheme = Theme.of(context).colorScheme;
    // Facturas y Gastos tienen tour; Clientes no.
    final pestana = ref.watch(finanzasTabProvider);
    return Column(
      children: [
        const SafeArea(bottom: false, child: SizedBox(height: 12)),
        Material(
          color: colors.surface,
          child: Row(
            children: [
              Expanded(
                child: TabBar(
                  controller: _tabController,
                  labelColor: scheme.primary,
                  unselectedLabelColor: colors.textSecondary,
                  indicatorColor: scheme.primary,
                  indicatorWeight: 3,
                  tabs: const [
                    Tab(
                      icon: Icon(Icons.receipt_long_outlined),
                      text: 'Facturas',
                    ),
                    Tab(
                      icon: Icon(Icons.euro_outlined),
                      text: 'Gastos e Inversiones',
                    ),
                    Tab(icon: Icon(Icons.people_outline), text: 'Clientes'),
                  ],
                ),
              ),
              if (pestana == 0)
                BotonAyudaTour(tour: Tour.facturas, pasos: pasosTourFacturas)
              else if (pestana == 1)
                BotonAyudaTour(tour: Tour.gastos, pasos: pasosTourGastos),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            physics: const NeverScrollableScrollPhysics(),
            children: const [
              InvoicesListScreen(),
              GastosInversionesScreen(),
              ClientsListScreen(embedded: true),
            ],
          ),
        ),
      ],
    );
  }
}
