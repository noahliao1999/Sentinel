"""交易成本模型：佣金、印花税、滑点。全部计入回测，不含糊。

A 股惯例（按 2023-08-28 起的现行费率）：
- 佣金：买卖双向收取，按成交金额比例，有最低5元（默认万三）
- 过户费：买卖双向收取（默认 0.001%）
- 印花税：仅卖出收取（2023-08-28 起减半为 0.05%）
- 滑点：买卖价向不利方向偏移的比例（用收盘价成交时模拟）
"""

from dataclasses import dataclass


@dataclass(frozen=True)
class CostConfig:
    """成本参数，默认值来自 A 股常见水平。"""

    commission_rate: float = 0.0003   # 佣金万三，双向
    commission_min: float = 5.0       # 单笔最低佣金（元）
    stamp_tax_rate: float = 0.0005    # 印花税万五，仅卖出（2023-08-28 起减半）
    transfer_fee_rate: float = 0.00001  # 过户费 0.001%，双向
    slippage_pct: float = 0.05        # 滑点 0.05%（买卖各一次）


@dataclass(frozen=True)
class CostBreakdown:
    """一笔成交的成本明细。"""

    commission: float
    stamp_tax: float
    slippage: float
    transfer_fee: float = 0.0

    @property
    def total(self) -> float:
        return self.commission + self.stamp_tax + self.slippage + self.transfer_fee


def buy_cost(amount: float, cfg: CostConfig) -> CostBreakdown:
    """买入成本：佣金 + 滑点（无印花税）。amount 为名义成交金额。"""
    commission = max(amount * cfg.commission_rate, cfg.commission_min)
    slippage = amount * cfg.slippage_pct / 100.0
    transfer = amount * cfg.transfer_fee_rate
    return CostBreakdown(commission=commission, stamp_tax=0.0, slippage=slippage,
                         transfer_fee=transfer)


def sell_cost(amount: float, cfg: CostConfig) -> CostBreakdown:
    """卖出成本：佣金 + 印花税 + 滑点。"""
    commission = max(amount * cfg.commission_rate, cfg.commission_min)
    stamp_tax = amount * cfg.stamp_tax_rate
    slippage = amount * cfg.slippage_pct / 100.0
    transfer = amount * cfg.transfer_fee_rate
    return CostBreakdown(commission=commission, stamp_tax=stamp_tax, slippage=slippage,
                         transfer_fee=transfer)
