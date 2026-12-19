"""数据接口：查询已拉取数据状态。拉取本身由 pull 命令负责，不在 API 里做。"""

from datetime import date

from fastapi import APIRouter

from data.service import DataService

router = APIRouter(prefix="/data", tags=["数据"])


@router.get("/status")
def data_status():
    """返回已拉取的年份和数据目录状态。"""
    service = DataService()
    return {"available_years": service.available_years()}


@router.get("/check")
def check_range(start: date, end: date):
    """检查某区间是否已有数据（回测前校验用）。"""
    service = DataService()
    has = service.has_data(start, end)
    return {"start": start, "end": end, "has_data": has}
