import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/models.dart';
import 'theme.dart';
import 'trend_chart.dart';
import 'widgets.dart';

/// Opens the history of [exercise]: records, a chart and every training.
Future<void> openExerciseHistory(BuildContext context, Exercise exercise) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ExerciseHistoryPage(exercise: exercise)));

class ExerciseHistoryPage extends StatefulWidget {
  const ExerciseHistoryPage({super.key, required this.exercise});

  final Exercise exercise;

  @override
  State<ExerciseHistoryPage> createState() => _ExerciseHistoryPageState();
}

/// One line of the chart: its name, unit and a value per training.
typedef _Series = (String, String, List<(DateTime, double)>);

class _ExerciseHistoryPageState extends State<ExerciseHistoryPage> {
  ExerciseHistory? _history;
  Object? _error;
  var _series = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final h = await context.api.exerciseHistory(widget.exercise.id);
      if (mounted) setState(() => _history = h);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final h = _history;
    return Scaffold(
      appBar: AppBar(title: Text(widget.exercise.name)),
      body: SafeArea(
        top: false,
        child: h == null
            ? LoadState(error: _error, onRetry: _load)
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  PageWidth(
                    child: h.sessions.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 40),
                            child: Text(
                              t.historyEmpty,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: context.c.muted),
                            ),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _records(context, h),
                              const SizedBox(height: 16),
                              _chart(context, h),
                              const SizedBox(height: 16),
                              SectionLabel(t.historySessions),
                              for (final s in h.sessions.reversed) _session(context, s),
                            ],
                          ),
                  ),
                ],
              ),
      ),
    );
  }

  String _kg(double v) => '${fmtNum(context, v, 2)} kg';

  Widget _records(BuildContext context, ExerciseHistory h) {
    final t = context.t;
    final items = [
      if (h.heaviest != null) (t.recHeaviest, fmtSet(context, h.heaviest!.reps!, h.heaviest!.value), h.heaviest!),
      if (h.oneRepMax != null) (t.recOneRepMax, _kg(h.oneRepMax!.value), h.oneRepMax!),
      if (h.mostReps != null) (t.recMostReps, fmtNum(context, h.mostReps!.value, 0), h.mostReps!),
      if (h.bestVolume != null) (t.recVolume, '${fmtNum(context, h.bestVolume!.value)} kg', h.bestVolume!),
      if (h.longest != null) (t.recLongest, '${fmtNum(context, h.longest!.value)} min', h.longest!),
      if (h.farthest != null) (t.recFarthest, '${fmtNum(context, h.farthest!.value, 2)} km', h.farthest!),
    ];
    final date = DateFormat.yMMMd(context.locale);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.emoji_events_outlined, size: 20, color: context.c.accent),
                const SizedBox(width: 8),
                Text(t.historyRecords, style: context.tt.titleSmall),
              ],
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, box) => Wrap(
                spacing: 12,
                runSpacing: 14,
                children: [
                  for (final (label, value, best) in items)
                    SizedBox(
                      width: (box.maxWidth - 12) / 2,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            value,
                            style: context.tt.titleMedium!.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                          ),
                          Text(label, style: context.tt.labelMedium),
                          Text(date.format(best.day), style: context.tt.bodySmall),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (h.oneRepMax != null) ...[
              const SizedBox(height: 12),
              Text(t.oneRepMaxHint(ExerciseHistory.oneRepMaxReps), style: context.tt.bodySmall),
            ],
          ],
        ),
      ),
    );
  }

  List<_Series> _allSeries(ExerciseHistory h) {
    final t = context.t;
    List<(DateTime, double)> points(double? Function(HistorySession) value) => [
      for (final s in h.sessions)
        if ((value(s) ?? 0) > 0) (s.day, value(s)!),
    ];
    final series = <_Series>[
      (t.chartTopWeight, 'kg', points((s) => s.topWeight)),
      (t.volume, 'kg', points((s) => s.volume)),
      if (h.heaviest == null) (t.chartReps, '', points((s) => s.reps.toDouble())),
      (t.chartDistance, 'km', points((s) => s.distanceKm)),
      (t.chartDuration, 'min', points((s) => s.durationMin)),
    ];
    return [
      for (final s in series)
        if (s.$3.isNotEmpty) s,
    ];
  }

  Widget _chart(BuildContext context, ExerciseHistory h) {
    final t = context.t;
    final all = _allSeries(h);
    if (all.isEmpty) return const SizedBox.shrink();
    final i = _series.clamp(0, all.length - 1);
    final (name, unit, points) = all[i];
    // 2 decimals like the sets ("58.75 kg")
    String value(double v) => unit.isEmpty ? fmtNum(context, v, 0) : '${fmtNum(context, v, unit == 'min' ? 1 : 2)} $unit';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(t.historyChart, style: context.tt.titleSmall),
            if (all.length > 1) ...[
              const SizedBox(height: 12),
              SegmentedButton<int>(
                showSelectedIcon: false,
                segments: [for (final (j, s) in all.indexed) ButtonSegment(value: j, label: Text(s.$1))],
                selected: {i},
                onSelectionChanged: (v) => setState(() => _series = v.first),
              ),
            ],
            const SizedBox(height: 12),
            if (points.length < 2)
              SizedBox(
                height: 100,
                child: Center(child: Text(t.weightChartMin, style: TextStyle(color: context.c.faint))),
              )
            else
              SizedBox(
                height: 160,
                width: double.infinity,
                child: Semantics(
                  label: '$name: ${value(points.first.$2)} … ${value(points.last.$2)}',
                  excludeSemantics: true,
                  child: CustomPaint(painter: TrendChart(points, DateFormat.Md(context.locale), value, context.c)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _session(BuildContext context, HistorySession s) {
    final c = context.c;
    final cardio = [
      if (s.durationMin != null) '${fmtNum(context, s.durationMin!)} min',
      if (s.distanceKm != null) '${fmtNum(context, s.distanceKm!, 2)} km',
    ];
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(DateFormat.yMMMEd(context.locale).format(s.day), style: context.tt.titleSmall),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final set in s.sets) Tag(fmtSet(context, set.reps, set.weightKg), color: c.soft),
                if (cardio.isNotEmpty) Tag(cardio.join(' · '), color: c.soft),
              ],
            ),
            if (s.volume > 0) ...[
              const SizedBox(height: 6),
              Text('${context.t.volume}: ${fmtNum(context, s.volume)} kg', style: context.tt.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}
