import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/local_store.dart';
import '../../core/ui.dart';
import '../analysis/market_repository.dart';
import '../funds/funds_models.dart';
import '../funds/funds_store.dart';
import '../funds/position_sizer.dart';
import 'playbook_widgets.dart';

/// 按预演计划建仓：读取资金管理真实账户（总资产 / 可用现金），
/// 按计划仓位上限（总资产占比）与参考价计算 100 股整数倍股数，
/// 自动带入预演止损价；弹窗确认后写入资金管理持仓。
Future<void> showPlaybookPositionSheet(
  BuildContext context, {
  required PlaybookPlan plan,
  required String date,
  LocalStore? store,
}) async {
  final LocalStore local;
  try {
    local = store ?? await LocalStore.create();
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('读取本地资金账户失败：$e')),
    );
    return;
  }
  final funds = FundStore(local);
  await funds.load();
  if (!context.mounted) return;
  final pos = await showDialog<Position>(
    context: context,
    builder: (_) => _PlanPositionDialog(plan: plan, date: date, funds: funds),
  );
  if (pos == null) return;
  await funds.addPosition(pos);
  if (!context.mounted) return;
  final stopText =
      pos.stopPrice > 0 ? pos.stopPrice.toStringAsFixed(2) : '未设';
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(
        '已写入持仓：${pos.name} ${thousands(pos.shares)} 股 · 参考成本 '
        '${pos.costPrice.toStringAsFixed(2)} · 止损 $stopText（可在「资金管理」修改）',
      ),
    ));
}

class _PlanPositionDialog extends StatefulWidget {
  const _PlanPositionDialog({
    required this.plan,
    required this.date,
    required this.funds,
  });

  final PlaybookPlan plan;
  final String date;
  final FundStore funds;

  @override
  State<_PlanPositionDialog> createState() => _PlanPositionDialogState();
}

class _PlanPositionDialogState extends State<_PlanPositionDialog> {
  late final TextEditingController _price;
  late final TextEditingController _shares;
  late final TextEditingController _stop;
  late final TextEditingController _target;

  @override
  void initState() {
    super.initState();
    final ref = widget.plan.close ?? widget.plan.levels.prevClose ?? 0;
    _price = TextEditingController(text: ref > 0 ? ref.toStringAsFixed(2) : '');
    final stop = widget.plan.levels.stopLoss ?? 0;
    _stop = TextEditingController(text: stop > 0 ? stop.toStringAsFixed(2) : '');
    _target = TextEditingController(text: '');
    _shares = TextEditingController(text: '${_capPlan().shares}');
  }

  @override
  void dispose() {
    _price.dispose();
    _shares.dispose();
    _stop.dispose();
    _target.dispose();
    super.dispose();
  }

  double get _priceVal => double.tryParse(_price.text.trim()) ?? 0;
  int get _sharesVal => int.tryParse(_shares.text.trim()) ?? 0;
  double get _stopVal => double.tryParse(_stop.text.trim()) ?? 0;
  double get _targetVal => double.tryParse(_target.text.trim()) ?? 0;

  CapPositionPlan _capPlan() => planByCap(
        totalAssets: widget.funds.account.totalAssets,
        cash: widget.funds.account.cash,
        capPct: widget.plan.maxPositionPct,
        price: _priceVal,
      );

  Position? get _existing {
    final code = widget.plan.code;
    for (final p in widget.funds.account.positions) {
      if (p.code == code || p.code.split('.').first == code) return p;
    }
    return null;
  }

  String get _capText => widget.plan.maxPositionText.isNotEmpty
      ? widget.plan.maxPositionText
      : '${widget.plan.maxPositionPct.toStringAsFixed(0)}成';

  String? get _blockReason {
    if (widget.plan.bias == 'avoid' || widget.plan.maxPositionPct <= 0) {
      return '该股预演为「回避」，计划仓位 0 成，不建议按计划建仓。';
    }
    if (_priceVal <= 0) return '请输入有效的买入参考价。';
    if (_sharesVal <= 0) return '按当前资金与仓位上限不足 100 股，无法建仓。';
    if (_stopVal > 0 && _stopVal >= _priceVal) return '止损价应低于买入参考价。';
    if (_targetVal > 0 && _targetVal <= _priceVal) return '止盈价应高于买入参考价。';
    return null;
  }

  void _submit() {
    final plan = widget.plan;
    Navigator.of(context).pop(Position(
      code: plan.code.isNotEmpty ? plan.code : plan.tsCode,
      name: plan.name.isEmpty ? plan.code : plan.name,
      shares: _sharesVal,
      costPrice: _priceVal,
      lastPrice: _priceVal,
      stopPrice: _stopVal,
      targetPrice: _targetVal,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final account = widget.funds.account;
    final cap = _capPlan();
    final shares = _sharesVal;
    final price = _priceVal;
    final stop = _stopVal;
    final value = shares * price;
    final maxLoss = (stop > 0 && stop < price && shares > 0)
        ? (price - stop) * shares
        : null;
    final existing = _existing;
    final block = _blockReason;
    final cheng = plan.maxPositionPct / 10;
    final capPctText = cheng == cheng.roundToDouble()
        ? cheng.toStringAsFixed(0)
        : cheng.toStringAsFixed(1);

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '按计划建仓 · ${plan.displayName}',
                      style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink),
                    ),
                  ),
                  StatusChip(
                    label: '${plan.biasLabel} · ${plan.setupLabel}',
                    color: playbookBiasColor(plan.bias),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${widget.date} 收盘后预演 → 下一交易日 · 计划仓位上限 $_capText'
                '${plan.levels.stopLoss != null ? ' · 预演止损 ${plan.levels.stopLoss!.toStringAsFixed(2)}' : ''}',
                style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.surfaceAlt,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '真实账户：总资产 ¥${money(account.totalAssets)} · '
                      '可用现金 ¥${money(account.cash)} · '
                      '持仓市值 ¥${money(account.marketValue)}',
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '计划预算 ¥${money(cap.budget)}（总资产 × $capPctText 成'
                      '${cap.cappedByCash ? '，受可用资金限制' : '，未超可用现金'}）'
                      ' → 按参考价可买 ${thousands(cap.shares)} 股',
                      style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                children: [
                  _field('买入参考价（元）', _price, onChanged: (_) {
                    setState(() {
                      _shares.text = '${_capPlan().shares}';
                    });
                  }),
                  _field('计划股数（100 股整数倍）', _shares,
                      digitsOnly: true, onChanged: (_) => setState(() {})),
                  _field('止损价（元）', _stop, onChanged: (_) => setState(() {})),
                  _field('止盈价（元，可空）', _target,
                      onChanged: (_) => setState(() {})),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                '预计占用 ¥${money(value)}（占总资产 ${account.totalAssets > 0 ? (value / account.totalAssets * 100).toStringAsFixed(1) : '0.0'}%）'
                '${maxLoss != null ? ' · 触发止损最大亏损约 ¥${money(maxLoss)}' : ''}',
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.inkSoft),
              ),
              if (existing != null) ...[
                const SizedBox(height: 10),
                NoticeBanner(
                  text: '该股已有持仓：${existing.shares} 股 · 成本 '
                      '${existing.costPrice.toStringAsFixed(2)}'
                      '${existing.stopPrice > 0 ? ' · 止损 ${existing.stopPrice.toStringAsFixed(2)}' : ''}。'
                      '确认后将覆盖为本次计划持仓（不会自动卖出）。',
                  color: AppColors.warn,
                ),
              ],
              if (block != null) ...[
                const SizedBox(height: 10),
                NoticeBanner(text: block, color: AppColors.warn),
              ],
              const SizedBox(height: 10),
              const Text(
                '写入的是计划持仓：参考价默认取今日收盘价，不含手续费与滑点，也不会自动生成买入流水；'
                '实际成交后请在「资金管理」按真实成交价修改持仓或记一笔。',
                style: TextStyle(fontSize: 11, color: AppColors.muted, height: 1.4),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: block == null ? _submit : null,
                    icon: const Icon(Icons.add_task_rounded, size: 16),
                    label: const Text('写入持仓'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    bool digitsOnly = false,
    ValueChanged<String>? onChanged,
  }) {
    return SizedBox(
      width: 256,
      child: TextField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: digitsOnly ? [FilteringTextInputFormatter.digitsOnly] : null,
        style: const TextStyle(fontSize: 13),
        decoration: InputDecoration(labelText: label, isDense: true),
        onChanged: onChanged,
      ),
    );
  }
}
