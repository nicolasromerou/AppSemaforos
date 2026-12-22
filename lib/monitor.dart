import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'design.dart';
import 'traffic_data.dart';

class MonitorPage extends StatefulWidget {
  const MonitorPage({super.key, required this.repository, required this.role});

  final TrafficRepository? repository;
  final Role role;

  @override
  State<MonitorPage> createState() => _MonitorPageState();
}

class _MonitorPageState extends State<MonitorPage> {
  TrafficState? _state;
  List<PhaseEvent> _events = [];
  String _name = previewName;
  bool _loading = true;
  bool _failed = false;
  bool _eventsFailed = false;
  bool _stale = false;
  bool _eventsDirty = false;
  Future<void>? _stateRequest;
  Future<void>? _eventsRequest;
  Timer? _clock;
  Timer? _poll;
  Timer? _reconnect;
  int _reconnectSeconds = 2;
  AppLifecycleListener? _lifecycle;
  RealtimeChannel? _channel;

  @override
  void initState() {
    super.initState();
    final repository = widget.repository;
    if (repository == null) {
      _state = TrafficState.preview(DateTime.now());
      _loading = false;
    } else {
      _subscribe();
      unawaited(_refresh());
      _lifecycle = AppLifecycleListener(
        onResume: () {
          _updateClock();
          unawaited(_refresh());
        },
      );
      _poll = Timer.periodic(const Duration(seconds: 3), (_) {
        if (_failed || _state == null || _stale) unawaited(_loadState());
      });
    }
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => _updateClock());
  }

  void _updateClock() {
    final now = DateTime.now();
    if (widget.repository == null) {
      _accept(TrafficState.preview(now));
    } else {
      final stale = _state?.isStale(now) ?? false;
      if (stale != _stale) setState(() => _stale = stale);
    }
  }

  void _subscribe() {
    final client = widget.repository!.client;
    final channel = client.channel(
      'monitoreo:$cruceId:${DateTime.now().microsecondsSinceEpoch}',
    );
    _channel = channel;
    final filter = PostgresChangeFilter(
      type: PostgresChangeFilterType.eq,
      column: 'cruce_id',
      value: cruceId,
    );
    channel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'estado_cruce',
      filter: filter,
      callback: (payload) {
        if (mounted && _channel == channel && payload.newRecord.isNotEmpty) {
          _accept(TrafficState.fromJson(payload.newRecord));
        }
      },
    );
    if (widget.role.isStaff) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'eventos_fase',
        filter: filter,
        callback: (_) => unawaited(_loadEvents()),
      );
    }
    channel.subscribe((status, _) {
      if (!mounted || _channel != channel) return;
      if (status == RealtimeSubscribeStatus.subscribed) {
        _reconnect?.cancel();
        _reconnect = null;
        _reconnectSeconds = 2;
        unawaited(_refresh());
        return;
      }
      _reconnect ??= Timer(Duration(seconds: _reconnectSeconds), () {
        _reconnect = null;
        if (!mounted || _channel != channel) return;
        _reconnectSeconds = math.min(_reconnectSeconds * 2, 30);
        _channel = null;
        unawaited(client.removeChannel(channel));
        _subscribe();
      });
    });
  }

  void _accept(TrafficState? value) {
    final previous = _state;
    if (previous != null &&
        value != null &&
        previous.receivedAt.isAfter(value.receivedAt)) {
      return;
    }
    setState(() {
      _state = value;
      _loading = false;
      _failed = false;
      _stale = value?.isStale(DateTime.now()) ?? false;
    });
  }

  Future<void> _readState() async {
    final previous = _state;
    try {
      final value = await widget.repository!.readState().timeout(
        const Duration(seconds: 10),
      );
      if (mounted && (value != null || identical(previous, _state))) {
        _accept(value);
      }
    } catch (_) {
      if (mounted && identical(previous, _state)) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<void> _loadState() =>
      _stateRequest ??= _readState().whenComplete(() => _stateRequest = null);

  Future<void> _loadEvents() {
    if (!widget.role.isStaff || widget.repository == null || !mounted) {
      return Future.value();
    }
    _eventsDirty = true;
    return _eventsRequest ??= _readEvents().whenComplete(
      () => _eventsRequest = null,
    );
  }

  Future<void> _readEvents() async {
    while (_eventsDirty && mounted) {
      _eventsDirty = false;
      try {
        final events = await widget.repository!.readEvents().timeout(
          const Duration(seconds: 10),
        );
        if (mounted) {
          setState(() {
            _events = events;
            _eventsFailed = false;
          });
        }
      } catch (_) {
        if (mounted) setState(() => _eventsFailed = true);
      }
    }
  }

  Future<void> _refresh() async {
    final repository = widget.repository;
    if (repository == null) return;
    await Future.wait([
      _loadState(),
      _loadEvents(),
      repository.crossingName().timeout(const Duration(seconds: 10)).then<void>(
        (name) {
          if (mounted && name != _name) setState(() => _name = name);
        },
        onError: (Object _) {},
      ),
    ]);
  }

  @override
  void dispose() {
    _clock?.cancel();
    _poll?.cancel();
    _reconnect?.cancel();
    _lifecycle?.dispose();
    if (_channel case final channel?) {
      unawaited(widget.repository!.client.removeChannel(channel));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final current = _stale ? null : state;
    final demo = widget.repository == null;
    final light = CrucePalette.of(context);
    final status = switch ((demo, _loading, _failed, _stale, state)) {
      (true, _, _, _, _) => 'Simulación',
      (_, true, _, _, _) => 'Conectando',
      (_, _, true, _, _) => 'Sin conexión',
      (_, _, _, true, _) => 'Datos desactualizados',
      (_, _, _, _, null) => 'Sin datos',
      _ => 'En vivo',
    };
    return ColoredBox(
      color: light.background,
      child: PageBody(
        refresh: demo ? null : _refresh,
        children: [
          _MonitorHeading(
            name: _name,
            status: status,
            lastAt: state?.receivedAt,
            light: light,
            refresh: demo ? null : _refresh,
          ),
          const SizedBox(height: 15),
          if (_loading)
            LinearProgressIndicator(minHeight: 2, color: light.accent),
          if (_failed) ...[
            Notice(
              'No se pudo actualizar el cruce.',
              alert: true,
              action: TextButton(
                onPressed: _refresh,
                child: const Text('Reintentar'),
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (current?.fallback == true) ...[
            const Notice(
              'Respaldo a tiempo fijo activo.',
              icon: Icons.warning_amber_rounded,
              alert: true,
            ),
            const SizedBox(height: 10),
          ] else if ((current?.sensorAge ?? 0) > 2) ...[
            const Notice(
              'La detección lleva más de 2 s sin lecturas.',
              icon: Icons.warning_amber_rounded,
              alert: true,
            ),
            const SizedBox(height: 10),
          ],
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 710;
              final summary = state == null
                  ? null
                  : _Summary(state: state, light: light);
              final diagnostics = state == null
                  ? null
                  : _Diagnostics(state: state, stale: _stale, light: light);
              final diagram = CrossingMap(state: state, confirmed: !_stale);
              return wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 6,
                          child: SizedBox(height: 329, child: diagram),
                        ),
                        const SizedBox(width: 17),
                        Expanded(
                          flex: 4,
                          child: Column(
                            children: [
                              ?summary,
                              if (diagnostics != null) ...[
                                const SizedBox(height: 16),
                                diagnostics,
                              ],
                            ],
                          ),
                        ),
                      ],
                    )
                  : Column(
                      children: [
                        SizedBox(height: 300, child: diagram),
                        if (summary != null) ...[
                          const SizedBox(height: 14),
                          summary,
                        ],
                        if (diagnostics != null) ...[
                          const SizedBox(height: 16),
                          diagnostics,
                        ],
                      ],
                    );
            },
          ),
          if (widget.role.isStaff && !demo) ...[
            if (state != null && _events.isNotEmpty) ...[
              const SizedBox(height: 16),
              _Phases(
                events: _events,
                until: state.reportedAt,
                stale: _stale,
                light: light,
              ),
            ],
            const SizedBox(height: 16),
            _Events(
              events: _events.take(15).toList(),
              failed: _eventsFailed,
              retry: _loadEvents,
              light: light,
            ),
          ],
        ],
      ),
    );
  }
}

class _MonitorHeading extends StatelessWidget {
  const _MonitorHeading({
    required this.name,
    required this.status,
    required this.lastAt,
    required this.light,
    required this.refresh,
  });

  final String name;
  final String status;
  final DateTime? lastAt;
  final CrucePalette light;
  final VoidCallback? refresh;

  @override
  Widget build(BuildContext context) {
    final caution = status != 'En vivo' && status != 'Simulación';
    final statusColor = caution
        ? signalInk(Signal.yellow, light)
        : light.accent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                name,
                style: type(
                  31,
                  FontWeight.w800,
                  color: light.foreground,
                  spacing: -1.4,
                  height: 1.08,
                ),
              ),
            ),
            if (refresh != null) ...[
              const SizedBox(width: 8),
              IconButton.outlined(
                tooltip: 'Actualizar monitoreo',
                onPressed: refresh,
                style: IconButton.styleFrom(
                  foregroundColor: light.foreground,
                  side: BorderSide(color: light.border),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 21),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              lastAt == null
                  ? 'Esperando la primera lectura'
                  : 'Última lectura  ${clock(lastAt!)}',
              style: type(12, FontWeight.w700, color: light.secondary),
            ),
            StatusPill(
              status,
              foreground: statusColor,
              background: Color.alphaBlend(
                statusColor.withValues(alpha: .12),
                light.background,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// Mismo plano que el panel web (webControl: monitoreo/escena.tsx), con cada lectura junto
// a su carril. Siempre es oscuro, también en modo claro, para que resalten las luces.
class CrossingMap extends StatelessWidget {
  const CrossingMap({super.key, required this.state, this.confirmed = true});

  final TrafficState? state;
  final bool confirmed;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(16),
    child: ColoredBox(
      color: const Color(0xFF11201A),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final road = _CrossingPainter.half * _CrossingPainter.scaleFor(size);
          final readingWidth = size.width / 2 - road - 14;
          final readingHeight = size.height / 2 - road - 14;
          return Stack(
            fit: StackFit.expand,
            children: [
              Opacity(
                opacity: confirmed ? 1 : .45,
                child: CustomPaint(
                  foregroundPainter: _CrossingPainter(state),
                  // Exportada desde webControl/src/recursos/plano.svg.
                  child: Image.asset(
                    'assets/brand/plano-cruce.png',
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                  ),
                ),
              ),
              if (state case final state?)
                for (final access in Access.values)
                  Align(
                    alignment: switch (access) {
                      Access.north => Alignment.topRight,
                      Access.east => Alignment.bottomRight,
                      Access.south => Alignment.bottomLeft,
                      Access.west => Alignment.topLeft,
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(7),
                      child: SizedBox(
                        width: readingWidth,
                        height: readingHeight,
                        // Norte y Sur se pegan a la calle vertical; Oriente y
                        // Poniente, a la horizontal y al borde.
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: switch (access) {
                            Access.north => Alignment.topLeft,
                            Access.east => Alignment.topRight,
                            Access.south => Alignment.bottomRight,
                            Access.west => Alignment.bottomLeft,
                          },
                          child: _Reading(
                            access: access,
                            signal: state.signal(access),
                            count: state.counts[access.index],
                            confirmed: confirmed,
                          ),
                        ),
                      ),
                    ),
                  ),
            ],
          );
        },
      ),
    ),
  );
}

class CrossingPreview extends StatelessWidget {
  const CrossingPreview({super.key});

  @override
  Widget build(BuildContext context) =>
      const AspectRatio(aspectRatio: 1.55, child: CrossingMap(state: null));
}

class _Reading extends StatelessWidget {
  const _Reading({
    required this.access,
    required this.signal,
    required this.count,
    required this.confirmed,
  });

  final Access access;
  final Signal signal;
  final int count;
  final bool confirmed;

  @override
  Widget build(BuildContext context) {
    const palette = CrucePalette.night;
    final right = access == Access.south || access == Access.east;
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0xDB0D1814),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: right
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            Text(
              access.label,
              style: type(
                13,
                FontWeight.w700,
                color: palette.foreground,
                height: 1.15,
              ),
            ),
            Text(
              signal.label,
              style: type(
                21,
                FontWeight.w800,
                color: signalLight(signal),
                spacing: -.6,
                height: 1.15,
              ),
            ),
            Text(
              switch (count) {
                0 => 'Libre',
                1 => '1 vehículo',
                _ => '${number(count)} vehículos',
              },
              style: type(
                11,
                FontWeight.w600,
                color: palette.foreground,
                height: 1.25,
              ),
            ),
            if (!confirmed)
              Text(
                'sin confirmar',
                style: type(11, FontWeight.w600, color: palette.secondary),
              ),
          ],
        ),
      ),
    );
  }
}

// Coordenadas de plano.svg, con el centro del cruce en el origen. Cada acceso se dibuja
// como si fuera el norte y se gira: se conduce por la derecha, así que quien llega desde
// el norte ocupa la mitad poniente de la calle.
class _CrossingPainter extends CustomPainter {
  const _CrossingPainter(this.state);

  static const _plan = Size(1600, 640);
  static const half = 60.0;
  // Hasta el borde del plano caben 12 autos por acceso; la cifra exacta va en texto.
  static const _maxCars = 12;
  static const _carColors = [
    Color(0xFFDFE9E2),
    Color(0xFF9DB4A8),
    Color(0xFF7FA3B8),
    Color(0xFFC9B98A),
  ];

  final TrafficState? state;

  // Igual que BoxFit.cover: el plano llena el espacio y se recorta lo que sobra.
  static double scaleFor(Size size) =>
      math.max(size.width / _plan.width, size.height / _plan.height);

  @override
  void paint(Canvas canvas, Size size) {
    final state = this.state;
    if (state == null) return;
    final paint = Paint();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scaleFor(size));
    for (final access in Access.values) {
      canvas.save();
      canvas.rotate(access.index * math.pi / 2);
      final color = signalLight(state.signal(access));
      // Oriente y Poniente llegan hasta el borde, más lejos que Norte y Sur.
      canvas.drawRect(
        const Rect.fromLTRB(-half, -820, 0, -94),
        paint..color = color.withValues(alpha: .26),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(-half + 2, -98, half - 5, 6),
          const Radius.circular(2),
        ),
        paint..color = color,
      );
      final cars = math.min(state.counts[access.index], _maxCars);
      for (var i = 0; i < cars; i++) {
        // Dos pistas, llenas desde la línea de detención hacia atrás.
        final x = i.isOdd ? -45.0 : -15.0;
        final y = -106.0 - i ~/ 2 * 35;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x - 8, y - 27, 16, 27),
            const Radius.circular(5),
          ),
          paint..color = _carColors[(i * 5 + access.code.codeUnitAt(0)) % 4],
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x - 5, y - 12, 10, 5),
            const Radius.circular(1.5),
          ),
          paint..color = const Color(0xFF14241E),
        );
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _CrossingPainter oldDelegate) =>
      oldDelegate.state != state;
}

class _Summary extends StatelessWidget {
  const _Summary({required this.state, required this.light});

  final TrafficState state;
  final CrucePalette light;

  @override
  Widget build(BuildContext context) {
    final total = state.counts.fold(0, (sum, count) => sum + count);
    final (stage, target) = state.stage == 'ALL_RED' || state.active.isEmpty
        ? ('Todo rojo', 'en los cuatro accesos')
        : (
            stageLabel(state.stage),
            'para ${Access.values.where((access) => state.active.contains(access.code)).map((access) => access.label).join(' y ')}',
          );
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              text: stage,
              children: [
                TextSpan(
                  text: ' $target',
                  style: type(22, FontWeight.w600, color: light.secondary),
                ),
              ],
            ),
            style: type(
              22,
              FontWeight.w800,
              color: light.foreground,
              spacing: -.6,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            total == 1
                ? '1 vehículo detectado'
                : '${number(total)} vehículos detectados',
            style: type(13, FontWeight.w700, color: light.secondary),
          ),
        ],
      ),
    );
  }
}

class _Diagnostics extends StatelessWidget {
  const _Diagnostics({
    required this.state,
    required this.stale,
    required this.light,
  });

  final TrafficState state;
  final bool stale;
  final CrucePalette light;

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(
          stale ? 'Última lectura del controlador' : 'Controlador',
          color: light.foreground,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 24,
          runSpacing: 12,
          children: [
            _Diagnostic('Modo activo', modeLabel(state.runningMode), light),
            if (state.mode != state.runningMode)
              _Diagnostic('Modo solicitado', modeLabel(state.mode), light),
            _Diagnostic('Etapa', stageLabel(state.stage), light),
            _Diagnostic(
              'Edad de la detección',
              '${state.sensorAge.toStringAsFixed(1).replaceAll('.', ',')} s',
              light,
            ),
          ],
        ),
        if (state.reason case final reason? when reason.trim().isNotEmpty) ...[
          const SizedBox(height: 11),
          Text(
            reason,
            style: type(13, FontWeight.w700, color: light.secondary),
          ),
        ],
      ],
    ),
  );
}

class _Diagnostic extends StatelessWidget {
  const _Diagnostic(this.label, this.value, this.light);

  final String label;
  final String value;
  final CrucePalette light;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: type(11, FontWeight.w700, color: light.secondary)),
      const SizedBox(height: 3),
      Text(value, style: type(15, FontWeight.w800, color: light.foreground)),
    ],
  );
}

// Los últimos 90 s de cada acceso, igual que en el panel web. Termina en la hora del
// último latido: si el cruce deja de informar, no alarga la última luz.
class _Phases extends StatelessWidget {
  const _Phases({
    required this.events,
    required this.until,
    required this.stale,
    required this.light,
  });

  static const _window = 90;
  // Una fila por acceso, con los del mismo eje juntos.
  static const _order = [Access.north, Access.south, Access.east, Access.west];

  final List<PhaseEvent> events;
  final DateTime until;
  final bool stale;
  final CrucePalette light;

  @override
  Widget build(BuildContext context) {
    final from = until.subtract(const Duration(seconds: _window));
    final caption = type(11, FontWeight.w600, color: light.secondary);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionTitle(
            'Fases del último minuto y medio',
            color: light.foreground,
          ),
          const SizedBox(height: 10),
          // La lista de cambios que sigue trae los mismos datos en texto.
          ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final access in _order) ...[
                  const SizedBox(height: 7),
                  Text(
                    access.label,
                    style: type(12, FontWeight.w700, color: light.foreground),
                  ),
                  const SizedBox(height: 3),
                  SizedBox(
                    height: 18,
                    width: double.infinity,
                    child: CustomPaint(
                      painter: _PhasePainter(
                        phaseSpans(events, access, from, until),
                        from,
                        light,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 7),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('$_window s antes', style: caption),
                    Text('${_window ~/ 2} s antes', style: caption),
                    Text(stale ? 'último dato' : 'ahora', style: caption),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PhasePainter extends CustomPainter {
  const _PhasePainter(this.spans, this.from, this.light);

  final List<PhaseSpan> spans;
  final DateTime from;
  final CrucePalette light;

  @override
  void paint(Canvas canvas, Size size) {
    double x(DateTime at) =>
        at.difference(from).inMilliseconds /
        (_Phases._window * 1000) *
        size.width;
    for (final (:start, :end, :signal) in spans) {
      // El rojo es una línea delgada: lo que se compara es cuánto duró cada verde.
      final red = signal == Signal.red;
      final height = red ? 4.0 : size.height;
      final color = signalInk(signal, light);
      canvas.drawRect(
        Rect.fromLTWH(
          x(start),
          (size.height - height) / 2,
          math.max(1, x(end) - x(start) - 1),
          height,
        ),
        Paint()..color = red ? color.withValues(alpha: .5) : color,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PhasePainter oldDelegate) =>
      oldDelegate.from != from ||
      oldDelegate.light != light ||
      !listEquals(oldDelegate.spans, spans);
}

class _Events extends StatelessWidget {
  const _Events({
    required this.events,
    required this.failed,
    required this.retry,
    required this.light,
  });

  final List<PhaseEvent> events;
  final bool failed;
  final VoidCallback retry;
  final CrucePalette light;

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle('Últimos cambios de fase', color: light.foreground),
        if (failed)
          TextButton(
            onPressed: retry,
            style: TextButton.styleFrom(foregroundColor: light.accent),
            child: const Text('Reintentar la carga de eventos'),
          ),
        if (events.isEmpty && !failed)
          Padding(
            padding: const EdgeInsets.only(top: 9),
            child: Text(
              'Sin cambios registrados.',
              style: type(13, FontWeight.w600, color: light.secondary),
            ),
          ),
        for (final event in events) ...[
          Divider(height: 17, color: light.border),
          Row(
            children: [
              Dot(
                signalInk(switch (event.stage) {
                  'GREEN' => Signal.green,
                  'YELLOW' => Signal.yellow,
                  'ALL_RED' => Signal.red,
                  _ => Signal.unknown,
                }, light),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      [
                        stageLabel(event.stage),
                        if (event.active.isNotEmpty)
                          Access.values
                              .where(
                                (access) => event.active.contains(access.code),
                              )
                              .map((access) => access.label)
                              .join(', '),
                      ].join(' · '),
                      style: type(13, FontWeight.w700, color: light.foreground),
                    ),
                    Text(
                      [
                        if (event.reason case final reason?)
                          cutLabels[reason] ?? reason,
                        modeLabel(event.mode),
                        if (event.fallback) 'respaldo',
                      ].join(' · '),
                      style: type(11, FontWeight.w600, color: light.secondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                clock(event.at),
                style: type(12, FontWeight.w700, color: light.secondary),
              ),
            ],
          ),
        ],
      ],
    ),
  );
}
