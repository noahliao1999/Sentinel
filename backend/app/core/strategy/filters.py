"""五阶段选股筛选器：逐层判断，输出每阶段的通过与否和大白话原因。

设计要点：
- 纯函数，输入历史日线 DataFrame + 参数，不读文件、不依赖数据源。
- 防未来函数：只看传入的"截至当日"数据。
- 数据不可得时（量比/换手率需 daily_basic，200积分档可能受限）明确标注，
  绝不静默当作 0 通过——这是需求文档的底线。
"""

from dataclasses import dataclass
from datetime import date

import pandas as pd

from .indicators import (
    deviation_pct, drawdown_from_high, ma, recent_gain_pct,
    resistance_high, support_low,
)
from ..backtest.adjust import with_adjusted
from .params import StrategyParams
from .universe import universe_note


@dataclass
class StageResult:
    """一个阶段的判断结果。"""

    name: str          # 阶段名（大白话）
    passed: bool       # 是否通过
    reason: str        # 大白话原因
    available: bool = True  # 数据是否可得；False 表示无法判断（不视为通过）


@dataclass
class FilterResult:
    """一只股票某一天的完整筛选结果。"""

    ts_code: str
    day: date
    stages: list[StageResult]
    support: float = 0.0     # 支撑位（近N日低点）
    resistance: float = 0.0  # 压力位（近N日高点）
    universe_note: str = ""  # 被股票池规则剔除的原因（空=合格）

    @property
    def passed(self) -> bool:
        """全部阶段通过且不属于被剔除的股票池才算入选。

        数据不可得的阶段以 passed=True + available=False 表示"未验证、不否决"，
        这样 200 积分档拿不到 daily_basic 时系统仍能工作；不可得会在 reasons 里
        明确标注，绝不静默当作 0。
        """
        return all(s.passed for s in self.stages) and not self.universe_note

    @property
    def has_unverified(self) -> bool:
        """是否存在数据不可得（未验证）的阶段。"""
        return any(not s.available for s in self.stages)

    @property
    def reasons(self) -> list[str]:
        out = [f"{s.name}：{s.reason}" for s in self.stages]
        if self.universe_note:
            out.append(f"股票池过滤：{self.universe_note}")
        return out


def screen(ts_code: str, day: date, history: pd.DataFrame, params: StrategyParams,
           volume_ratio: float | None = None, turnover_pct: float | None = None,
           name: str = "") -> FilterResult:
    """对一只股票截至 day 的历史做五阶段筛选。

    history 需含列：trade_date, open, high, low, close（按日期升序，最后一行是 day）。
    volume_ratio / turnover_pct 为可选当日指标；None 表示数据不可得。
    """
    stages: list[StageResult] = []
    # 指标用复权价算，避免除权跳空误判；支撑/压力最后换算回"今日价位"
    hist = with_adjusted(history)
    close = hist["adj_close"]
    high = hist["adj_high"]
    low = hist["adj_low"]
    last_close = float(close.iloc[-1])
    factor_last = float(hist["adj_factor"].iloc[-1]) if "adj_factor" in hist else 1.0
    if not factor_last or factor_last <= 0:
        factor_last = 1.0

    # 一、大方向
    ma_line = ma(close, params.trend.ma_window)
    ma_value = float(ma_line.iloc[-1]) if ma_line.notna().any() else 0.0
    above = params.trend.above_ma and ma_value > 0 and last_close > ma_value
    deviation = deviation_pct(last_close, ma_value)
    if params.trend.long_term_up and not above:
        stages.append(StageResult("长期趋势", False, "股价还没站上均线，等走好再说",
                                  available=ma_value > 0))
    elif params.trend.long_term_up and deviation > params.trend.max_deviation_pct:
        stages.append(StageResult("长期趋势", False,
                                  f"离均线太远了（{deviation:.1f}%），涨太多不追"))
    else:
        stages.append(StageResult("长期趋势", True, "长期方向向上"))

    # 二、有没有人买（数据不可得则明确标注）
    if volume_ratio is None or turnover_pct is None:
        # 数据不可得：标注"未验证"，不否决——否则 200 积分档永远选不出票
        stages.append(StageResult(
            "有没有人买", True, "量比/换手数据暂不可得，本项未验证（不参与判断）", available=False,
        ))
    else:
        vol_ok = volume_ratio >= params.volume.min_volume_ratio
        turn_ok = params.volume.turnover_min_pct <= turnover_pct <= params.volume.turnover_max_pct
        stages.append(StageResult(
            "有没有人买", vol_ok and turn_ok,
            f"量比{volume_ratio:.2f}、换手{turnover_pct:.1f}%，"
            + ("成交活跃" if vol_ok and turn_ok else "成交不够活跃或过热"),
        ))

    # 三、位置划不划算
    dd_window = params.position.drawdown_window
    drawdown = drawdown_from_high(high.tail(dd_window) if dd_window > 0 else high)
    gain_window = params.position.gain_window
    gain = recent_gain_pct(close, gain_window)
    pos_ok = drawdown >= params.position.min_drawdown_pct and gain <= params.position.max_recent_gain_pct
    stages.append(StageResult(
        "位置划不划算", pos_ok,
        f"距高点回撤{drawdown:.1f}%、近{gain_window}日涨{gain:.1f}%，"
        + ("位置合适" if pos_ok else "位置偏高，先不追"),
    ))

    # 四、买卖价位（支撑/压力供回测用，本身不作为否决条件）
    support_adj = support_low(low, params.price.support_window)
    resistance_adj = resistance_high(high, params.price.resistance_window)
    support = support_adj / factor_last if support_adj else 0.0
    resistance = resistance_adj / factor_last if resistance_adj else 0.0
    stages.append(StageResult("买卖价位", True, "已算好支撑位和压力位"))

    # 五、风控参数只用于卖出，不作为买入筛选条件
    stages.append(StageResult("风控", True, "买入后按止盈止损和持有天数管理"))

    amount_wan = None
    if "amount" in history.columns and len(history):
        try:
            raw_amount = float(history["amount"].iloc[-1])
            amount_wan = raw_amount / 10.0  # 千元 -> 万元
        except (TypeError, ValueError):
            amount_wan = None
    note = universe_note(params.universe, name=name, bars=len(history),
                         amount_wan=amount_wan)
    return FilterResult(ts_code=ts_code, day=day, stages=stages,
                        support=support, resistance=resistance, universe_note=note or "")
