import 'package:control_semaforos/design.dart';
import 'package:control_semaforos/incidents.dart';
import 'package:control_semaforos/main.dart';
import 'package:control_semaforos/monitor.dart';
import 'package:control_semaforos/traffic_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest.dart' as tz;

// "Incidencias" está en el menú y en el selector de Estadísticas.
Finder _menu(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    await initializeDateFormatting('es_CL');
  });

  test('interpreta los accesos N, E, S, W y vigencia desde recibido_en', () {
    final lastAt = DateTime.utc(2026, 11, 23, 20);
    final state = TrafficState.fromJson({
      'modo': 'adaptive',
      'modo_activo': 'adaptive',
      'etapa': 'YELLOW',
      'activos': ['E', 'W'],
      'detectados': [3, 9, 0, 2],
      'edad_sensor': 0.2,
      'respaldo': false,
      'reportado_en': '2026-11-23T19:30:00.000Z',
      'recibido_en': lastAt.toIso8601String(),
    });
    expect(state.signal(Access.north), Signal.red);
    expect(state.signal(Access.east), Signal.yellow);
    expect(state.signal(Access.west), Signal.yellow);
    expect(state.counts[Access.east.index], 9);
    expect(state.isStale(lastAt.add(const Duration(seconds: 3))), isFalse);
    expect(
      state.isStale(lastAt.add(const Duration(milliseconds: 3001))),
      isTrue,
    );
    expect(clock(lastAt), '17:00:00');
  });

  test('valida los formatos y tamaño del bucket privado', () {
    final jpeg = IncidentPhoto.fromBytes(
      Uint8List.fromList([255, 216, 255, 224]),
    );
    expect(jpeg.mime, 'image/jpeg');
    expect(jpeg.extension, 'jpg');
    expect(
      () => IncidentPhoto.fromBytes(Uint8List(5 * 1024 * 1024 + 1)),
      throwsFormatException,
    );
    expect(
      () => IncidentPhoto.fromBytes(Uint8List.fromList([71, 73, 70])),
      throwsFormatException,
    );
  });

  test('la serie de hoy completa horas vacías en Santiago y omite futuras', () {
    final date = DateTime.utc(2026, 11, 23);
    final data = TrafficStats.fromJson(
      {
        'unidad': 'hour',
        'total': 5,
        'serie': [
          {'periodo': '2026-11-23T02:00', 'auto': 2, 'camioneta': 0, 'bus': 3},
        ],
        'perfil_horario': [
          {'hora': 2, 'auto': 2, 'camioneta': 0, 'bus': 3},
        ],
        'por_acceso': {'N': 5},
        'por_tipo': {'auto': 2, 'bus': 3},
        'cortes': {'sin_demanda': 1},
      },
      date,
      date,
      DateTime.utc(2026, 11, 23, 20),
    );
    expect(data.series.length, 18);
    expect(data.series[0].total, 0);
    expect(data.series[2].total, 5);
    expect(data.profile.length, 24);
    expect(data.cuts['sin_demanda'], 1);
  });

  test('un año se agrupa por mes y tres meses siguen por día', () {
    final year = dayBars(DateTime.utc(2026), List.generate(356, (_) => [1, 2]));
    expect(year.length, 12);
    expect(year[1].values, [28, 56]);
    expect(year.last.values, [22, 44]);
    expect(year.first.detail, contains('2026'));
    expect(dayBars(DateTime.utc(2026), List.filled(93, [1])).length, 93);
  });

  test('las marcas del eje son redondas y cubren el máximo', () {
    expect(axisMarks(0), [0, 1]);
    expect(axisMarks(7), [0, 2, 4, 6, 8]);
    expect(axisMarks(87658), [0, 20000, 40000, 60000, 80000, 100000]);
    for (var peak = 1; peak < 5000; peak++) {
      final marks = axisMarks(peak);
      expect(marks.last >= peak && marks.length <= 6, isTrue, reason: '$peak');
    }
  });

  test('cada fase dura hasta la siguiente y se recorta a la ventana', () {
    final from = DateTime.utc(2026, 12, 22, 5);
    DateTime at(int second) => from.add(Duration(seconds: second));
    PhaseEvent event(String stage, List<String> active, int second) =>
        PhaseEvent(stage, active, at(second), mode: 'adaptive');
    final events = [
      event('ALL_RED', [], 23),
      event('YELLOW', ['N'], 20),
      event('GREEN', ['N'], -5),
      event('GREEN', ['E'], 24),
    ];
    expect(phaseSpans(events, Access.north, from, at(90)), [
      (start: at(0), end: at(20), signal: Signal.green),
      (start: at(20), end: at(23), signal: Signal.yellow),
      (start: at(23), end: at(90), signal: Signal.red),
    ]);
    expect(phaseSpans(events, Access.east, from, at(90)), [
      (start: at(0), end: at(24), signal: Signal.red),
      (start: at(24), end: at(90), signal: Signal.green),
    ]);
  });

  testWidgets('demostración móvil abre monitoreo, estadísticas y detalle', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const CruceApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Explorar demostración'));
    await tester.pumpAndSettle();
    expect(find.text('Control de tránsito'), findsOneWidget);
    for (final access in Access.values) {
      expect(find.text(access.label), findsOneWidget);
    }
    expect(find.textContaining('Última lectura'), findsOneWidget);
    expect(find.textContaining('vehículos detectados'), findsOneWidget);
    expect(find.text('Demostración'), findsOneWidget);
    await tester.tap(find.text('Estadísticas'));
    await tester.pumpAndSettle();
    expect(find.text('Vehículos por día'), findsOneWidget);
    await tester.tap(find.text('Hoy'));
    await tester.pumpAndSettle();
    expect(find.text('Vehículos por hora'), findsOneWidget);
    await tester.tap(find.text('Este año'));
    await tester.pumpAndSettle();
    expect(find.text('Hoy'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<bool>),
        matching: find.text('Incidencias'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Incidencias recibidas'), findsOneWidget);
    expect(find.text('Todos los accesos'), findsNothing);
    expect(find.textContaining('sin revisar'), findsNWidgets(5));
    await tester.tap(_menu('Incidencias'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resueltas'));
    await tester.pumpAndSettle();
    expect(find.text('Intermitente'), findsNothing);
    expect(find.text('Luz apagada'), findsOneWidget);
    await tester.tap(find.text('Pendientes'));
    await tester.pumpAndSettle();
    expect(find.text('Esperando hace 24 h'), findsOneWidget);
    await tester.tap(find.text('Intermitente'));
    await tester.pumpAndSettle();
    expect(find.text('Detalle del reporte'), findsOneWidget);
    expect(find.text('Historial'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('monitoreo ancho muestra plano y resumen simultáneamente', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const CruceApp(showDemo: true));
    await tester.pumpAndSettle();
    final map = tester.getRect(find.byType(CrossingMap));
    final summary = tester.getTopLeft(
      find.textContaining('vehículos detectados'),
    );
    expect(map.right, lessThan(summary.dx));
    expect(summary.dy, lessThan(map.bottom));
  });

  testWidgets('con letra grande cada lectura queda en su esquina del plano', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.runAsync(
      () => (FontLoader(
        'Manrope',
      )..addFont(rootBundle.load('assets/fonts/Manrope.ttf'))).load(),
    );
    for (final (width, scale) in [(394.0, 1.25), (320.0, 2.0)]) {
      tester.view.physicalSize = Size(width, 853);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.pumpWidget(CruceApp(key: UniqueKey(), showDemo: true));
      await tester.pumpAndSettle();
      final map = tester.getRect(find.byType(CrossingMap));
      Rect name(Access access) => tester.getRect(find.text(access.label));
      for (final access in Access.values) {
        expect(map.contains(name(access).topLeft), isTrue);
        expect(map.contains(name(access).bottomRight), isTrue);
      }
      expect(name(Access.north).left, greaterThan(map.center.dx));
      expect(name(Access.north).bottom, lessThan(map.center.dy));
      expect(name(Access.west).right, lessThan(map.center.dx));
      expect(name(Access.west).bottom, lessThan(map.center.dy));
      expect(name(Access.south).right, lessThan(map.center.dx));
      expect(name(Access.south).top, greaterThan(map.center.dy));
      expect(name(Access.east).left, greaterThan(map.center.dx));
      expect(name(Access.east).top, greaterThan(map.center.dy));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('el formulario de reporte llena la pantalla y cede al teclado', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(394, 853);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.25;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final client = SupabaseClient(
      'https://cruce.test',
      'k',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(CrucePalette.night),
        home: ReportPage(repository: TrafficRepository(client), userId: 'u'),
      ),
    );
    final send = find.widgetWithText(FilledButton, 'Enviar reporte');
    final description = find.byType(TextFormField);
    expect(tester.getRect(send).bottom, closeTo(853 - 16, 1));
    expect(tester.getSize(send).width, 394 - 38);
    final free = tester.getSize(description).height;

    tester.view.viewInsets = const FakeViewPadding(bottom: 330);
    await tester.enterText(description, 'La luz norte no enciende. ' * 30);
    await tester.pumpAndSettle();
    expect(tester.getSize(description).height, greaterThanOrEqualTo(150));
    await tester.ensureVisible(send);
    await tester.pumpAndSettle();
    expect(tester.getRect(send).bottom, lessThanOrEqualTo(853 - 330));
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(find.text('Selecciona un tipo.'), findsOneWidget);
    expect(free, greaterThan(200));
    expect(tester.takeException(), isNull);
  });

  testWidgets('al resolver avisa que la foto adjunta se elimina', (
    tester,
  ) async {
    final client = SupabaseClient(
      'https://cruce.test',
      'k',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    for (final photo in [null, 'u/foto.jpg']) {
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(CrucePalette.night),
          home: IncidentDetail(
            key: UniqueKey(),
            incident: Incident(
              'i',
              'otro',
              'Descripción',
              'en_revision',
              DateTime.utc(2026, 12, 20),
              photo,
            ),
            repository: TrafficRepository(client),
            role: Role.operator,
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 13));
      await tester.tap(find.text('Resolver'));
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.textContaining('se elimina la foto adjunta'),
        photo == null ? findsNothing : findsOneWidget,
      );
      await tester.tap(find.text('Cancelar'));
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('modo noche es global, opcional y se conserva al reabrir', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    final platform = tester.binding.platformDispatcher;
    platform.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(platform.clearPlatformBrightnessTestValue);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();

    ThemeData themeAt(String label) =>
        Theme.of(tester.element(find.text(label).first));
    final appearance = find.byType(SwitchListTile);
    await tester.pumpWidget(CruceApp(showDemo: true, preferences: preferences));
    await tester.pumpAndSettle();
    expect(themeAt('Norte').scaffoldBackgroundColor, Colors.white);
    await tester.tap(find.text('Cuenta'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(appearance).value, isFalse);
    await tester.tap(find.text('Modo noche'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(appearance).value, isTrue);

    for (final (tab, heading) in [
      ('Monitoreo', 'Norte'),
      ('Estadísticas', 'Vehículos por día'),
      ('Incidencias', 'Intermitente'),
    ]) {
      await tester.tap(_menu(tab));
      await tester.pumpAndSettle();
      expect(
        themeAt(heading).scaffoldBackgroundColor,
        CrucePalette.night.background,
      );
      expect(themeAt(heading).colorScheme.surface, CrucePalette.night.panel);
    }
    await tester.tap(find.text('Intermitente'));
    await tester.pumpAndSettle();
    expect(themeAt('Detalle del reporte').brightness, Brightness.dark);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await preferences.reload();
    await tester.pumpWidget(CruceApp(showDemo: true, preferences: preferences));
    await tester.pumpAndSettle();
    expect(themeAt('Norte').brightness, Brightness.dark);
    await tester.tap(find.text('Cuenta'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(appearance).value, isTrue);
    await tester.tap(find.text('Modo noche'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(appearance).value, isFalse);
    expect(themeAt('Modo noche').scaffoldBackgroundColor, Colors.white);
    await tester.tap(find.text('Salir de la demostración'));
    await tester.pumpAndSettle();
    expect(themeAt('Explorar demostración').brightness, Brightness.light);
  });
}
