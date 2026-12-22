import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'design.dart';
import 'traffic_data.dart';

class StatisticsPage extends StatefulWidget {
  const StatisticsPage({super.key, required this.repository});

  final TrafficRepository? repository;

  @override
  State<StatisticsPage> createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage> {
  DateTime get _today {
    final now = chileTime(DateTime.now());
    return DateTime.utc(now.year, now.month, now.day);
  }

  late DateTime _end = _today;
  late DateTime _start = _end.subtract(const Duration(days: 6));
  Access? _access;
  int _request = 0;
  bool _showIncidents = false;
  TrafficStats? _data;
  IncidentStats? _incidents;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
      _data = null;
      _incidents = null;
    });
    try {
      final repository = widget.repository;
      TrafficStats? data;
      IncidentStats? incidents;
      if (_showIncidents) {
        incidents = repository == null
            ? IncidentStats.preview(_start, _end)
            : await repository
                  .incidentStats(_start, _end)
                  .timeout(const Duration(seconds: 12));
      } else {
        data = repository == null
            ? TrafficStats.preview(_start, _end, _access)
            : await repository
                  .stats(_start, _end, _access)
                  .timeout(const Duration(seconds: 12));
      }
      if (!mounted || request != _request) return;
      setState(() {
        _data = data;
        _incidents = incidents;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  Future<void> _selectDates() async {
    final today = _today;
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(today.year, today.month, today.day),
      initialDateRange: DateTimeRange(
        start: DateTime(_start.year, _start.month, _start.day),
        end: DateTime(_end.year, _end.month, _end.day),
      ),
      helpText: 'Período de estadísticas',
      saveText: 'Aplicar',
    );
    if (range == null || !mounted) return;
    final start = DateTime.utc(
      range.start.year,
      range.start.month,
      range.start.day,
    );
    final end = DateTime.utc(range.end.year, range.end.month, range.end.day);
    if (end.difference(start).inDays > 365) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Selecciona hasta un año.')));
      return;
    }
    _start = start;
    _end = end;
    await _load();
  }

  void _preset(DateTime start) {
    _end = _today;
    _start = start;
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final format = DateFormat('d MMM y', 'es_CL');
    final incidents = _incidents;
    final today = _today;
    final monthly = _end.difference(_start).inDays >= maxDailyBars;
    return PageBody(
      refresh: _load,
      children: [
        PageHeader(
          title: 'Estadísticas',
          subtitle: _showIncidents
              ? 'Incidencias reportadas del cruce'
              : 'Flujo vehicular del cruce central',
        ),
        const SizedBox(height: 16),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: [
            for (final (value, label) in [
              (false, 'Tráfico'),
              (true, 'Incidencias'),
            ])
              ButtonSegment(
                value: value,
                label: Text(label, style: type(14, FontWeight.w700)),
              ),
          ],
          selected: {_showIncidents},
          onSelectionChanged: (selection) {
            _showIncidents = selection.single;
            unawaited(_load());
          },
        ),
        const SizedBox(height: 12),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 7,
                runSpacing: 5,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final (start, label) in [
                    (today, 'Hoy'),
                    (today.subtract(const Duration(days: 6)), '7 días'),
                    (today.subtract(const Duration(days: 29)), '30 días'),
                    (DateTime.utc(today.year), 'Este año'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: _start == start && _end == today,
                      onSelected: (_) => _preset(start),
                    ),
                  OutlinedButton.icon(
                    onPressed: _selectDates,
                    icon: const Icon(Icons.date_range_outlined, size: 17),
                    label: const Text('Fechas'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 16,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    _start == _end
                        ? format.format(_start)
                        : '${format.format(_start)} – ${format.format(_end)}',
                    style: type(
                      13,
                      FontWeight.w700,
                      color: CrucePalette.of(context).secondary,
                    ),
                  ),
                  // Las incidencias son del cruce completo: no se reportan por acceso.
                  if (!_showIncidents)
                    DropdownButton<Access?>(
                      value: _access,
                      isDense: true,
                      items: [
                        const DropdownMenuItem(
                          value: null,
                          child: Text('Todos los accesos'),
                        ),
                        for (final access in Access.values)
                          DropdownMenuItem(
                            value: access,
                            child: Text(access.label),
                          ),
                      ],
                      onChanged: (access) {
                        _access = access;
                        unawaited(_load());
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_loading) const LinearProgressIndicator(),
        if (_failed)
          Notice(
            'No se pudieron cargar las estadísticas.',
            alert: true,
            action: TextButton(
              onPressed: _load,
              child: const Text('Reintentar'),
            ),
          ),
        if (incidents != null) ...[
          _IncidentTotals(incidents),
          const SizedBox(height: 14),
          if (incidents.total == 0)
            const Notice('No se recibieron incidencias en este período.')
          else ...[
            // Con un solo día, el gráfico repetiría la primera cifra.
            if (incidents.days.length > 1) ...[
              _BarChart(
                title: monthly
                    ? 'Incidencias recibidas por mes'
                    : 'Incidencias recibidas por día',
                names: const ['Incidencias'],
                bars: dayBars(_start, [
                  for (final count in incidents.days) [count],
                ]),
              ),
              const SizedBox(height: 14),
            ],
            _IncidentTypes(incidents),
          ],
        ],
        if (data != null) ...[
          _Totals(data),
          const SizedBox(height: 14),
          if (data.total == 0)
            const Notice('No hay conteos de vehículos en este período.'),
          if (data.total > 0) ...[
            _BarChart(
              title: data.hourly
                  ? 'Vehículos por hora'
                  : monthly
                  ? 'Vehículos por mes'
                  : 'Vehículos por día',
              names: vehicleLabels.values.toList(),
              bars: data.hourly
                  ? _intervalBars(data.series)
                  : dayBars(_start, [
                      for (final day in data.series)
                        [day.autos, day.pickups, day.buses],
                    ]),
            ),
            const SizedBox(height: 14),
            _BarChart(
              title: 'Perfil por hora del día',
              names: vehicleLabels.values.toList(),
              bars: _intervalBars(data.profile),
            ),
          ],
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final access = _Breakdown('Vehículos por acceso', {
                for (final value in Access.values.where(
                  (value) => _access == null || value == _access,
                ))
                  value.label: data.byAccess[value.code] ?? 0,
              });
              final vehicle = _Breakdown('Vehículos por tipo', {
                for (final item in vehicleLabels.entries)
                  item.value: data.byVehicle[item.key] ?? 0,
              });
              if (constraints.maxWidth < 570) {
                return Column(
                  children: [access, const SizedBox(height: 14), vehicle],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: access),
                  const SizedBox(width: 14),
                  Expanded(child: vehicle),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          _CutBars(data.cuts),
        ],
      ],
    );
  }
}

class _Totals extends StatelessWidget {
  const _Totals(this.data);

  final TrafficStats data;

  @override
  Widget build(BuildContext context) {
    final totalCuts = data.cuts.values.fold(0, (sum, count) => sum + count);
    final noDemand = data.cuts['sin_demanda'] ?? 0;
    final percent = totalCuts == 0
        ? '—'
        : '${(100 * noDemand / totalCuts).round()} %';
    return Panel(
      child: Wrap(
        spacing: 30,
        runSpacing: 16,
        children: [
          _Total(number(data.total), 'Vehículos contados'),
          _Total(number(noDemand), 'Cortes sin demanda'),
          _Total(percent, 'De los cortes de verde'),
        ],
      ),
    );
  }
}

List<ChartBar> _intervalBars(List<TrafficInterval> series) => [
  for (final item in series)
    ChartBar(item.label, [item.autos, item.pickups, item.buses]),
];

class _IncidentTotals extends StatelessWidget {
  const _IncidentTotals(this.data);

  final IncidentStats data;

  @override
  Widget build(BuildContext context) => Panel(
    child: Wrap(
      spacing: 30,
      runSpacing: 16,
      children: [
        _Total(number(data.total), 'Incidencias recibidas'),
        _Total(number(data.total - data.resolved), 'Siguen pendientes'),
        _Total(
          switch (data.resolutionMinutes) {
            final minutes? => durationLabel(minutes),
            null => '—',
          },
          data.resolved == 0
              ? 'Aún no hay resueltas'
              : 'Tiempo hasta resolverlas (mediana)',
        ),
      ],
    ),
  );
}

// Mismas cifras de la tabla del panel web: "recibidas" es el total, también las ya
// resueltas, y el resto lo reparte por estado actual. En el teléfono no caben cinco
// columnas, así que el reparto va bajo cada tipo.
class _IncidentTypes extends StatelessWidget {
  const _IncidentTypes(this.data);

  final IncidentStats data;

  @override
  Widget build(BuildContext context) {
    final note = type(
      12,
      FontWeight.w700,
      color: CrucePalette.of(context).secondary,
    );
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionTitle('Incidencias por tipo y estado'),
          const SizedBox(height: 4),
          Text(
            'Cuántas se recibieron en el período y en qué estado están ahora.',
            style: note,
          ),
          for (final MapEntry(key: code, value: name)
              in incidentTypes.entries) ...[
            const Divider(height: 24),
            Row(
              children: [
                Expanded(child: Text(name, style: type(15, FontWeight.w700))),
                const SizedBox(width: 8),
                Text(
                  '${number(data.received(code))} recibidas',
                  style: type(15, FontWeight.w800),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              '${number(data.count(code, 'recibida'))} sin revisar · '
              '${number(data.count(code, 'en_revision'))} en revisión · '
              '${number(data.count(code, 'resuelta'))} resueltas',
              style: note,
            ),
          ],
        ],
      ),
    );
  }
}

class _Total extends StatelessWidget {
  const _Total(this.value, this.label);

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(value, style: figure(36)),
      const SizedBox(height: 4),
      Text(
        label,
        style: type(
          12,
          FontWeight.w700,
          color: CrucePalette.of(context).secondary,
        ),
      ),
    ],
  );
}

class _BarChart extends StatelessWidget {
  const _BarChart({
    required this.title,
    required this.names,
    required this.bars,
  });

  final String title;

  /// Nombre de cada serie, en el orden de [ChartBar.values].
  final List<String> names;
  final List<ChartBar> bars;

  @override
  Widget build(BuildContext context) {
    if (bars.isEmpty) return const SizedBox.shrink();
    final palette = CrucePalette.of(context);
    final colors = palette.isNight
        ? const [Color(0xFFD8F477), Color(0xFF76BD96), Color(0xFFADC6EA)]
        : const [Color(0xFF286748), Color(0xFF76A67F), Color(0xFFC1D8A5)];
    final marks = axisMarks(
      bars.fold(0, (peak, bar) => math.max(peak, bar.total)),
    );
    final longest = bars.fold(
      0,
      (length, bar) => math.max(length, bar.label.length),
    );
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionTitle(title),
          // Con una sola serie, la leyenda repetiría el título.
          if (names.length > 1) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 13,
              runSpacing: 6,
              children: [
                for (final (index, label) in names.indexed)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Dot(colors[index]),
                      const SizedBox(width: 5),
                      Text(
                        label,
                        style: type(
                          11,
                          FontWeight.w700,
                          color: CrucePalette.of(context).secondary,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
          const SizedBox(height: 15),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = math.max(
                constraints.maxWidth - 41,
                bars.length * 8.0,
              );
              final step = math.max(
                1,
                (bars.length * (longest * 6 + 10) / width).ceil(),
              );
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 34,
                    height: 152,
                    // Cada número queda centrado en su línea.
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        for (final value in marks)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 152 * value / marks.last,
                            child: FractionalTranslation(
                              translation: const Offset(0, .5),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  number(value),
                                  style: type(
                                    10,
                                    FontWeight.w700,
                                    color: palette.secondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: width,
                        child: Column(
                          children: [
                            SizedBox(
                              height: 152,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Column(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      for (final _ in marks)
                                        const Divider(height: 1),
                                    ],
                                  ),
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      for (final bar in bars)
                                        Expanded(
                                          child: _Bar(
                                            bar: bar,
                                            names: names,
                                            ceiling: marks.last,
                                            colors: colors,
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 5),
                            Row(
                              children: [
                                for (
                                  var index = 0;
                                  index < bars.length;
                                  index += step
                                )
                                  Expanded(
                                    flex: math.min(step, bars.length - index),
                                    child: Text(
                                      bars[index].label,
                                      maxLines: 1,
                                      overflow: TextOverflow.clip,
                                      style: type(
                                        9,
                                        FontWeight.w700,
                                        color: CrucePalette.of(
                                          context,
                                        ).secondary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.bar,
    required this.names,
    required this.ceiling,
    required this.colors,
  });

  final ChartBar bar;
  final List<String> names;
  final int ceiling;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) => Tooltip(
    triggerMode: TooltipTriggerMode.tap,
    message: [
      if (names.length > 1)
        '${bar.detail} · Total: ${number(bar.total)}'
      else
        bar.detail,
      for (final (index, name) in names.indexed)
        '$name: ${number(bar.values[index])}',
    ].join('\n'),
    child: Container(
      color: Colors.transparent,
      padding: const EdgeInsets.symmetric(horizontal: 1.5),
      alignment: Alignment.bottomCenter,
      child: LayoutBuilder(
        builder: (context, constraints) => ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 54),
          child: SizedBox(
            width: double.infinity,
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(3),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (index, value)
                      in bar.values.indexed.toList().reversed)
                    SizedBox(
                      height: 152 * value / ceiling,
                      width: double.infinity,
                      child: ColoredBox(color: colors[index]),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Breakdown extends StatelessWidget {
  const _Breakdown(this.title, this.entries);

  final String title;
  final Map<String, int> entries;

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(title),
        for (final item in entries.entries) ...[
          const Divider(height: 20),
          Row(
            children: [
              Expanded(child: Text(item.key)),
              Text(number(item.value), style: type(15, FontWeight.w800)),
            ],
          ),
        ],
      ],
    ),
  );
}

class _CutBars extends StatelessWidget {
  const _CutBars(this.cuts);

  final Map<String, int> cuts;

  @override
  Widget build(BuildContext context) {
    final palette = CrucePalette.of(context);
    final note = type(12, FontWeight.w600, color: palette.secondary);
    final sorted = cuts.entries.where((item) => item.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final marks = axisMarks(sorted.isEmpty ? 0 : sorted.first.value);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionTitle('Cortes de verde por motivo'),
          const SizedBox(height: 3),
          Text(
            'Corresponden al cruce completo, aunque se filtre un acceso.',
            style: note,
          ),
          if (sorted.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 9),
              child: Text('Sin cortes registrados en el período.'),
            )
          else ...[
            for (final item in sorted) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      cutLabels[item.key] ?? item.key,
                      style: type(14, FontWeight.w600),
                    ),
                  ),
                  Text(number(item.value), style: type(15, FontWeight.w800)),
                ],
              ),
              const SizedBox(height: 4),
              SizedBox(
                height: 14,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (final _ in marks)
                          VerticalDivider(width: 1, color: palette.border),
                      ],
                    ),
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: item.value / marks.last,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: palette.accent,
                          borderRadius: const BorderRadius.horizontal(
                            right: Radius.circular(3),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final mark in marks)
                  Text(
                    number(mark),
                    style: type(10, FontWeight.w700, color: palette.secondary),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
