"""量化选股服务：串起数据服务与下一交易日关注池分析。

核心分析（core.analysis.watchlist）只吃 DataFrame；本层负责取数、定目标日、转 API 结构。
"""

from datetime import date, timedelta

import pandas as pd

from data.service import DataService

from ..core.analysis import market, watchlist
from ..core.strategy.params import StrategyParams
from ..schemas.watchlist import (
    WatchCounts, WatchItemSchema, WatchLevelsItem, WatchlistReport,
)

DEFAULT_LOOKBACK_DAYS = 1095  # 默认回溯约 3 年，保证历史信号样本充足


class WatchlistService:
    def __init__(self, data_service: DataService | None = None):
        self._data = data_service or DataService()

    def run(self, target_day: date | None = None,
            params: StrategyParams | None = None,
            lookback_days: int = DEFAULT_LOOKBACK_DAYS) -> WatchlistReport:
        """目标日收盘后的下一交易日关注池。

        target_day 不传则用本地数据的最新交易日（每日收盘后看的就是它）。
        """
        end = target_day or date.today()
        start = end - timedelta(days=lookback_days)
        frame = self._data.daily(start, end)
        if frame.empty:
            raise ValueError("所选区间没有数据，请先用 pull 命令拉取日线")
        if target_day is None:
            target_day = pd.to_datetime(frame["trade_date"]).max().date()

        names = self._safe_map(self._data.names)
        try:
            industries = market._load_industry()
        except Exception:
            industries = {}

        result = watchlist.build(frame, target_day, params, names=names, industries=industries)
        lv = result.levels
        return WatchlistReport(
            as_of=result.as_of,
            lookback_start=result.lookback_start,
            lookback_end=result.lookback_end,
            min_samples=result.min_samples,
            regime_enabled=result.regime_enabled,
            regime_ok=result.regime_ok,
            regime_ma_window=result.regime_ma_window,
            regime_note=result.regime_note,
            levels=WatchLevelsItem(
                entry_note=lv.entry_note,
                stop_loss_pct=lv.stop_loss_pct,
                take_profit_pct=lv.take_profit_pct,
                trailing_stop_pct=lv.trailing_stop_pct,
                max_hold_days=lv.max_hold_days,
                position_size_pct=lv.position_size_pct,
                exit_on_support_break=lv.exit_on_support_break,
                support_window=lv.support_window,
                resistance_window=lv.resistance_window,
                ma_window=lv.ma_window,
                gain_window=lv.gain_window,
                drawdown_window=lv.drawdown_window,
                min_amount_wan=lv.min_amount_wan,
            ),
            counts=WatchCounts(**result.counts),
            items=[WatchItemSchema(
                ts_code=x.ts_code,
                name=x.name,
                industry=x.industry,
                close=x.close,
                pct_chg=x.pct_chg,
                amount_wan=x.amount_wan,
                drawdown_pct=x.drawdown_pct,
                gain_pct=x.gain_pct,
                ma_value=x.ma_value,
                ma_dev_pct=x.ma_dev_pct,
                support=x.support,
                resistance=x.resistance,
                stop_price=x.stop_price,
                take_price=x.take_price,
                sealed_up=x.sealed_up,
                signal_count=x.signal_count,
                win_rate_pct=x.win_rate_pct,
                win_rate_ci_low_pct=x.win_rate_ci_low_pct,
                win_rate_ci_high_pct=x.win_rate_ci_high_pct,
                expectancy_pct=x.expectancy_pct,
                avg_return_pct=x.avg_return_pct,
                profit_factor=x.profit_factor,
                avg_hold_days=x.avg_hold_days,
                sample_warning=x.sample_warning,
                grade=x.grade,
                grade_text=x.grade_text,
                grade_reason=x.grade_reason,
                reasons=x.reasons,
            ) for x in result.items],
            baseline_win_rate_pct=result.baseline_win_rate_pct,
            baseline_count=result.baseline_count,
            baseline_expectancy_pct=result.baseline_expectancy_pct,
            note=result.note,
        )

    @staticmethod
    def _safe_map(getter) -> dict[str, str]:
        if not callable(getter):
            return {}
        try:
            value = getter()
        except Exception:
            return {}
        return value if isinstance(value, dict) else {}
