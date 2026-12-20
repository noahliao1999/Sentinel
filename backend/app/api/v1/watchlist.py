"""量化选股接口：目标日收盘后筛出下一交易日要关注的票（含参考价位与历史赢面）。

POST /analysis/watchlist  body: {day?, params?, lookback_days?}
"""

from datetime import date

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel

from ...core.analysis import market
from ...core.strategy.params import StrategyParams
from ...schemas.watchlist import WatchlistReport
from ...services.watchlist_service import WatchlistService

router = APIRouter(prefix="/analysis", tags=["量化选股"])

_service = WatchlistService()
_CACHE: dict[tuple, WatchlistReport] = {}
_CACHE_MAX = 8


class WatchlistRequest(BaseModel):
    day: date | None = None
    params: StrategyParams | None = None
    lookback_days: int = 1095


@router.post("/watchlist", response_model=WatchlistReport)
def build_watchlist(req: WatchlistRequest):
    """目标日通过策略筛选的票 = 下一交易日关注池；附带历史胜率与参考价位。"""
    if req.lookback_days < 60:
        raise HTTPException(status_code=400, detail="回溯区间至少 60 天")
    params = req.params or StrategyParams()
    key = (
        req.day.isoformat() if req.day else _latest_day(),
        params.model_dump_json(),
        req.lookback_days,
    )
    hit = _CACHE.get(key)
    if hit is not None:
        return hit
    try:
        report = _service.run(req.day, params, req.lookback_days)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    if len(_CACHE) >= _CACHE_MAX:
        _CACHE.pop(next(iter(_CACHE)))
    _CACHE[key] = report
    return report


def _latest_day() -> str:
    days = market.available_trading_days()
    return days[-1] if days else ""
