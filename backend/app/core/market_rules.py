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


def limit_status(pre_close, high, low, close, ts_code: str, name: str = "",
                 open_price=None) -> dict:
    """按真实涨跌停价判定状态（唯一口径），供打板池/情绪面板共用。

    与「涨幅达阈值」的区别：必须最高价/最低价真正触及按昨收算出的涨停价/跌停价，
    涨 5.26% 但没到涨停价的 ST 股不会被误判成涨停。主板 ST 若价格越过 5% 区间，
    说明该股实际按 10% 交易（如退市整理期），自动改用 10% 档位。

    返回 up_lim/down_lim、touch_up/touch_down、sealed_up/sealed_down、
    broken_up/broken_down、one_word_up/one_word_down、t_word；昨收无效时全部为空/False。
    open_price 缺省按收盘价处理（此时一字板判定仍正确，T 字板不可用）。
    """
    empty = {
        "up_lim": None, "down_lim": None,
        "touch_up": False, "touch_down": False,
        "sealed_up": False, "sealed_down": False,
        "broken_up": False, "broken_down": False,
        "one_word_up": False, "one_word_down": False, "t_word": False,
    }
    try:
        pc = float(pre_close)
        hi, lo, cl = float(high), float(low), float(close)
        op = float(close) if open_price is None else float(open_price)
    except (TypeError, ValueError):
        return empty
    if pc != pc or pc <= 0 or any(v != v for v in (hi, lo, cl)):
        return empty

    prices = limit_prices(pc, ts_code, name)
    if prices is None:
        return empty
    up_lim, down_lim = prices
    if limit_ratio(ts_code, name) == 0.05 and (hi > up_lim + 0.005 or lo < down_lim - 0.005):
        alt = limit_prices_for_ratio(pc, 0.10)
        if alt is not None:
            up_lim, down_lim = alt
    if hi > up_lim + 0.005 or lo < down_lim - 0.005:
        return empty  # 越出所有档位（新股无涨跌幅等），不算涨跌停

    touch_up = abs(hi - up_lim) < 0.005
    touch_down = abs(lo - down_lim) < 0.005
    sealed_up = touch_up and abs(cl - up_lim) < 0.005
    sealed_down = touch_down and abs(cl - down_lim) < 0.005
    return {
        "up_lim": up_lim, "down_lim": down_lim,
        "touch_up": touch_up, "touch_down": touch_down,
        "sealed_up": sealed_up, "sealed_down": sealed_down,
        "broken_up": touch_up and not sealed_up,
        "broken_down": touch_down and not sealed_down,
        "one_word_up": sealed_up and abs(op - up_lim) < 0.005 and abs(lo - up_lim) < 0.005,
        "one_word_down": sealed_down and abs(op - down_lim) < 0.005 and abs(hi - down_lim) < 0.005,
        "t_word": sealed_up and abs(op - hi) < 0.005 and lo < hi - 0.005,
    }
