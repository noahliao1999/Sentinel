"""信号胜率分析 API 数据结构：纯数据，H5 与 Flutter 共用。"""

from datetime import date

from pydantic import BaseModel


class OutcomeItem(BaseModel):
    signal_day: date
    sell_day: date
    pnl_pct: float
    exit_reason: str


class CandidateOddsItem(BaseModel):
    ts_code: str
    signal_count: int          # 历史同类信号次数（样本数）
    win_rate_pct: float
    avg_return_pct: float
    avg_win_pct: float
    avg_loss_pct: float
    profit_factor: float | None  # 盈亏比；None=全胜没有亏损样本
    recent: list[OutcomeItem]  # 最近几次出手
    sample_warning: bool       # 样本不足，仅供参考


class SignalOddsReport(BaseModel):
    as_of: date                # 目标日
    lookback_start: date
    lookback_end: date
    min_samples: int
    candidate_count: int
    candidates: list[CandidateOddsItem]
