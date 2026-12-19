"""A 股交易规则：涨跌停阈值与封板判定。

供打板/龙头分析与回测撮合共用，保证"涨停怎么算"只有一套口径：
- 主板 9.8%、创业板/科创板 19.8%、北交所 29.8%、ST 4.8%（留 0.2% 容差）；
- 涨停封板 = 涨幅达阈值且收盘价 = 最高价；跌停封板 = 跌幅达阈值且收盘价 = 最低价；
- 无涨跌幅数据（合成测试/缺列）一律返回 False，不影响旧逻辑。
"""


from decimal import Decimal, ROUND_HALF_UP


def _code6(ts_code: str) -> str:
    return str(ts_code or "").split(".")[0]


def limit_ratio(ts_code: str, name: str = "") -> float:
    """涨跌停幅度（比例）：创业/科创 20%、北交 30%、主板 ST 5%、主板 10%。

    注意：创业板/科创板/北交所即便带 ST 也是 20%/30%，ST 5% 只适用于主板。
    """
    code = _code6(ts_code)
    if code.startswith(("300", "301", "688", "689")):
        return 0.20
    if code.startswith(("8", "4", "92")):
        return 0.30
    if "ST" in str(name or "").upper():
        return 0.05
    return 0.10


def limit_prices_for_ratio(pre_close, ratio: float) -> tuple[float, float] | None:
    """由昨收与给定涨跌幅比例算涨停价/跌停价（四舍五入到分）；昨收无效返回 None。"""
    try:
        pc = float(pre_close)
    except (TypeError, ValueError):
        return None
    if pc != pc or pc <= 0:
        return None
    base = Decimal(str(pc))
    one = Decimal("1")
    r = Decimal(str(ratio))
    up = (base * (one + r)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    down = (base * (one - r)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    return float(up), float(down)


def limit_prices(pre_close, ts_code: str, name: str = "") -> tuple[float, float] | None:
    """按板块/ST 规则算涨停价/跌停价；昨收无效返回 None。"""
    return limit_prices_for_ratio(pre_close, limit_ratio(ts_code, name))


def limit_threshold(ts_code: str, name: str = "") -> float:
    """按板块/ST 返回涨跌停阈值（百分比，带 0.2 容差）。"""
    return round(limit_ratio(ts_code, name) * 100.0 - 0.2, 1)


def _pct(pct_chg) -> float | None:
    try:
        v = float(pct_chg)
    except (TypeError, ValueError):
        return None
    return None if v != v else v


def is_limit_up(pct_chg, ts_code: str, name: str = "") -> bool:
    pct = _pct(pct_chg)
    return pct is not None and pct >= limit_threshold(ts_code, name)


def is_limit_down(pct_chg, ts_code: str, name: str = "") -> bool:
    pct = _pct(pct_chg)
    return pct is not None and pct <= -limit_threshold(ts_code, name)


def is_sealed_limit_up(pct_chg, high, close, ts_code: str, name: str = "") -> bool:
    """涨停且收盘封在最高价（板上买不到，回测不得按收盘价成交）。"""
    if not is_limit_up(pct_chg, ts_code, name):
        return False
    try:
        return abs(float(close) - float(high)) < 0.005
    except (TypeError, ValueError):
        return False


def is_sealed_limit_down(pct_chg, low, close, ts_code: str, name: str = "") -> bool:
    """跌停且收盘封在最低价（板上卖不掉，回测只能顺延到下一交易日）。"""
    if not is_limit_down(pct_chg, ts_code, name):
        return False
    try:
        return abs(float(close) - float(low)) < 0.005
    except (TypeError, ValueError):
        return False
