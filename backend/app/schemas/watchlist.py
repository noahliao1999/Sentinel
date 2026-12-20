"""量化选股的 API 数据结构：下一交易日关注池（Flutter 与 H5 共用）。"""

from datetime import date

from pydantic import BaseModel


class WatchLevelsItem(BaseModel):
    entry_note: str
    stop_loss_pct: float
    take_profit_pct: float
    trailing_stop_pct: float
    max_hold_days: int
    position_size_pct: float
    exit_on_support_break: bool
    support_window: int
    resistance_window: int
    ma_window: int
    gain_window: int
    drawdown_window: int
    min_amount_wan: float


class WatchItemSchema(BaseModel):
    ts_code: str
    name: str
    industry: str
    close: float
    pct_chg: float | None
    amount_wan: float | None
    drawdown_pct: float | None
    gain_pct: float | None
    ma_value: float | None
    ma_dev_pct: float | None
    support: float | None
    resistance: float | None
    stop_price: float | None
    take_price: float | None
    sealed_up: bool
    signal_count: int
    win_rate_pct: float
    win_rate_ci_low_pct: float
    win_rate_ci_high_pct: float
    expectancy_pct: float
    avg_return_pct: float
    profit_factor: float | None
    avg_hold_days: float
    sample_warning: bool
    grade: str            # focus / watch / observe
    grade_text: str       # 重点 / 关注 / 观察
    grade_reason: str
    reasons: list[str]


class WatchCounts(BaseModel):
    total: int
    focus: int
    watch: int
    observe: int
    solid: int
    pool: int = 0        # 关注池 = 重点 + 关注


class WatchlistReport(BaseModel):
    as_of: date
    lookback_start: date
    lookback_end: date
    min_samples: int
    regime_enabled: bool
    regime_ok: bool
    regime_ma_window: int
    regime_note: str
    levels: WatchLevelsItem
    counts: WatchCounts
    items: list[WatchItemSchema]
    baseline_win_rate_pct: float
    baseline_count: int
    baseline_expectancy_pct: float
    note: str
