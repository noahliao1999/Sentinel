"""股票池过滤：先排除不该碰的票，再谈策略信号。

三条基础过滤（可关）：
- 剔除 ST / *ST / 退市整理股（需股票名称；无名称数据时不生效，不臆断）；
- 剔除上市不足 min_list_days 个交易日的次新股（用该票在数据中的累计 K 线数近似）；
- 剔除当日成交额低于 min_amount_wan 万元的票（流动性太差，回测成交价不可信）。

口径统一：filters.screen（单票诊断）与 screen_batch.passed_set（批量筛选）共用
本模块，保证回测信号与诊断结论一致。数据缺少 amount 列（合成测试）时跳过成交额项。
"""

from __future__ import annotations

import pandas as pd

from .params import UniverseParams


def is_st_name(name: str) -> bool:
    text = str(name or "").upper()
    return "ST" in text or "退" in text


def universe_note(params: UniverseParams, name: str = "", bars: int = 0,
                  amount_wan: float | None = None) -> str | None:
    """返回不符合股票池规则的原因（大白话）；合格返回 None。"""
    if params.exclude_st and is_st_name(name):
        return "属于 ST/退市整理股，按股票池规则剔除"
    if params.min_list_days > 0 and bars < params.min_list_days:
        return f"上市不足 {params.min_list_days} 个交易日（次新股），按股票池规则剔除"
    if (params.min_amount_wan > 0 and amount_wan is not None
            and amount_wan == amount_wan and amount_wan < params.min_amount_wan):
        return (f"当日成交额 {amount_wan:,.0f} 万元，低于 {params.min_amount_wan:,.0f} 万元"
                f"（流动性不足），按股票池规则剔除")
    return None


def eligible_mask(group: pd.DataFrame, params: UniverseParams,
                  names: dict[str, str] | None = None, code: str = "") -> pd.Series:
    """对一只股票（按日期升序）逐日算股票池合格掩码。

    与 universe_note 同口径：bars = 当日为止该票累计 K 线数（1 起），
    amount_wan = 当日成交额 / 10（Tushare amount 单位千元）。
    """
    n = len(group)
    mask = pd.Series(True, index=group.index)
    if n == 0:
        return mask
    name = (names or {}).get(code, "")
    if params.exclude_st and is_st_name(name):
        mask[:] = False
    if params.min_list_days > 0:
        bars = pd.Series(range(1, n + 1), index=group.index)
        mask &= bars >= params.min_list_days
    if params.min_amount_wan > 0 and "amount" in group.columns:
        amount_wan = pd.to_numeric(group["amount"], errors="coerce") / 10.0
        mask &= amount_wan.isna() | (amount_wan >= params.min_amount_wan)
    return mask
