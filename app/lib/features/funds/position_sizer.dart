import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/ui.dart';

/// 单笔仓位规划结果（A 股 100 股整数倍，不含手续费）。
class PositionPlan {
  const PositionPlan({
    required this.riskBudget,
    required this.shares,
    required this.maxLoss,
    required this.positionValue,
    required this.positionPct,
    required this.cappedByCapital,
  });

  /// 计划承担的最大亏损金额（总资金 × 单笔风险%）。
  final double riskBudget;

  /// 可买股数（100 股整数倍）。
  final int shares;

  /// 按可买股数计算的计划亏损（股数 × 每股风险）。
  final double maxLoss;

  /// 建仓占用资金（股数 × 买入价）。
  final double positionValue;

  /// 仓位占总资金比例（%）。
  final double positionPct;

  /// 是否因为资金不足被截断（按风险算出的股数超过可买上限）。
  final bool cappedByCapital;
}

/// 仓位计算：先按「单笔最多亏总资金的 riskPct%」和「止损幅度 stopLossPct%」
/// 反推可买股数，再按 100 股取整并用总资金上限截断。
PositionPlan planPosition({
  required double capital,
  required double riskPct,
  required double stopLossPct,
  required double entryPrice,
  int lotSize = 100,
}) {
  if (capital <= 0 || lotSize <= 0) {
    return const PositionPlan(
      riskBudget: 0,
      shares: 0,
      maxLoss: 0,
      positionValue: 0,
      positionPct: 0,
      cappedByCapital: false,
    );
  }
  final riskBudget = capital * math.max(riskPct, 0) / 100;
  if (riskPct <= 0 ||
      stopLossPct <= 0 ||
      entryPrice <= 0 ||
      riskBudget <= 0) {
    return PositionPlan(
      riskBudget: riskBudget,
      shares: 0,
      maxLoss: 0,
      positionValue: 0,
      positionPct: 0,
      cappedByCapital: false,
    );
  }
  final perShareRisk = entryPrice * stopLossPct / 100;
  final rawShares = riskBudget / perShareRisk;
  final byRisk = (rawShares / lotSize).floor() * lotSize;
  final byCapital = (capital / entryPrice / lotSize).floor() * lotSize;
  final shares = math.min(byRisk, byCapital);
  final capped = byRisk > byCapital;
  return PositionPlan(
    riskBudget: riskBudget,
    shares: shares,
    maxLoss: shares * perShareRisk,
    positionValue: shares * entryPrice,
    positionPct: shares * entryPrice / capital * 100,
    cappedByCapital: capped,
  );
}

/// 按仓位上限的一键建仓规划结果（A 股 100 股整数倍，不含手续费）。
class CapPositionPlan {
  const CapPositionPlan({
    required this.budget,
    required this.shares,
    required this.value,
    required this.positionPct,
    required this.cappedByCash,
  });

  /// 计划预算：总资产 × 仓位上限%，但不超过可用现金。
  final double budget;

  /// 可买股数（100 股整数倍）。
  final int shares;

  /// 预计占用资金（股数 × 买入参考价）。
  final double value;

  /// 占用资金占总资产比例（%）。
  final double positionPct;

  /// 预算是否被可用现金截断（可用资金少于仓位上限对应金额）。
  final bool cappedByCash;
}

/// 按「计划仓位上限（总资产占比）」与真实账户可用现金计算可买股数：
/// 预算 = min(总资产 × capPct%, 可用现金)，股数向下取整到 100 股整数倍。
CapPositionPlan planByCap({
  required double totalAssets,
  required double cash,
  required double capPct,
  required double price,
  int lotSize = 100,
}) {
  if (totalAssets <= 0 ||
      cash <= 0 ||
      capPct <= 0 ||
      price <= 0 ||
      lotSize <= 0) {
    return const CapPositionPlan(
      budget: 0,
      shares: 0,
      value: 0,
      positionPct: 0,
      cappedByCash: false,
    );
  }
  final byCap = totalAssets * capPct / 100;
  final cappedByCash = byCap > cash;
  final budget = cappedByCash ? cash : byCap;
  final shares = (budget / price / lotSize).floor() * lotSize;
  final value = shares * price;
  return CapPositionPlan(
    budget: budget,
    shares: shares,
    value: value,
    positionPct: totalAssets > 0 ? value / totalAssets * 100 : 0,
    cappedByCash: cappedByCash,
  );
}

/// 资金页内嵌的仓位/风险计算器：输入总资金、单笔风险、止损幅度、买入价，
/// 实时给出可买股数、最大亏损与仓位占比。
class PositionSizerCard extends StatefulWidget {
  const PositionSizerCard({super.key, required this.capital});

  /// 账户当前总资产（用于初始化，可手动改写）。
  final double capital;

  @override
  State<PositionSizerCard> createState() => _PositionSizerCardState();
}

class _PositionSizerCardState extends State<PositionSizerCard> {
  late final TextEditingController _capital;
  final _risk = TextEditingController(text: '2');
  final _stop = TextEditingController(text: '8');
  final _entry = TextEditingController(text: '10');

  @override
  void initState() {
    super.initState();
    _capital = TextEditingController(text: widget.capital.toStringAsFixed(0));
  }

  @override
  void didUpdateWidget(covariant PositionSizerCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 账户总资产变化且用户没手动改过时跟随；简单起见仅在原值等于旧资产时同步。
    if (oldWidget.capital != widget.capital &&
        _capital.text == oldWidget.capital.toStringAsFixed(0)) {
      _capital.text = widget.capital.toStringAsFixed(0);
    }
  }

  @override
  void dispose() {
    _capital.dispose();
    _risk.dispose();
    _stop.dispose();
    _entry.dispose();
    super.dispose();
  }

  PositionPlan get _plan => planPosition(
        capital: double.tryParse(_capital.text.trim()) ?? 0,
        riskPct: double.tryParse(_risk.text.trim()) ?? 0,
        stopLossPct: double.tryParse(_stop.text.trim()) ?? 0,
        entryPrice: double.tryParse(_entry.text.trim()) ?? 0,
      );

  Widget _field(String label, TextEditingController controller, {String? hint}) {
    return SizedBox(
      width: 150,
      child: TextField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: label, hintText: hint),
        onChanged: (_) => setState(() {}),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return SectionCard(
      title: '仓位 / 风险计算器',
      subtitle: '按「单笔最多亏总资金 x%」与止损幅度反推可买股数，A 股 100 股整数倍、不含手续费。',
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _field('总资金（元）', _capital),
            _field('单笔风险（%）', _risk, hint: '如 2'),
            _field('止损幅度（%）', _stop, hint: '如 8'),
            _field('买入价（元）', _entry, hint: '如 10'),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(
              width: 160,
              child: StatTile(
                label: '可买股数',
                value: '${thousands(plan.shares)} 股',
                color: AppColors.primary,
                hint: plan.shares == 0 ? '请检查输入' : '按 100 股取整',
              ),
            ),
            SizedBox(
              width: 160,
              child: StatTile(
                label: '单笔最大亏损',
                value: '¥ ${money(plan.maxLoss)}',
                color: AppColors.down,
                hint: '计划风险 ¥${money(plan.riskBudget, digits: 0)}',
              ),
            ),
            SizedBox(
              width: 160,
              child: StatTile(
                label: '占用资金',
                value: '¥ ${money(plan.positionValue)}',
              ),
            ),
            SizedBox(
              width: 160,
              child: StatTile(
                label: '仓位占比',
                value: '${plan.positionPct.toStringAsFixed(1)}%',
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          plan.cappedByCapital
              ? '按止损幅度算出的股数超过总资金可买上限，已按资金上限截断；可适当放宽止损或提高风险比例。'
              : '实际成交可能跳空低开导致亏损超过计划金额；止损幅度越小，仓位越重，注意滑点与涨跌停无法成交的风险。',
          style: const TextStyle(fontSize: 11, color: AppColors.muted, height: 1.4),
        ),
      ],
    );
  }
}
