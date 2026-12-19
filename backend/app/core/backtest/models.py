"""回测数据结构：持仓、成交、账户。"""

from dataclasses import dataclass, field
from datetime import date


@dataclass
class Position:
    """一笔持仓。"""

    ts_code: str
    buy_date: date
    buy_price: float        # 实际买入成交价（含滑点）
    shares: int             # 股数（100 的整数倍）
    stop_loss_price: float  # 止损价
    take_profit_price: float  # 止盈价
    hold_days: int = 0      # 已持有交易日数
    peak_price: float = 0.0  # 持有期最高价（移动止损用）


@dataclass
class Trade:
    """一笔已平仓交易（用于交易明细展示）。"""

    ts_code: str
    buy_date: date
    sell_date: date
    buy_price: float
    sell_price: float
    shares: int
    pnl: float        # 净利润（扣成本后）
    pnl_pct: float    # 收益率（相对买入金额）
    exit_reason: str  # 止盈 / 止损 / 到期 / 移动止损
    hold_days: int = 0  # 实际持有交易日数


@dataclass
class Account:
    """资金账户：现金 + 持仓 + 已实现盈亏。"""

    initial_cash: float
    cash: float = field(init=False)
    positions: dict[str, Position] = field(default_factory=dict)
    trades: list[Trade] = field(default_factory=list)

    def __post_init__(self):
        self.cash = self.initial_cash

    @property
    def market_value(self) -> dict[str, float]:
        """持仓市值由引擎在每日末更新（这里只保留占位，实际由 engine 传入最新价计算）。"""
        return {}

    def total_equity(self, prices: dict[str, float]) -> float:
        """总资产 = 现金 + 持仓市值。"""
        value = self.cash
        for code, pos in self.positions.items():
            price = prices.get(code, pos.buy_price)
            value += price * pos.shares
        return value
