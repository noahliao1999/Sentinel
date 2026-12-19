"""交易成本模型：佣金、印花税、滑点。全部计入回测，不含糊。

A 股惯例：
- 佣金：买卖双向收取，按成交金额比例，有最低5元
- 印花税：仅卖出收取（当前千分之一）
- 滑点：买卖价向不利方向偏移的比例（用收盘价成交时模拟）
"""

from dataclasses import dataclass


@dataclass(frozen=True)
class CostConfig:
    """成本参数，默认值来自 A 股常见水平。"""

    commission_rate: float = 0.0003   # 佣金万三，双向
    commission_min: float = 5.0       # 单笔最低佣金（元）
    stamp_tax_rate: float = 0.001     # 印花税千一，仅卖出
    slippage_pct: float = 0.05        # 滑点 0.05%（买卖各一次）


@dataclass(frozen=True)
class CostBreakdown:
    """一笔成交的成本明细。"""

    commission: float
    stamp_tax: float
    slippage: float

    @property
    def total(self) -> float:
        return self.commission + self.stamp_tax + self.slippage


def buy_cost(amount: float, cfg: CostConfig) -> CostBreakdown:
    """买入成本：佣金 + 滑点（无印花税）。amount 为名义成交金额。"""
    commission = max(amount * cfg.commission_rate, cfg.commission_min)
    slippage = amount * cfg.slippage_pct / 100.0
    return CostBreakdown(commission=commission, stamp_tax=0.0, slippage=slippage)


def sell_cost(amount: float, cfg: CostConfig) -> CostBreakdown:
    """卖出成本：佣金 + 印花税 + 滑点。"""
    commission = max(amount * cfg.commission_rate, cfg.commission_min)
    stamp_tax = amount * cfg.stamp_tax_rate
    slippage = amount * cfg.slippage_pct / 100.0
    return CostBreakdown(commission=commission, stamp_tax=stamp_tax, slippage=slippage)
