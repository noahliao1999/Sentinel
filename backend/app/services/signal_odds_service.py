"""出手胜率服务：串起数据服务与信号胜率分析。

核心分析只吃 DataFrame，不读文件；本层负责取数、定目标日、转 API 结构。
"""

from datetime import date, timedelta

from data.service import DataService

from ..core.analysis import signal_odds
from ..core.strategy.params import StrategyParams
from ..schemas.signal_odds import (
    CandidateOddsItem, OutcomeItem, SignalOddsReport,
)

DEFAULT_LOOKBACK_DAYS = 1095  # 默认回溯约 3 年，保证有足够历史样本


class SignalOddsService:
    def __init__(self, data_service: DataService | None = None):
        self._data = data_service or DataService()

    def run(self, target_day: date | None = None, params: StrategyParams | None = None,
            lookback_days: int = DEFAULT_LOOKBACK_DAYS) -> SignalOddsReport:
        """计算目标日候选股的历史信号胜率。

        target_day 不传则用本地数据的最新交易日。
        lookback_days 控制回溯多久（样本区间），默认 3 年。
        """
        end = target_day or date.today()
        start = end - timedelta(days=lookback_days)
        frame = self._data.daily(start, end)
        if frame.empty:
            raise ValueError("所选区间没有数据，请先用 pull 命令拉取日线")

        # 未指定目标日 → 用数据里的最后一个交易日（而不是今天，避免非交易日扑空）
        if target_day is None:
            target_day = frame["trade_date"].max()

        names = {}
        getter = getattr(self._data, "names", None)
        if callable(getter):
            try:
                value = getter()
                names = value if isinstance(value, dict) else {}
            except Exception:
                names = {}

        result = signal_odds.analyze(frame, target_day, params, names=names)

        candidates = []
        for c in result.candidates:
            candidates.append(CandidateOddsItem(
                ts_code=c.ts_code,
                signal_count=c.signal_count,
                win_rate_pct=round(c.win_rate_pct, 2),
                avg_return_pct=round(c.avg_return_pct, 2),
                avg_win_pct=round(c.avg_win_pct, 2),
                avg_loss_pct=round(c.avg_loss_pct, 2),
                profit_factor=round(c.profit_factor, 2) if c.profit_factor is not None else None,
                recent=[OutcomeItem(
                    signal_day=o.signal_day, sell_day=o.sell_day,
                    pnl_pct=round(o.pnl_pct, 2), exit_reason=o.exit_reason,
                ) for o in c.recent],
                sample_warning=c.sample_warning,
                win_rate_ci_low_pct=round(c.win_rate_ci_low_pct, 1),
                win_rate_ci_high_pct=round(c.win_rate_ci_high_pct, 1),
                expectancy_pct=round(c.expectancy_pct, 2),
                avg_hold_days=round(c.avg_hold_days, 1),
            ))

        return SignalOddsReport(
            as_of=result.as_of,
            lookback_start=result.lookback_start,
            lookback_end=result.lookback_end,
            min_samples=result.min_samples,
            candidate_count=len(candidates),
            candidates=candidates,
            baseline_win_rate_pct=round(result.baseline_win_rate_pct, 1),
            baseline_count=result.baseline_count,
            baseline_expectancy_pct=round(result.baseline_expectancy_pct, 2),
        )
