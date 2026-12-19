"""五阶段策略参数模型。

每条参数都配一句"大白话"说明（help），界面直接用它展示，新手不用懂技术指标。
默认值来自需求文档第一版范围表。
"""

from pydantic import BaseModel, Field


def _help(text: str) -> dict:
    """把大白话说明放进 json_schema_extra，供界面读取。"""
    return {"help": text}


class TrendParams(BaseModel):
    """一、大方向：只看长期走好的票。"""

    long_term_up: bool = Field(default=True, json_schema_extra=_help("只看长期走好的票"))
    above_ma: bool = Field(default=True, json_schema_extra=_help("股价要在均线之上"))
    ma_window: int = Field(
        default=20, ge=2,
        json_schema_extra=_help("用多少天的均线判断趋势（20=短期，60/120=更长期）"),
    )
    max_deviation_pct: float = Field(
        default=8.0, ge=0,
        json_schema_extra=_help("涨太多不追（偏离均线不超过这个百分比）"),
    )


class VolumeParams(BaseModel):
    """二、有没有人买：成交是否活跃。"""

    min_volume_ratio: float = Field(
        default=1.3, ge=0,
        json_schema_extra=_help("太低成交太冷清（量比下限）"),
    )
    turnover_min_pct: float = Field(
        default=3.0, ge=0,
        json_schema_extra=_help("换手率下限，太低没人气"),
    )
    turnover_max_pct: float = Field(
        default=15.0, ge=0,
        json_schema_extra=_help("换手率上限，太高像出货"),
    )


class PositionParams(BaseModel):
    """三、位置划不划算：当前价位是否有空间。"""

    min_drawdown_pct: float = Field(
        default=35.0, ge=0,
        json_schema_extra=_help(
            "从高点跌下来才有空间（距高点回撤至少这么多）。第一版用它代替需5000积分的筹码集中度"
        ),
    )
    drawdown_window: int = Field(
        default=0, ge=0,
        json_schema_extra=_help("回撤看最近多少天的高点（0=全部历史，250约一年）"),
    )
    max_recent_gain_pct: float = Field(
        default=20.0, ge=0,
        json_schema_extra=_help("近N日涨幅不超过这个数，短期涨太多不追"),
    )
    gain_window: int = Field(
        default=20, ge=2,
        json_schema_extra=_help("上面说的近N日是最近多少个交易日"),
    )


class PriceParams(BaseModel):
    """四、买卖价位：压力位与支撑位的算法。"""

    resistance_window: int = Field(
        default=20, ge=2,
        json_schema_extra=_help("压力位取近N日高点，涨到这里算突破"),
    )
    support_window: int = Field(
        default=20, ge=2,
        json_schema_extra=_help("支撑位取近N日低点，跌破这里就离场"),
    )
    exit_on_support_break: bool = Field(
        default=False,
        json_schema_extra=_help("跌破支撑位就离场（开关；配合上面的支撑位天数）"),
    )


class RiskParams(BaseModel):
    """五、风控：什么时候卖。"""

    take_profit_pct: float = Field(
        default=12.0, gt=0,
        json_schema_extra=_help("涨到这个百分比就卖（止盈）"),
    )
    stop_loss_pct: float = Field(
        default=5.0, gt=0,
        json_schema_extra=_help("亏到这个百分比无条件走（止损）"),
    )
    trailing_stop_pct: float = Field(
        default=0.0, ge=0,
        json_schema_extra=_help("移动止损：从持有后的最高价回落这么多就卖（0=关闭）"),
    )
    max_hold_days: int = Field(
        default=10, gt=0,
        json_schema_extra=_help("最多持有天数，到期没涨就退"),
    )
    max_open_positions: int = Field(
        default=1, ge=1,
        json_schema_extra=_help("同时最多拿几只票（越少出手越谨慎）"),
    )
    position_size_pct: float = Field(
        default=100.0, gt=0, le=100,
        json_schema_extra=_help("每笔买入最多用账户资金的百分之多少（想同时拿多只票就调小，如30）"),
    )
    min_days_between_entries: int = Field(
        default=10, ge=0,
        json_schema_extra=_help("两次买入至少隔几天（等待机会，不要天天买）"),
    )
    cooldown_days_after_loss: int = Field(
        default=20, ge=0,
        json_schema_extra=_help("亏一笔后冷静几天再出手（避免连续追单）"),
    )
    account_stop_pct: float = Field(
        default=10.0, ge=0,
        json_schema_extra=_help("账户总资金从最高点亏到这个比例就停手，卖掉持仓不再买（0=关掉）"),
    )
    account_stop_cooldown_days: int = Field(
        default=0, ge=0,
        json_schema_extra=_help("触发账户止损后暂停多少自然日再恢复（0=本轮不再恢复，长周期回测建议填 20 观察后续）"),
    )


class UniverseParams(BaseModel):
    """六、股票池过滤：先排掉不该碰的票，再看策略信号。"""

    exclude_st: bool = Field(
        default=True,
        json_schema_extra=_help("剔除 ST/*ST/退市整理股（需本地行业缓存带股票名称）"),
    )
    min_list_days: int = Field(
        default=60, ge=0,
        json_schema_extra=_help("上市不足 N 个交易日的次新股不碰（0=关闭）"),
    )
    min_amount_wan: float = Field(
        default=3000.0, ge=0,
        json_schema_extra=_help("当日成交额低于 N 万元不碰（太冷门成交不可信；0=关闭）"),
    )
    regime_filter: bool = Field(
        default=False,
        json_schema_extra=_help("大盘择时：全市场等权指数在均线下方时禁止开新仓（默认关，建议打开对照）"),
    )
    regime_ma_window: int = Field(
        default=20, ge=2,
        json_schema_extra=_help("上面说的均线用多少日（20 约一个月）"),
    )


class StrategyParams(BaseModel):
    """完整策略参数：五阶段分组 + 股票池过滤。界面按这个结构渲染参数表。"""

    trend: TrendParams = Field(default_factory=TrendParams)
    volume: VolumeParams = Field(default_factory=VolumeParams)
    position: PositionParams = Field(default_factory=PositionParams)
    price: PriceParams = Field(default_factory=PriceParams)
    risk: RiskParams = Field(default_factory=RiskParams)
    universe: UniverseParams = Field(default_factory=UniverseParams)
