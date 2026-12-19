"""数据接口：网页触发拉取 + 查询已拉取数据状态。"""

from datetime import date

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel

from data.service import DataService
from ...services.pull_service import PullService

router = APIRouter(prefix="/data", tags=["数据"])

# 单例：任务状态存内存，token 不落盘
_pull_service = PullService()


class PullRequest(BaseModel):
    token: str
    years: int | None = None           # 1/3/5/10
    start: str | None = None           # YYYY-MM-DD，与 end 一起用
    end: str | None = None


@router.get("/status")
def data_status():
    """返回已有数据的概况：逐年明细 + 总体区间/交易日数/股票数/大小。"""
    service = DataService()
    summary = service.summary()
    return {"available_years": summary["years"], "summary": summary}


@router.get("/check")
def check_range(start: date, end: date):
    """检查某区间是否已有数据（回测前校验用）。"""
    service = DataService()
    has = service.has_data(start, end)
    return {"start": start, "end": end, "has_data": has}


@router.post("/pull")
def start_pull(req: PullRequest):
    """启动后台拉取任务，立即返回 task_id；token 只用于本次拉取，不保存。"""
    if not req.token or not req.token.strip():
        raise HTTPException(status_code=400, detail="请填写 Tushare Token")
    if req.years is None and not (req.start and req.end):
        raise HTTPException(status_code=400, detail="请选择年限或指定起止日期")
    task = _pull_service.start(req.token.strip(), req.years, req.start, req.end)
    return {"task_id": task.id, "status": task.status}


@router.get("/pull/{task_id}")
def pull_status(task_id: str):
    """轮询拉取进度。"""
    task = _pull_service.get(task_id)
    if task is None:
        raise HTTPException(status_code=404, detail="任务不存在")
    return _pull_service.to_dict(task)
