"""回测撮合引擎：逐日模拟，防未来函数。

口径（严格按需求文档）：
- 每个交易日先用当日最高价判断止盈、最低价判断止损；
  同日既触发止盈又触发止损时，保守按止损先触发。
- 触发价成交，卖出价再扣滑点；买入按收盘价成交并加滑点。
- 最多持有 max_hold_days 个交易日，到期按收盘价卖出。
- 只用截至当日的日线数据，不引用未来信息。
- 价格统一用复权价（见 adjust.with_adjusted）：除权除息跳空不会误触止损，
  报告的成交价/资金为复权口径（等同分红再投资），收益率与权益曲线正确。
"""

from dataclasses import dataclass
from datetime import date

import pandas as pd

from ..market_rules import is_sealed_limit_down, is_sealed_limit_up
from ..strategy.params import StrategyParams
from ..strategy.regime import regime_map
from ..strategy.screen_batch import candidate_scores, passed_set
from .adjust import with_adjusted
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
        self._on_log = None  # run() 时注入，用于逐笔打印过程日志
        self._names: dict[str, str] = {}  # 股票名称（识别 ST 涨跌停阈值用）

    def run(self, data: pd.DataFrame,
            volume_ratios: dict[tuple[str, date], float] | None = None,
            turnovers: dict[tuple[str, date], float] | None = None,
            on_progress=None,
            passed: set[tuple[str, date]] | None = None,
            on_log=None,
            names: dict[str, str] | None = None) -> BacktestResult:
        """运行回测。

        data: 全市场日线，含列 ts_code, trade_date, open, high, low, close（可含更多列）。
        volume_ratios / turnovers: 保留参数（当前筛选口径按"未验证、不否决"处理）。
        on_progress: 可选回调 (done, total, message)，供上层实时显示进度。
        passed: 可选，预先算好的通过集合。参数寻优时同一批选股参数可复用，避免重复计算。
        on_log: 可选回调 (text)，逐笔记录买卖与风控事件，供界面实时打印日志。
        """
        self._on_log = on_log
        self._names = names or {}
        if data.empty:
            if on_progress:
                on_progress(0, 0, "所选区间没有数据")
            return BacktestResult([], [], self.initial_cash, self.initial_cash)

        account = Account(self.initial_cash)
        # 全程在复权空间撮合：除权除息日价格连续，止盈止损/回撤/权益曲线
        # 都按"总收益（分红再投资）"口径计算；原始未复权价不再参与判断。
        data = with_adjusted(data)
        for _col in ("open", "high", "low", "close"):
            if f"adj_{_col}" in data.columns:
                data[_col] = data[f"adj_{_col}"].astype(float)
        data["trade_date"] = pd.to_datetime(data["trade_date"]).dt.date

        # 性能关键 1：筛选向量化，一次算出所有 (code, day) 是否通过。
        # 旧实现对每票每天用完整历史做 rolling，是 O(天数²) 的主瓶颈。
        if passed is None:
            if on_progress:
                on_progress(0, 0, "正在批量计算选股信号…")
            passed = passed_set(data, self.params, names=self._names)
        if on_log:
            on_log(f"选股筛选完成：区间内共有 {len(passed):,} 个「股票-交易日」通过筛选")

        # 同一天出现多只候选时的排序分：只在真的存在多信号日才计算，
        # 避免参数寻优时为空排名白算一遍。
        candidate_rank: dict[tuple[str, date], tuple[float, float]] = {}
        per_day: dict[date, int] = {}
        for _, d in passed:
            per_day[d] = per_day.get(d, 0) + 1
        if any(v > 1 for v in per_day.values()):
            candidate_rank = candidate_scores(
                data, self.params, names=self._names, passed=passed)
            if on_log:
                on_log("同日多只候选时按「回撤越深越优先 → 近N日涨幅越小 → 代码升序」排序，只取第一只")

        # 支撑位离场：预计算每只票每个交易日"前 N 日最低价"（不含当日，防未来函数）
        supports: dict[tuple[str, date], float] = {}
        price = self.params.price
        if price.exit_on_support_break:
            n = price.support_window
            for code, g in data.groupby("ts_code", sort=False):
                g = g.sort_values("trade_date")
                sup = g["low"].astype(float).rolling(n, min_periods=n).min().shift(1)
                for d, v in zip(g["trade_date"], sup):
                    if v == v and v > 0:
                        supports[(code, d)] = float(v)

        days = sorted(data["trade_date"].unique())
        by_day: dict[date, pd.DataFrame] = {
            day: group for day, group in data.groupby("trade_date")
        }

        # 市场状态过滤（择时）：等权指数在均线下方时禁止开新仓
        regime_ok: dict[date, bool] | None = None
        if self.params.universe.regime_filter:
            regime = regime_map(data, self.params.universe.regime_ma_window)
            if regime:
                regime_ok = regime
            elif on_log:
                on_log("市场状态过滤已开启，但数据缺少涨跌幅：本次不生效")
        passed_days = {d for _, d in passed} if regime_ok is not None else set()
        total = len(days)
        equity_curve: list[DailyEquity] = []
        if on_log:
            on_log(f"开始逐日模拟：共 {total} 个交易日，初始资金 {self.initial_cash:,.0f} 元")

        # 账户级风控状态：单笔止损只能防一次亏太多，账户级熔断才能防连续小亏叠加。
        peak_equity = self.initial_cash
        halted = False            # 账户止损触发后暂停开新仓
        halted_at: date | None = None  # 触发日（用于冷却后恢复）
        last_entry_day: date | None = None
        last_loss_day: date | None = None
        risk = self.params.risk

        # 性能关键 2：当日 {code: bar} 索引按需构建——只在「有持仓要检查卖出/估值」
        # 或「当日可开新仓」时才构造；空仓且不能买的日子跳过，避免每天把全市场
        # 5000 行转成 Python 对象（5 年数据可省 70%+ 的模拟耗时）。
        for idx, day in enumerate(days, start=1):
            today = by_day[day]
            bars: dict | None = None

            # 先处理持仓卖出（用当日 bar 的最高/最低/收盘价）
            if account.positions:
                bars = {row.ts_code: row for row in today.itertuples(index=False)}
                for code, pos in list(account.positions.items()):
                    bar = bars.get(code)
                    if bar is None:
                        continue
                    pos.hold_days += 1
                    # 跌停封死卖不掉：顺延到下一交易日再试（不能假装成交）
                    if self._sealed_down(bar, code):
                        if self._on_log:
                            self._on_log(f"{day} {code} 跌停封死，卖不出，顺延至下一交易日")
                        continue
                    # 移动止损：用截至昨日的持仓最高价上移止损线，避免用到今日盘中信息
                    if risk.trailing_stop_pct > 0 and pos.peak_price > 0:
                        trail = pos.peak_price * (1 - risk.trailing_stop_pct / 100.0)
                        if trail > pos.stop_loss_price:
                            pos.stop_loss_price = trail
                    exit_reason, exit_price = self._check_exit(
                        pos,
                        pd.Series({"open": bar.open, "high": bar.high,
                                   "low": bar.low, "close": bar.close}),
                        support=supports.get((code, day)),
                    )
                    if exit_reason:
                        self._close_position(account, pos, exit_reason, exit_price, day)
                        if account.trades and account.trades[-1].pnl <= 0:
                            last_loss_day = day
                    else:
                        pos.peak_price = max(pos.peak_price, float(bar.high))

            # 账户级止损：权益从历史最高点回撤超过阈值 → 全部平仓并停止开新仓
            if account.positions:
                if bars is None:
                    bars = {row.ts_code: row for row in today.itertuples(index=False)}
                mark = {code: float(bars[code].close)
                        for code in account.positions if code in bars}
            else:
                mark = {}
            equity_now = account.total_equity(mark)
            peak_equity = max(peak_equity, equity_now)
            if (not halted and risk.account_stop_pct > 0 and
                    equity_now <= peak_equity * (1 - risk.account_stop_pct / 100.0)):
                for code, pos in list(account.positions.items()):
                    bar = bars.get(code) if bars else None
                    if bar is not None and not self._sealed_down(bar, code):
                        self._close_position(
                            account, pos, "账户止损",
                            self._sell_exec_price(float(bar.close)), day,
                        )
                halted = True
                halted_at = day
                if on_log:
                    cooldown = risk.account_stop_cooldown_days
                    extra = (f"，冷却 {cooldown} 天后恢复" if cooldown > 0 else "，本轮不再开新仓")
                    on_log(
                        f"{day} 账户回撤触发止损：权益 {equity_now:,.0f} 元，"
                        f"较最高 {peak_equity:,.0f} 元回撤超过 {risk.account_stop_pct:g}%，"
                        f"清仓并停止开新仓{extra}"
                    )

            # 冷却结束：重置峰值后恢复开仓（0=本轮不再恢复）
            if (halted and halted_at is not None
                    and risk.account_stop_cooldown_days > 0
                    and (day - halted_at).days >= risk.account_stop_cooldown_days):
                halted = False
                peak_equity = equity_now
                halted_at = None
                if on_log:
                    on_log(f"{day} 账户止损冷却结束，峰值重置为 {equity_now:,.0f} 元并恢复交易")

            # 熔断后仍有持仓（跌停封死卖不掉的）：每个交易日继续尝试清仓
            if halted and account.positions:
                if bars is None:
                    bars = {row.ts_code: row for row in today.itertuples(index=False)}
                for code, pos in list(account.positions.items()):
                    bar = bars.get(code)
                    if bar is not None and not self._sealed_down(bar, code):
                        self._close_position(
                            account, pos, "账户止损",
                            self._sell_exec_price(float(bar.close)), day,
                        )

            # 买入：出手要少 —— 市场状态 + 持仓上限 + 两次买入间隔 + 亏损后冷静期
            regime_on = True
            if regime_ok is not None:
                regime_on = regime_ok.get(day, False)
                if not regime_on and day in passed_days and on_log:
                    on_log(
                        f"{day} 市场过滤：等权指数在 MA{self.params.universe.regime_ma_window} "
                        f"下方，有信号也不开新仓"
                    )
            can_buy = (not halted and regime_on and
                       len(account.positions) < risk.max_open_positions)
            if can_buy and last_entry_day is not None:
                can_buy = (day - last_entry_day).days >= risk.min_days_between_entries
            if can_buy and last_loss_day is not None:
                can_buy = (day - last_loss_day).days >= risk.cooldown_days_after_loss

            if can_buy:
                if bars is None:
                    bars = {row.ts_code: row for row in today.itertuples(index=False)}
                budget = equity_now * risk.position_size_pct / 100.0
                candidates = [
                    code for code in bars
                    if code not in account.positions and (code, day) in passed
                ]
                if len(candidates) > 1:
                    candidates.sort(key=lambda c: (
                        -candidate_rank.get((c, day), (0.0, 0.0))[0],
                        candidate_rank.get((c, day), (0.0, 0.0))[1],
                        c,
                    ))
                for code in candidates:
                    bar = bars[code]
                    close = float(bar.close)
                    if close <= 0:
                        continue
                    # 涨停封板（收盘=最高价）按收盘价买不到，跳过
                    if self._sealed_up(bar, code):
                        continue
                    cash_before = account.cash
                    self._open_position(account, code, day, close, None, budget=budget)
                    if account.cash < cash_before:  # 真的开成了仓
                        last_entry_day = day
                        break

            # 记录当日权益：用收盘价给持仓估值
            if account.positions:
                if bars is None:
                    bars = {row.ts_code: row for row in today.itertuples(index=False)}
                prices = {code: float(bars[code].close)
                          for code in account.positions if code in bars}
            else:
                prices = {}
            equity_curve.append(DailyEquity(day, account.total_equity(prices)))

            if on_progress and (idx % 20 == 0 or idx == total):
                on_progress(idx, total,
                            f"已模拟 {idx}/{total} 天，当前持仓 {len(account.positions)} 只，"
                            f"已完成交易 {len(account.trades)} 笔")

        final = equity_curve[-1].equity if equity_curve else self.initial_cash
        return BacktestResult(equity_curve, account.trades, self.initial_cash, final)

    def _sealed_up(self, bar, code: str) -> bool:
        """当日是否涨停封板（买不到）。"""
        return is_sealed_limit_up(
            getattr(bar, "pct_chg", None), getattr(bar, "high", None),
            getattr(bar, "close", None), code, self._names.get(code, ""),
        )

    def _sealed_down(self, bar, code: str) -> bool:
        """当日是否跌停封板（卖不掉）。"""
        return is_sealed_limit_down(
            getattr(bar, "pct_chg", None), getattr(bar, "low", None),
            getattr(bar, "close", None), code, self._names.get(code, ""),
        )

    def _check_exit(self, pos: Position, bar: pd.Series,
                    support: float | None = None) -> tuple[str | None, float]:
        """检查卖出触发。返回 (原因, 成交价)；未触发返回 (None, 0)。"""
        high, low = float(bar["high"]), float(bar["low"])
        close = float(bar["close"])
        has_open = "open" in bar
        open_ = float(bar["open"]) if has_open else low
        # 同日双触发，保守按止损先
        if low <= pos.stop_loss_price:
            # 跳空低开跌破止损：开盘即低于止损价，只能按开盘价成交（不能按止损价幻想成交）
            trigger = min(pos.stop_loss_price, open_) if has_open and open_ > 0 else pos.stop_loss_price
            return "止损", self._sell_exec_price(trigger)
        # 跌破支撑位离场：跳空低开则按开盘价成交，避免用不现实的价格
        if support is not None and support > 0 and low <= support:
            trigger = min(support, open_) if open_ > 0 else support
            return "支撑止损", self._sell_exec_price(trigger)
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
                       result=None, budget: float | None = None) -> None:
        """开仓：按可用资金买最大整数手（100 股）。result 保留兼容，不参与撮合。

        budget 为这笔最多可动用的金额（单笔仓位比例），None 表示用全部现金。
        """
        exec_price = self._buy_exec_price(close)
        if exec_price <= 0:
            return
        available = account.cash if budget is None else min(account.cash, budget)
        max_shares = int(available // (exec_price * 100)) * 100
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
        stop = exec_price * (1 - self.params.risk.stop_loss_pct / 100.0)
        take = exec_price * (1 + self.params.risk.take_profit_pct / 100.0)
        account.positions[code] = Position(
            ts_code=code, buy_date=day, buy_price=exec_price, shares=max_shares,
            stop_loss_price=stop, take_profit_price=take, peak_price=exec_price,
        )
        if self._on_log:
            self._on_log(
                f"{day} 买入 {code}：收盘价 {close:.2f}，成交价 {exec_price:.2f}，"
                f"{max_shares} 股（{amount:,.0f} 元），止盈 {take:.2f} / 止损 {stop:.2f}"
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
        pnl_pct = pnl / (buy_amount + buy_fee) * 100.0 if buy_amount else 0.0
        account.trades.append(Trade(
            ts_code=pos.ts_code, buy_date=pos.buy_date, sell_date=day,
            buy_price=pos.buy_price, sell_price=exec_price, shares=pos.shares,
            pnl=pnl, pnl_pct=pnl_pct, exit_reason=reason,
            hold_days=pos.hold_days,
        ))
        if self._on_log:
            self._on_log(
                f"{day} 卖出 {pos.ts_code}（{reason}）：成交价 {exec_price:.2f}，"
                f"盈亏 {pnl:+,.0f} 元（{pnl_pct:+.2f}%），持有 {pos.hold_days} 个交易日"
            )
        del account.positions[pos.ts_code]
