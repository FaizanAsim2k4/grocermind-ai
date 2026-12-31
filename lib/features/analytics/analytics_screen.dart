import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/consumption_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/motion.dart';
import '../../core/widgets/skeleton.dart';
import '../../models/grocery_item.dart';
import 'analytics_engine.dart';

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
  'September', 'October', 'November', 'December'
];

const _categoryColors = <ItemCategory, Color>{
  ItemCategory.dairy: Color(0xFF3F6FB5),
  ItemCategory.produce: Color(0xFF1E6B52),
  ItemCategory.meat: Color(0xFFD94B2B),
  ItemCategory.bakery: Color(0xFFE0A100),
  ItemCategory.pantry: Color(0xFF8D6E63),
  ItemCategory.beverages: Color(0xFF2A9D8F),
  ItemCategory.snacks: Color(0xFFB5527A),
  ItemCategory.household: Color(0xFF7A4FA3),
  ItemCategory.cooked: Color(0xFFC4622D),
  ItemCategory.other: Color(0xFF5E6F67),
};

class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({super.key});

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  final AnalyticsEngine _engine = AnalyticsEngine();
  late DateTime _month = _thisMonth();

  static DateTime _thisMonth() {
    final n = DateTime.now();
    return DateTime(n.year, n.month);
  }

  bool get _isCurrentMonth => _month == _thisMonth();

  void _shift(int by) =>
      setState(() => _month = DateTime(_month.year, _month.month + by));

  Future<void> _loadDemo() async {
    final messenger = ScaffoldMessenger.of(context);
    await context.read<ConsumptionService>().addSampleHistory();
    messenger.showSnackBar(
      const SnackBar(content: Text('Demo usage history added.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final usage = context.watch<ConsumptionService>();
    final summary = _engine.summarize(usage.events, _month);

    return Scaffold(
      appBar: AppBar(title: const Text('Analytics')),
      body: SafeArea(
        child: FadeSwitcher(
          child: usage.loading
              ? const SkeletonChartPage(key: ValueKey('loading'))
              : ListView(
                  key: const ValueKey('content'),
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  children: [
                    _monthBar(),
                    const SizedBox(height: 12),
                    if (summary.isEmpty)
                      _empty(usage.events.isEmpty)
                    else
                      ..._content(summary),
                  ],
                ),
        ),
      ),
    );
  }

  // --------------------------------------------------------- month filter

  Widget _monthBar() {
    return Row(
      children: [
        IconButton(
          tooltip: 'Previous month',
          icon: const Icon(Icons.chevron_left),
          onPressed: () => _shift(-1),
        ),
        Expanded(
          child: Text(
            '${_months[_month.month - 1]} ${_month.year}',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        IconButton(
          tooltip: 'Next month',
          icon: const Icon(Icons.chevron_right),
          onPressed: _isCurrentMonth ? null : () => _shift(1),
        ),
      ],
    );
  }

  Widget _empty(bool noDataAtAll) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.mint,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          const Icon(Icons.insights_outlined,
              size: 40, color: AppColors.basil),
          const SizedBox(height: 12),
          Text('No usage recorded this month',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            noDataAtAll
                ? 'Usage is recorded when you lower an item\'s quantity or '
                    'say "use 2 eggs". Load demo history to see the charts.'
                : 'Try another month with the arrows above.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          if (noDataAtAll) ...[
            const SizedBox(height: 12),
            FilledButton(
                onPressed: _loadDemo, child: const Text('Load demo history')),
          ],
        ],
      ),
    );
  }

  // -------------------------------------------------------------- content

  List<Widget> _content(MonthlySummary s) {
    final change = s.changeVsPrevious;
    final changeText = change == null
        ? 'No data last month'
        : '${change >= 0 ? '+' : ''}${(change * 100).round()}% vs last month';
    final top = s.topItems.first;

    return [
      Row(
        children: [
          Expanded(
              child: _statCard('Usage records', '${s.records}', changeText)),
          const SizedBox(width: 12),
          Expanded(
              child: _statCard('Different items', '${s.distinctItems}', null)),
        ],
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(child: _statCard('Most used', top.name, '${top.times} times')),
          const SizedBox(width: 12),
          Expanded(
            child: _statCard(
              'Busiest day',
              s.busiestDay == 0
                  ? '-'
                  : '${s.busiestDay} ${_months[s.month.month - 1].substring(0, 3)}',
              null,
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      _card('Most used items', 'How many times each item was used',
          _topItemsChart(s)),
      const SizedBox(height: 16),
      _card('Usage through the month', 'Usage records per day',
          _trendChart(s)),
      const SizedBox(height: 16),
      _card('By category', 'Share of usage records', _categoryChart(s)),
      const SizedBox(height: 16),
      _card('Totals by item', 'Quantity used this month', _totals(s)),
      const SizedBox(height: 8),
      ExpansionTile(
        title: Text('Usage log (${s.log.length})'),
        tilePadding: EdgeInsets.zero,
        shape: const Border(),
        collapsedShape: const Border(),
        children: [
          for (final e in s.log.take(20))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(e.name),
              subtitle: Text(
                  '${e.at.day}/${e.at.month}  ${TimeOfDay.fromDateTime(e.at).format(context)}'),
              trailing: Text('${formatQty(e.quantity)} ${e.unit}',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
        ],
      ),
    ];
  }

  Widget _statCard(String label, String value, String? sub) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 4),
          Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppColors.ink)),
          if (sub != null)
            Text(sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    );
  }

  Widget _card(String title, String subtitle, Widget child) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }

  // --------------------------------------------------------------- charts

  static const _axisStyle = TextStyle(fontSize: 11, color: AppColors.muted);

  FlTitlesData _titles({
    required double yInterval,
    required Widget Function(double, TitleMeta) bottom,
    double? xInterval,
  }) {
    return FlTitlesData(
      topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
      rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
      leftTitles: AxisTitles(
        sideTitles: SideTitles(
          showTitles: true,
          reservedSize: 28,
          interval: yInterval,
          getTitlesWidget: (v, meta) =>
              Text(v.toInt().toString(), style: _axisStyle),
        ),
      ),
      bottomTitles: AxisTitles(
        sideTitles: SideTitles(
          showTitles: true,
          reservedSize: 28,
          interval: xInterval,
          getTitlesWidget: bottom,
        ),
      ),
    );
  }

  double _niceInterval(double max) => math.max(1, (max / 4).ceilToDouble());

  Widget _topItemsChart(MonthlySummary s) {
    final items = s.topItems.take(5).toList();
    final interval = _niceInterval(items.first.times.toDouble());
    final maxY = (items.first.times / interval).ceil() * interval + interval;

    String short(String n) => n.length > 7 ? '${n.substring(0, 6)}…' : n;

    return SizedBox(
      height: 200,
      child: BarChart(
        BarChartData(
          maxY: maxY,
          alignment: BarChartAlignment.spaceAround,
          borderData: FlBorderData(show: false),
          gridData: FlGridData(
            show: true,
            drawVerticalLine: false,
            horizontalInterval: interval,
          ),
          titlesData: _titles(
            yInterval: interval,
            bottom: (v, meta) {
              final i = v.toInt();
              if (i < 0 || i >= items.length) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(short(items[i].name), style: _axisStyle),
              );
            },
          ),
          barGroups: [
            for (var i = 0; i < items.length; i++)
              BarChartGroupData(
                x: i,
                barRods: [
                  BarChartRodData(
                    toY: items[i].times.toDouble(),
                    color: _categoryColors[items[i].category],
                    width: 22,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _trendChart(MonthlySummary s) {
    final maxCount = s.dailyCounts.reduce(math.max).toDouble();
    final interval = _niceInterval(maxCount);
    final maxY = (maxCount / interval).ceil() * interval + interval;

    return SizedBox(
      height: 200,
      child: LineChart(
        LineChartData(
          minX: 1,
          maxX: s.dailyCounts.length.toDouble(),
          minY: 0,
          maxY: maxY,
          borderData: FlBorderData(show: false),
          gridData: FlGridData(
            show: true,
            drawVerticalLine: false,
            horizontalInterval: interval,
          ),
          titlesData: _titles(
            yInterval: interval,
            xInterval: 5,
            bottom: (v, meta) => Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(v.toInt().toString(), style: _axisStyle),
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: [
                for (var d = 0; d < s.dailyCounts.length; d++)
                  FlSpot((d + 1).toDouble(), s.dailyCounts[d].toDouble()),
              ],
              isCurved: true,
              curveSmoothness: 0.2,
              preventCurveOverShooting: true,
              color: AppColors.basil,
              barWidth: 3,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(
                show: true,
                color: AppColors.basil.withValues(alpha: 0.12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _categoryChart(MonthlySummary s) {
    final entries = s.categoryCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final total = entries.fold<int>(0, (sum, e) => sum + e.value);

    return Column(
      children: [
        SizedBox(
          height: 170,
          child: PieChart(
            PieChartData(
              sectionsSpace: 2,
              centerSpaceRadius: 36,
              sections: [
                for (final e in entries)
                  PieChartSectionData(
                    value: e.value.toDouble(),
                    color: _categoryColors[e.key],
                    radius: 40,
                    title: e.value / total >= 0.08
                        ? '${(e.value / total * 100).round()}%'
                        : '',
                    titleStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Colors.white),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          runSpacing: 8,
          children: [
            for (final e in entries)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: _categoryColors[e.key],
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text('${e.key.label} (${e.value})',
                      style: Theme.of(context).textTheme.bodyMedium),
                ],
              ),
          ],
        ),
      ],
    );
  }

  Widget _totals(MonthlySummary s) {
    return Column(
      children: [
        for (final i in s.topItems)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Icon(i.category.icon, size: 20, color: AppColors.basil),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(i.name,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                Text(
                  '${formatQty(double.parse(i.totalQuantity.toStringAsFixed(1)))} ${i.unit}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 12),
                Text('${i.times}×',
                    style: Theme.of(context).textTheme.bodyMedium),
              ],
            ),
          ),
      ],
    );
  }
}
