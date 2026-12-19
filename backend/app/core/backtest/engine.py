"""回测撮合引擎：逐日模拟，防未来函数。

口径（严格按需求文档）：
- 每个交易日先用当日最高价判断止盈、最低价判断止损；
  同日既触发止盈又触发止损时，保守按止损先触发。
- 触发价成交，卖出价再扣滑点；买入按收盘价成交并加滑点。
- 最多持有 max_hold_days 个交易日，到期按收盘价卖出。
- 只用截至当日的日线数据，不引用未来信息。
"""

from dataclasses import dataclass
from datetime import date

import pandas as pd

from ..strategy.filters import FilterResult, screen
from ..strategy.params import StrategyParams
from .costs import CostConfig, buy_cost, sell_cost
from .models import Account, Position, Trade


@dataclass
class DailyEquity:
    day: date
    equity: float


@dataclass
class BacktestResult:
    equity_curve: list[DailyEquity]
    trades: list[Trade]
    initial_cash: float
    final_equity: float


class BacktestEngine:
    """逐日回测引擎（纯 Python，不读文件）。"""

    def __init__(self, params: StrategyParams | None = None, costs: CostConfig | None = None,
                 initial_cash: float = 1_000_000.0):
        self.params = params or StrategyParams()
        self.costs = costs or CostConfig()
        self.initial_cash = initial_cash

    def run(self, data: pd.DataFrame, volume_ratios: dict[tuple[str, date], float] | None = None,
            turnovers: dict[tuple[str, date], float] | None = None) -> BacktestResult:
        """运行回测。

        data: 全市场日线，含列 ts_code, trade_date, open, high, low, close（可含更多列）。
        volume_ratios / turnovers: 可选，(code, day) -> 值；缺失则筛选器标记"数据不可得"。
        """
        if data.empty:
            return BacktestResult([], [], self.initial_cash, self.initial_cash)

        volume_ratios = volume_ratios or {}
        turnovers = turnovers or {}
        account = Account(self.initial_cash)
        data = data.copy()
        data["trade_date"] = pd.to_datetime(data["trade_date"]).dt.date
        days = sorted(data["trade_date"].unique())
        # 按 (code, day) 建索引，便于按日取数
        by_day: dict[date, pd.DataFrame] = {
            day: group for day, group in data.groupby("trade_date")
        }

        equity_curve: list[DailyEquity] = []

        for day in days:
            today = by_day[day]
            # 截至当日的历史（按股票分组累积，防未来函数）
            for code, pos in list(account.positions.items()):
                row = today[today["ts_code"] == code]
                if row.empty:
                    continue
                bar = row.iloc[0]
                pos.hold_days += 1
                exit_reason, exit_price = self._check_exit(pos, bar)
                if exit_reason:
                    self._close_position(account, pos, exit_reason, exit_price, day)

            # 买入：对当天所有股票做筛选（用截至当日的历史）
            for code, today_rows in today.groupby("ts_code"):
                if code in account.positions:
                    continue
                hist = data[(data["ts_code"] == code) & (data["trade_date"] <= day)]
                if hist.empty:
                    continue
                vr = volume_ratios.get((code, day))
                tr = turnovers.get((code, day))
                result: FilterResult = screen(code, day, hist, self.params, vr, tr)
                if not result.passed:
                    continue
                close = float(today_rows.iloc[0]["close"])
                if close <= 0:
                    continue
                self._open_position(account, code, day, close, result)

            # 记录当日权益：用收盘价给持仓估值
            close_by_code = dict(zip(today["ts_code"], today["close"]))
            prices = {code: float(close_by_code[code]) for code in account.positions
                      if code in close_by_code}
            equity_curve.append(DailyEquity(day, account.total_equity(prices)))

        final = equity_curve[-1].equity if equity_curve else self.initial_cash
        return BacktestResult(equity_curve, account.trades, self.initial_cash, final)

    def _check_exit(self, pos: Position, bar: pd.Series) -> tuple[str | None, float]:
        """检查卖出触发。返回 (原因, 成交价)；未触发返回 (None, 0)。"""
        high, low = float(bar["high"]), float(bar["low"])
        close = float(bar["close"])
        # 同日双触发，保守按止损先
        if low <= pos.stop_loss_price:
            return "止损", self._sell_exec_price(pos.stop_loss_price)
        if high >= pos.take_profit_price:
            return "止盈", self._sell_exec_price(pos.take_profit_price)
        if pos.hold_days >= self.params.risk.max_hold_days:
            return "到期", self._sell_exec_price(close)
        return None, 0.0

    def _sell_exec_price(self, trigger_price: float) -> float:
        """卖出成交价 = 触发价 - 滑点（向不利方向偏移）。"""
        return trigger_price * (1 - self.costs.slippage_pct / 100.0)

    def _buy_exec_price(self, close: float) -> float:
        """买入成交价 = 收盘价 + 滑点。"""
        return close * (1 + self.costs.slippage_pct / 100.0)

    def _open_position(self, account: Account, code: str, day: date, close: float,
                       result: FilterResult) -> None:
        """开仓：按可用现金买最大整数手（100 股）。"""
        exec_price = self._buy_exec_price(close)
        if exec_price <= 0:
            return
        max_shares = int(account.cash // (exec_price * 100)) * 100
        if max_shares <= 0:
            return
        amount = exec_price * max_shares
        fee = buy_cost(amount, self.costs).total
        if amount + fee > account.cash:
            max_shares -= 100
            if max_shares <= 0:
                return
            amount = exec_price * max_shares
            fee = buy_cost(amount, self.costs).total
        account.cash -= amount + fee
        account.positions[code] = Position(
            ts_code=code, buy_date=day, buy_price=exec_price, shares=max_shares,
            stop_loss_price=exec_price * (1 - self.params.risk.stop_loss_pct / 100.0),
            take_profit_price=exec_price * (1 + self.params.risk.take_profit_pct / 100.0),
        )

    def _close_position(self, account: Account, pos: Position, reason: str,
                        exec_price: float, day: date) -> None:
        """平仓：计算盈亏（含卖出成本），记入交易明细。"""
        amount = exec_price * pos.shares
        fee = sell_cost(amount, self.costs).total
        account.cash += amount - fee
        buy_amount = pos.buy_price * pos.shares
        buy_fee = buy_cost(buy_amount, self.costs).total
        pnl = amount - fee - buy_amount - buy_fee
        account.trades.append(Trade(
            ts_code=pos.ts_code, buy_date=pos.buy_date, sell_date=day,
            buy_price=pos.buy_price, sell_price=exec_price, shares=pos.shares,
            pnl=pnl, pnl_pct=pnl / (buy_amount + buy_fee) * 100.0 if buy_amount else 0.0,
            exit_reason=reason,
        ))
        del account.positions[pos.ts_code]
