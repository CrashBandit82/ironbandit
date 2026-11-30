import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../data/models.dart';
import 'theme.dart';
import 'trend_chart.dart';
import 'widgets.dart';

class WeightTab extends StatefulWidget {
  const WeightTab({super.key});

  @override
  State<WeightTab> createState() => _WeightTabState();
}

class _WeightTabState extends State<WeightTab> {
  WeightHistory? _history;
  Object? _error;
  final _weight = TextEditingController();
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _weight.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final h = await context.api.weightHistory();
      if (!mounted) return;
      setState(() => _history = h);
      if (h.latest != null && _weight.text.isEmpty) _weight.text = fmtNum(context, h.latest!);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save() async {
    final kg = parseNum(_weight.text);
    if (kg == null || kg <= 0) return;
    setState(() => _busy = true);
    try {
      await context.api.logWeight(kg);
      if (mounted) showMsg(context, context.t.weightSaved);
      await _load();
    } on Object catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit(WeightEntry e) async {
    final t = context.t;
    final v = await showDialog<String>(
      context: context,
      builder: (_) => PromptDialog(
        title: DateFormat.yMMMEd(context.locale).format(e.date),
        label: t.weightKg,
        initial: fmtNum(context, e.kg),
        numeric: true,
        suffix: 'kg',
      ),
    );
    final kg = parseNum(v ?? '');
    if (kg == null || kg <= 0 || !mounted) return;
    await context.api.updateWeight(e.id, kg);
    await _load();
  }

  Future<void> _delete(WeightEntry e) async {
    final date = DateFormat.yMd(Localizations.localeOf(context).toLanguageTag()).format(e.date);
    if (!await confirm(context, context.t.weightDeleteConfirm(date)) || !mounted) return;
    try {
      await context.api.deleteWeight(e.id);
    } on Object catch (err) {
      if (mounted) showError(context, err);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final h = _history;
    final locale = Localizations.localeOf(context).toLanguageTag();
    return SafeArea(
      child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          children: [
            PageWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(t.weightTitle, style: context.tt.headlineSmall),
                  ),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(t.weightToday, style: context.tt.titleSmall),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _weight,
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  style: context.tt.titleMedium,
                                  decoration: InputDecoration(
                                    labelText: t.weightKg,
                                    suffixText: 'kg',
                                    hintText: fmtNum(context, 75.5),
                                  ),
                                  onSubmitted: (_) => _save(),
                                ),
                              ),
                              const SizedBox(width: 10),
                              SizedBox(
                                width: 120,
                                child: GradientButton(label: t.save, height: 52, busy: _busy, onPressed: _save),
                              ),
                            ],
                          ),
                          if (h != null && h.entries.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _stat(t.weightCurrent, '${fmtNum(context, h.latest!)} kg', context.c.text),
                                  _stat(t.weightStart, '${fmtNum(context, h.start!)} kg', context.c.soft),
                                  _trendStat(context, h.trend),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (h == null)
                    LoadState(error: _error, onRetry: _load)
                  else ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(t.weightChartTitle, style: context.tt.titleSmall),
                            const SizedBox(height: 12),
                            if (h.entries.length < 2)
                              SizedBox(
                                height: 100,
                                child: Center(
                                  child: Text(t.weightChartMin, style: TextStyle(color: context.c.faint)),
                                ),
                              )
                            else
                              SizedBox(
                                height: 140,
                                width: double.infinity,
                                child: Semantics(
                                  label:
                                      '${t.weightChartTitle}: ${t.weightStart} ${fmtNum(context, h.start!)} kg, ${t.weightCurrent} ${fmtNum(context, h.latest!)} kg',
                                  excludeSemantics: true,
                                  child: CustomPaint(
                                    painter: TrendChart(
                                      [for (final e in h.entries) (e.date, e.kg)],
                                      DateFormat.Md(locale),
                                      (v) => fmtNum(context, v),
                                      context.c,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (h.entries.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      SectionLabel(t.weightEntries),
                      Card(
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            for (final (i, e) in h.entries.reversed.indexed) ...[
                              if (i > 0) const Divider(),
                              ListTile(
                                dense: true,
                                onTap: () => _edit(e),
                                title: Text(DateFormat.yMMMEd(locale).format(e.date)),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '${fmtNum(context, e.kg)} kg',
                                      style: context.tt.titleSmall!.copyWith(fontWeight: FontWeight.w700),
                                    ),
                                    IconButton(
                                      tooltip: t.delete,
                                      onPressed: () => _delete(e),
                                      icon: const Icon(Icons.close, size: 20),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String label, String value, Color color, {IconData? icon}) => Expanded(
    child: Container(
      margin: const EdgeInsets.symmetric(horizontal: 3),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
      decoration: BoxDecoration(color: context.c.inset, borderRadius: BorderRadius.circular(10)),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(label, textAlign: TextAlign.center, style: context.tt.labelSmall!.copyWith(letterSpacing: 0)),
          const SizedBox(height: 2),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (icon != null) Icon(icon, size: 18, color: color),
              Text(
                value,
                textAlign: TextAlign.center,
                style: context.tt.titleSmall!.copyWith(fontWeight: FontWeight.w800, color: color),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _trendStat(BuildContext context, double? trend) {
    final c = context.c;
    final label = context.t.weightTrend;
    if (trend == null) return _stat(label, '—', c.muted);
    // neutral colors: gaining or losing can both be the goal
    final icon = trend < -0.1
        ? Icons.trending_down
        : trend > 0.1
        ? Icons.trending_up
        : Icons.trending_flat;
    return _stat(label, '${fmtNum(context, trend.abs())} kg', c.soft, icon: icon);
  }
}
