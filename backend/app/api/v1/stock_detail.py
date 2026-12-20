"""个股详情接口：点击连板/打板池个股进入详情，含次日涨停经验概率。

沿用本地真实日线，与打板四池、情绪面板同一套涨跌停口径。
H5 与 Flutter 共用；GET 同步返回（底层样本表按目标日缓存）。
"""

from datetime import date

from fastapi import APIRouter, HTTPException

from ...core.analysis import market, next_limit

router = APIRouter(prefix="/analysis/stock", tags=["个股详情"])


def _latest_data_day() -> date | None:
    days = market.available_trading_days()
    return date.fromisoformat(days[-1]) if days else None


@router.get("/detail")
def stock_detail(code: str, day: date | None = None,
                 lookback: int = 420, bars: int = 30):
    """个股详情：基本信息 + 近 N 日真实日线 + 统计 + 次日涨停概率。

    code 支持 000001 或 000001.SZ。day 不传用最近数据日。
    lookback 回溯交易日（决定概率样本量），bars 返回近期日线根数。
    """
    code = (code or "").strip()
    if not code:
        raise HTTPException(status_code=400, detail="code 不能为空")
    if lookback < 60 or lookback > 1000:
        raise HTTPException(status_code=400, detail="lookback 需在 60~1000 之间")
    if bars < 5 or bars > 120:
        raise HTTPException(status_code=400, detail="bars 需在 5~120 之间")
    target = day or _latest_data_day()
    if target is None:
        raise HTTPException(status_code=404, detail="本地暂无日线数据，请先拉取")
    try:
        return next_limit.detail(code, target, lookback_days=lookback, bars=bars)
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"计算个股详情失败：{exc}")
