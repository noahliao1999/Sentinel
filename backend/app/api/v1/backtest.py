"""回测接口：提交参数与区间，返回完整回测报告。"""

from datetime import date

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel

from ...core.strategy.params import StrategyParams
from ...schemas.backtest import BacktestReport
from ...services.backtest_service import BacktestService

router = APIRouter(prefix="/backtest", tags=["回测"])


class BacktestRequest(BaseModel):
    start: date
    end: date
    params: StrategyParams | None = None  # 不传则用默认参数


@router.post("/run", response_model=BacktestReport)
def run_backtest(req: BacktestRequest):
    service = BacktestService()
    try:
        return service.run(req.start, req.end, req.params)
    except ValueError as exc:
        # 没数据等可预期错误 -> 400，明确告诉用户，不静默返回空
        raise HTTPException(status_code=400, detail=str(exc)) from exc
