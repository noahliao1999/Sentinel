"""出手胜率接口：看今天符合策略的票，历史上同类信号赢面多大。

- POST /analysis/signal-odds  直接计算并返回报告（数据量可控，同步即可）。
- GET  /analysis/signal-odds/days  返回可选的目标交易日列表。

H5 用同步入口即可；Flutter 日后共用同一套接口。
"""

from datetime import date

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel

from ...core.strategy.params import StrategyParams
from ...schemas.signal_odds import SignalOddsReport
from ...services.signal_odds_service import SignalOddsService

router = APIRouter(prefix="/analysis", tags=["出手胜率"])

_service = SignalOddsService()


class SignalOddsRequest(BaseModel):
    day: date | None = None            # 目标日；不传用数据最新交易日
    params: StrategyParams | None = None
    lookback_days: int = 1095


@router.post("/signal-odds", response_model=SignalOddsReport)
def signal_odds(req: SignalOddsRequest):
    """目标日候选股 + 每只票历史同类信号的胜率/盈亏比/样本数。"""
    if req.lookback_days < 30:
        raise HTTPException(status_code=400, detail="回溯区间至少 30 天")
    try:
        return _service.run(req.day, req.params, req.lookback_days)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.get("/signal-odds/days")
def signal_odds_days():
    """返回本地已有交易日列表，供前端选目标日。"""
    from ...core.analysis import market
    days = market.available_trading_days()
    return {"days": days, "latest": days[-1] if days else None}
