"""回测接口：同步运行 + 异步任务（带实时进度/日志）两种入口。

- POST /backtest/run   同步运行，直接返回报告（兼容脚本/简单调用）。
- POST /backtest/start 提交后台任务，返回 task_id；配合下面两个端点轮询。
- GET  /backtest/status/{id} 查询进度、日志、是否完成。
- GET  /backtest/report/{id} 取回报告（完成后）。

H5 用异步入口以便实时显示进度；Flutter 日后共用同一套。
"""

from datetime import date

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel

from ...core.strategy.params import StrategyParams
from ...schemas.backtest import BacktestReport, SensitivityResult
from ...services.backtest_service import BacktestService
from ...services.backtest_task_service import BacktestTaskService

router = APIRouter(prefix="/backtest", tags=["回测"])

_backtest_service = BacktestService()
_task_service = BacktestTaskService(_backtest_service)


class BacktestRequest(BaseModel):
    start: date
    end: date
    params: StrategyParams | None = None  # 不传则用默认参数


class SensitivityRequest(BacktestRequest):
    # 不传则用默认档位 [0, 0.05, 0.1, 0.2, 0.3, 0.5]（单位 %）
    slippages: list[float] | None = None


@router.post("/run", response_model=BacktestReport)
def run_backtest(req: BacktestRequest):
    try:
        # 每次新建，便于注入/替换数据源（与既有调用方式兼容）
        service = BacktestService()
        return service.run(req.start, req.end, req.params)
    except ValueError as exc:
        # 没数据等可预期错误 -> 400，明确告诉用户，不静默返回空
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.post("/sensitivity", response_model=SensitivityResult)
def backtest_sensitivity(req: SensitivityRequest):
    """滑点敏感性：同一区间与参数，多档滑点重跑撮合（同步，可能需数秒）。"""
    if req.slippages is not None:
        if not req.slippages or len(req.slippages) > 10:
            raise HTTPException(status_code=400, detail="滑点档位需为 1–10 个")
        if any(s < 0 or s > 5 for s in req.slippages):
            raise HTTPException(status_code=400, detail="滑点取值范围 0–5（%）")
    try:
        service = BacktestService()
        return service.sensitivity(req.start, req.end, req.params, req.slippages)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.post("/start")
def start_backtest(req: BacktestRequest):
    """提交后台回测任务，立即返回 task_id。"""
    task = _task_service.start(req.start, req.end, req.params)
    return {"task_id": task.id}


@router.get("/status/{task_id}")
def backtest_status(task_id: str):
    task = _task_service.get(task_id)
    if task is None:
        raise HTTPException(status_code=404, detail="任务不存在")
    return task.snapshot()


@router.get("/report/{task_id}", response_model=BacktestReport)
def backtest_report(task_id: str):
    task = _task_service.get(task_id)
    if task is None:
        raise HTTPException(status_code=404, detail="任务不存在")
    if task.status != "done" or task.report is None:
        raise HTTPException(status_code=409, detail="回测尚未完成")
    return task.report
