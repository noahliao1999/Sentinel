import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/ui.dart';
import '../analysis/market_repository.dart';
import '../analysis/market_widgets.dart';
import '../settings/settings_page.dart';
import 'macro_sections.dart';

/// 大盘情绪独立视图（核心参考指标）：
/// ① 市场温度：0-100 八维度加权刻度、四档定性、历史走势与计算规则
/// ② 五大宏观维度：指数与量能、资金流向、情绪结构、海外与美联储、消息与政策
/// ③ AI 宏观解读：把市场温度与宏观数据交给用户自配模型分析
/// 右上角极简日期按钮选交易日，选中即自动取数；单项不可用只显示降级说明。
class MacroMarketView extends StatefulWidget {
  const MacroMarketView({
    super.key,
    required this.baseUrl,
    this.repository,
    this.initialDay,
  });

  final String baseUrl;

  /// 测试时可注入假的仓库，避免真实网络请求。
  final MarketRepository? repository;

  /// 可选初始交易日；不在本地交易日列表时回退最近一日。
  final String? initialDay;

  @override
  State<MacroMarketView> createState() => _MacroMarketViewState();
}

class _MacroMarketViewState extends MarketDataState<MacroMarketView> {
  ApiClient? _api;
  late final MarketRepository _marketRepo;
  MacroSnapshot? _snapshot;

  @override
  MarketRepository get repo => _marketRepo;

  @override
  String? get initialDay => widget.initialDay;

  @override
  Future<void> initRepository() async {
    if (widget.repository != null) {
      _marketRepo = widget.repository!;
      return;
    }
    _api = ApiClient(baseUrl: widget.baseUrl);
    _marketRepo = MarketRepository(_api!);
  }

  @override
  Future<void> reload() => _fetch();

  Future<void> _fetch() async {
    if (selectedDay == null) {
      setResult(note: null, error: null);
      return;
    }
    if (mounted) setState(() => loading = true);
    try {
      final snap = await repo.macroSnapshot(day: selectedDay);
      if (!mounted) return;
      setState(() {
        _snapshot = snap;
        error = null;
        loading = false;
      });
    } catch (e) {
      setResult(error: e.toString());
    }
  }

  // ---------------- 顶部工具栏：标题 + 数据来源 + 日期按钮 ----------------

  Widget _toolbar() {
    return Row(
      children: [
        const Text('大盘情绪',
            style: TextStyle(
                fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink)),
        const SizedBox(width: 10),
        const Flexible(
          child: Text('市场温度为核心参考 · 收盘后真实历史数据，非实时行情',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: AppColors.muted)),
        ),
        const SizedBox(width: 10),
        Tooltip(
          message: '数据来源：本地真实日线 + 东方财富/腾讯指数历史 + 东方财富大盘资金流 + 公开资讯。'
              '市场温度按目标日及之前数据计算，严格防未来函数。',
          child: const Icon(Icons.info_outline, size: 15, color: AppColors.muted),
        ),
        IconButton(
          tooltip: '重新计算',
          onPressed: loading ? null : _fetch,
          icon: const Icon(Icons.refresh, size: 17, color: AppColors.inkSoft),
          visualDensity: VisualDensity.compact,
        ),
        const SizedBox(width: 2),
        _dateButton(),
      ],
    );
  }

  Widget _dateButton() {
    final day = selectedDay ?? '选择日期';
    return Tooltip(
      message: '点击选择交易日，选中后自动获取当日大盘情绪',
      child: InkWell(
        onTap: loading ? null : _pickDate,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: AppColors.line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.calendar_month_outlined, size: 13, color: AppColors.muted),
              const SizedBox(width: 5),
              Text(day,
                  style: AppTheme.number.copyWith(
                      fontSize: 11, color: AppColors.inkSoft, fontWeight: FontWeight.w600)),
              if (loading) ...[
                const SizedBox(width: 6),
                const SizedBox(
                    width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 2)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    if (days.isEmpty) return;
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(selectedDay ?? '') ?? DateTime.now(),
      firstDate: DateTime.tryParse(days.first) ?? DateTime(2020),
      lastDate: DateTime.tryParse(days.last) ?? DateTime.now(),
      selectableDayPredicate: (d) => days.contains(
          '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}'),
      helpText: '选择交易日',
    );
    if (picked == null || !mounted) return;
    final iso =
        '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    await onDayChanged(iso);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _toolbar(),
        if (error != null) ...[
          const SizedBox(height: 10),
          NoticeBanner(text: error!, color: AppColors.up),
        ],
        const SizedBox(height: 12),
        _body(),
      ],
    );
  }

  @override
  Widget buildData() => _body();

  Widget _body() {
    final s = _snapshot;
    if (loading && s == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 80),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (s == null) {
      return const EmptyHint(text: '点击右上角日期选择交易日，自动获取当日市场温度与大盘情绪');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TemperatureCard(temp: s.temperature, date: s.date),
        const SizedBox(height: 16),
        SectionCard(
          title: '指数与量能',
          subtitle: '三大指数涨跌幅与两市成交额（按目标日真实历史K线）',
          children: [MacroIndicesBlock(snap: s)],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '情绪结构',
          subtitle: '涨停 / 跌停 / 炸板 / 连板 / 宽度 / 溢价 / 择时（与打板四池同源）',
          children: [MacroEmotionBlock(snap: s)],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '资金流向',
          subtitle: '大盘主力资金净流入与净占比；未披露项明确标注',
          children: [MacroFundsBlock(snap: s)],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '海外与美联储',
          subtitle: '美元指数 / 恒生 / 美股三大 / 美债收益率与利差 / 美联储要闻',
          children: [MacroOverseasBlock(snap: s, maxNews: 5)],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '消息与政策',
          subtitle: '目标日及之前的公开宏观资讯（未经核实，仅作辅助参考）',
          children: [MacroNewsBlock(snap: s, maxItems: 8)],
        ),
        const SizedBox(height: 16),
        _AiMacroCard(
          key: ValueKey('ai-${s.date}'),
          day: s.date,
          repository: _marketRepo,
          baseUrl: widget.baseUrl,
        ),
        const SizedBox(height: 6),
        Text(s.note, style: const TextStyle(fontSize: 10, color: AppColors.muted)),
      ],
    );
  }
}

// ---------------- 市场温度主卡 ----------------

class _TemperatureCard extends StatefulWidget {
  const _TemperatureCard({required this.temp, required this.date});
  final MarketTemperature temp;
  final String date;

  @override
  State<_TemperatureCard> createState() => _TemperatureCardState();
}

class _TemperatureCardState extends State<_TemperatureCard> {
  bool _showRule = false;

  @override
  Widget build(BuildContext context) {
    final temp = widget.temp;
    return SectionCard(
      title: '市场温度',
      subtitle: '${temp.date.isNotEmpty ? temp.date : widget.date} · 0-100 八维度加权刻度 · '
          '分档参考，非预测；按目标日及之前数据计算',
      action: temp.available
          ? TextButton.icon(
              onPressed: () => setState(() => _showRule = !_showRule),
              icon: Icon(_showRule ? Icons.expand_less : Icons.expand_more, size: 16),
              label: Text(_showRule ? '收起规则' : '计算规则'),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            )
          : null,
      children: [
        if (!temp.available || temp.score == null)
          NoticeBanner(
            text: temp.note.isEmpty ? '市场温度暂不可用' : temp.note,
            color: AppColors.muted,
          )
        else ...[
          _hero(temp),
          const SizedBox(height: 16),
          if (temp.history.isNotEmpty) ...[
            _TemperatureTrend(points: temp.history),
            const SizedBox(height: 16),
          ],
          _DimsGrid(dims: temp.dimensions),
          const SizedBox(height: 12),
          Text(temp.note,
              style: const TextStyle(fontSize: 10, color: AppColors.muted, height: 1.5)),
          if (_showRule) ...[
            const SizedBox(height: 12),
            _rulePanel(temp),
          ],
        ],
      ],
    );
  }

  Widget _hero(MarketTemperature temp) {
    final score = temp.score!;
    final color = temperatureColor(temp.gradeKey);
    return LayoutBuilder(builder: (context, constraints) {
      final narrow = constraints.maxWidth < 720;
      final left = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(score.toStringAsFixed(1),
                    style: AppTheme.number.copyWith(
                        fontSize: 46,
                        fontWeight: FontWeight.w800,
                        color: temperatureScoreColor(score),
                        height: 1.0)),
                const SizedBox(width: 4),
                const Padding(
                  padding: EdgeInsets.only(bottom: 5),
                  child: Text('/100', style: TextStyle(fontSize: 11, color: AppColors.muted)),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: color.withValues(alpha: 0.55)),
                  ),
                  child: Text(temp.grade,
                      style: TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w800, color: color)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (temp.change != null) ...[
                  Text(
                    '较前一日 ${temp.change! >= 0 ? '+' : ''}${temp.change!.toStringAsFixed(1)}',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: macroPctColor(temp.change)),
                  ),
                  const SizedBox(width: 10),
                ],
                Text('权重覆盖 ${temp.weightsCovered}%',
                    style: const TextStyle(fontSize: 10, color: AppColors.muted)),
              ],
            ),
          ),
        ],
      );
      final right = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _TemperatureBar(score: score),
          const SizedBox(height: 12),
          Text(temp.summary,
              style: const TextStyle(fontSize: 12, color: AppColors.inkSoft, height: 1.65)),
        ],
      );
      if (narrow) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [left, const SizedBox(height: 14), right],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 280, child: left),
          const SizedBox(width: 20),
          Expanded(child: right),
        ],
      );
    });
  }

  Widget _rulePanel(MarketTemperature temp) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('分档规则',
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
          const SizedBox(height: 4),
          const Text('冰点 <30分 · 偏冷 30-59分 · 活跃 60-84分 · 过热 ≥85分',
              style: TextStyle(fontSize: 11, color: AppColors.ink)),
          const SizedBox(height: 10),
          const Text('八维度权重与折算规则',
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
          const SizedBox(height: 4),
          ...temp.dimensions.map((d) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('· ${d.name}（权重 ${d.weight}）：${d.desc}',
                    style: const TextStyle(
                        fontSize: 10, color: AppColors.inkSoft, height: 1.5)),
              )),
          const SizedBox(height: 6),
          Text(temp.rule, style: const TextStyle(fontSize: 10, color: AppColors.muted, height: 1.5)),
        ],
      ),
    );
  }
}

/// 温度刻度条：0-100 渐变色带 + 当前分数指针 + 分档刻度。
class _TemperatureBar extends StatelessWidget {
  const _TemperatureBar({required this.score});
  final double score;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      const knob = 12.0;
      final w = constraints.maxWidth;
      final ratio = (score / 100.0).clamp(0.0, 1.0);
      final left = (w - knob) * ratio;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 16,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: 3,
                  child: Container(
                    height: 10,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(5),
                      gradient: const LinearGradient(colors: [
                        AppColors.down,
                        AppColors.info,
                        AppColors.warn,
                        AppColors.up,
                      ], stops: [
                        0.0,
                        0.35,
                        0.65,
                        1.0,
                      ]),
                    ),
                  ),
                ),
                Positioned(
                  left: left,
                  top: 0,
                  child: Container(
                    width: knob,
                    height: knob,
                    decoration: BoxDecoration(
                      color: AppColors.ink,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.canvas, width: 2),
                      boxShadow: const [
                        BoxShadow(color: Colors.black54, blurRadius: 4, offset: Offset(0, 1)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('0 冰点', style: TextStyle(fontSize: 9, color: AppColors.muted)),
              Text('30', style: TextStyle(fontSize: 9, color: AppColors.muted)),
              Text('60 活跃', style: TextStyle(fontSize: 9, color: AppColors.muted)),
              Text('85 过热', style: TextStyle(fontSize: 9, color: AppColors.muted)),
              Text('100', style: TextStyle(fontSize: 9, color: AppColors.muted)),
            ],
          ),
        ],
      );
    });
  }
}

/// 近 N 个交易日温度走势（折线 + 分档参考线）。
class _TemperatureTrend extends StatelessWidget {
  const _TemperatureTrend({required this.points});
  final List<TemperaturePoint> points;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Text('温度走势',
                style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
            const SizedBox(width: 8),
            Text('近 ${points.length} 个交易日 · 虚线为 30 / 60 / 85 分档线',
                style: const TextStyle(fontSize: 10, color: AppColors.muted)),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 136,
          child: CustomPaint(
            key: const ValueKey('temp-trend'),
            painter: _TempTrendPainter(points),
          ),
        ),
      ],
    );
  }
}

String _mmdd(String day) => day.length >= 10 ? day.substring(5, 10) : day;

class _TempTrendPainter extends CustomPainter {
  _TempTrendPainter(this.points);
  final List<TemperaturePoint> points;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    const left = 6.0;
    const right = 8.0;
    const top = 12.0;
    const bottom = 20.0;
    final w = size.width - left - right;
    final h = size.height - top - bottom;
    if (w <= 0 || h <= 0) return;

    double yOf(double score) => top + (1 - (score / 100.0).clamp(0.0, 1.0)) * h;
    double xOf(int i) => points.length == 1 ? left + w / 2 : left + w * i / (points.length - 1);

    // 分档参考线（虚线 + 右侧刻度数字）
    final gridPaint = Paint()
      ..color = AppColors.lineStrong.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    for (final threshold in const [30.0, 60.0, 85.0]) {
      final y = yOf(threshold);
      const dash = 4.0;
      const gap = 4.0;
      var x = left;
      while (x < left + w) {
        final x2 = (x + dash).clamp(left, left + w);
        canvas.drawLine(Offset(x, y), Offset(x2, y), gridPaint);
        x += dash + gap;
      }
      final tp = TextPainter(
        text: TextSpan(
            text: threshold.toInt().toString(),
            style: const TextStyle(fontSize: 9, color: AppColors.muted)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(left + w - tp.width, y - tp.height - 1));
    }

    // 折线 + 渐变填充
    final linePath = Path();
    for (var i = 0; i < points.length; i++) {
      final s = (points[i].score ?? 0).toDouble();
      final p = Offset(xOf(i), yOf(s));
      if (i == 0) {
        linePath.moveTo(p.dx, p.dy);
      } else {
        linePath.lineTo(p.dx, p.dy);
      }
    }
    final fillPath = Path.from(linePath)
      ..lineTo(xOf(points.length - 1), top + h)
      ..lineTo(xOf(0), top + h)
      ..close();
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          AppColors.primary.withValues(alpha: 0.20),
          AppColors.primary.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromLTWH(left, top, w, h));
    canvas.drawPath(fillPath, fillPaint);
    canvas.drawPath(
      linePath,
      Paint()
        ..color = AppColors.primary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );

    // 每日温度点按分档着色；最新点加外圈强调
    for (var i = 0; i < points.length; i++) {
      final s = (points[i].score ?? 0).toDouble();
      final c = temperatureColor(points[i].gradeKey);
      canvas.drawCircle(Offset(xOf(i), yOf(s)), 2.4, Paint()..color = c);
    }
    final lastIdx = points.length - 1;
    final lastScore = (points[lastIdx].score ?? 0).toDouble();
    final lastPos = Offset(xOf(lastIdx), yOf(lastScore));
    final lastColor = temperatureScoreColor(lastScore);
    canvas.drawCircle(lastPos, 5.5, Paint()..color = lastColor.withValues(alpha: 0.28));
    canvas.drawCircle(lastPos, 2.8, Paint()..color = lastColor);

    // 日期标签：首 / 中 / 尾
    void label(String text, Offset pos) {
      final tp = TextPainter(
        text: TextSpan(
            text: text,
            style: const TextStyle(fontSize: 9, color: AppColors.muted)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, pos);
    }

    final yText = size.height - 13;
    label(_mmdd(points.first.day), Offset(left, yText));
    final lastTp = TextPainter(
      text: TextSpan(
          text: _mmdd(points.last.day),
          style: const TextStyle(fontSize: 9, color: AppColors.muted)),
      textDirection: TextDirection.ltr,
    )..layout();
    lastTp.paint(canvas, Offset(left + w - lastTp.width, yText));
    if (points.length >= 5) {
      final midIdx = points.length ~/ 2;
      final midTp = TextPainter(
        text: TextSpan(
            text: _mmdd(points[midIdx].day),
            style: const TextStyle(fontSize: 9, color: AppColors.muted)),
        textDirection: TextDirection.ltr,
      )..layout();
      midTp.paint(canvas, Offset(xOf(midIdx) - midTp.width / 2, yText));
    }
  }

  @override
  bool shouldRepaint(covariant _TempTrendPainter oldDelegate) =>
      oldDelegate.points != points;
}

/// 八维度分项网格：每项含名称/权重/读数/等级/得分条，悬停显示折算规则。
class _DimsGrid extends StatelessWidget {
  const _DimsGrid({required this.dims});
  final List<TemperatureDim> dims;

  @override
  Widget build(BuildContext context) {
    if (dims.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, constraints) {
      final twoCol = constraints.maxWidth >= 760;
      if (!twoCol) {
        return Column(
          children: [
            for (var i = 0; i < dims.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _DimTile(dim: dims[i]),
            ],
          ],
        );
      }
      final tileWidth = (constraints.maxWidth - 10) / 2;
      return Wrap(
        spacing: 10,
        runSpacing: 8,
        children: dims
            .map((d) => SizedBox(width: tileWidth, child: _DimTile(dim: d)))
            .toList(),
      );
    });
  }
}

class _DimTile extends StatelessWidget {
  const _DimTile({required this.dim});
  final TemperatureDim dim;

  Color get _tone {
    switch (dim.levelKey) {
      case 'strong':
        return AppColors.up;
      case 'mid':
        return AppColors.warn;
      case 'weak':
        return AppColors.down;
      default:
        return AppColors.muted;
    }
  }

  @override
  Widget build(BuildContext context) {
    final score = dim.score;
    final ratio = ((score ?? 0) / 100.0).clamp(0.0, 1.0);
    return Tooltip(
      message: '${dim.name}（权重 ${dim.weight}）\n${dim.desc}',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.surfaceAlt,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(dim.name,
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.ink)),
                const SizedBox(width: 6),
                Text('权重 ${dim.weight}',
                    style: const TextStyle(fontSize: 9, color: AppColors.muted)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(dim.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 10, color: AppColors.inkSoft)),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: _tone.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                      score == null ? '—' : '${dim.level} ${score.toStringAsFixed(0)}',
                      style: TextStyle(
                          fontSize: 9, fontWeight: FontWeight.w700, color: _tone)),
                ),
              ],
            ),
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: SizedBox(
                height: 5,
                child: Stack(
                  children: [
                    const Positioned.fill(child: ColoredBox(color: AppColors.surfaceHover)),
                    FractionallySizedBox(
                      widthFactor: ratio,
                      child: ColoredBox(color: dim.available ? _tone : AppColors.muted),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------- AI 宏观解读 ----------------

class _AiMacroCard extends StatefulWidget {
  const _AiMacroCard({
    super.key,
    required this.day,
    required this.repository,
    required this.baseUrl,
  });

  final String day;
  final MarketRepository repository;
  final String baseUrl;

  @override
  State<_AiMacroCard> createState() => _AiMacroCardState();
}

class _AiMacroCardState extends State<_AiMacroCard> {
  AiReview? _review;
  String? _error;
  bool _busy = false;

  Future<void> _generate() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await widget.repository.macroReview(day: widget.day);
      if (!mounted) return;
      setState(() {
        _review = r.available ? r : null;
        _error = r.available ? null : (r.note.isEmpty ? '未获得分析结果' : r.note);
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _busy = false;
      });
    }
  }

  void _openSettings() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SettingsPage(baseUrl: widget.baseUrl, initialTab: SettingsTab.llm),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final review = _review;
    final needsConfig = _error != null && _error!.contains('配置大模型');
    return SectionCard(
      title: 'AI 宏观解读',
      subtitle: '${widget.day} · 结合市场温度、五大宏观维度与公开消息面交由自配模型分析，仅供参考',
      action: OutlinedButton.icon(
        icon: Icon(_busy ? Icons.hourglass_top : Icons.travel_explore, size: 14),
        label: Text(_busy ? '解读中…' : (review == null ? '宏观解读' : '重新解读')),
        onPressed: _busy ? null : _generate,
      ),
      children: [
        if (needsConfig)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(child: NoticeBanner(text: _error!, color: AppColors.warn)),
                const SizedBox(width: 10),
                OutlinedButton(onPressed: _openSettings, child: const Text('去设置')),
              ],
            ),
          )
        else if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: NoticeBanner(text: _error!, color: AppColors.muted),
          ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (review != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.line),
            ),
            child: SelectableText(
              review.content,
              style: const TextStyle(fontSize: 12, height: 1.6, color: AppColors.ink),
            ),
          ),
        if (review != null) ...[
          const SizedBox(height: 8),
          Text('模型 ${review.model} · ${review.note}',
              style: const TextStyle(fontSize: 10, color: AppColors.muted)),
        ],
        if (review == null && !_busy && !needsConfig && _error == null)
          const Text('未配置模型时，请到左侧导航「设置 → 大模型」中填写 OpenAI 兼容的 API 地址与模型名。',
              style: TextStyle(fontSize: 11, color: AppColors.muted)),
      ],
    );
  }
}
