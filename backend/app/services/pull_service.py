"""PullService：在后台线程执行数据拉取，并保存进度供 API 轮询。

安全约定：token 只在请求内传入、用于拉取，不写文件、不进日志、不进 git。
"""

import threading
import uuid
from dataclasses import dataclass, field
from datetime import date
from typing import Any

from data.pull import resolve_range
from data.sources.tushare import TushareSource
from data.storage.manifest import PullManifest
from data.storage.parquet_store import DailyStore


@dataclass
class PullTask:
    id: str
    status: str = "pending"      # pending / running / done / error
    done: int = 0
    total: int = 0
    count: int = 0               # 已拉取记录条数
    message: str = ""
    error: str | None = None


class PullService:
    """管理拉取任务：启动后台线程、查询进度。token 不存进任务对象。"""

    def __init__(self):
        self._tasks: dict[str, PullTask] = {}
        self._lock = threading.Lock()

    def start(self, token: str, years: int | None = None,
              start: str | None = None, end: str | None = None) -> PullTask:
        task = PullTask(id=uuid.uuid4().hex[:12], status="pending")
        with self._lock:
            self._tasks[task.id] = task

        def worker():
            try:
                begin, finish = resolve_range(years, start, end)
                task.status = "running"
                task.message = f"正在拉取 {begin} ~ {finish}"
                source = TushareSource(token)
                manifest = PullManifest()
                store = DailyStore()
                days = source.trading_days(begin, finish)
                pending = [d for d in days if not manifest.contains(d)]
                task.total = len(pending)
                task.message = f"共 {len(pending)} 个交易日待拉取"

                for idx, day in enumerate(pending, start=1):
                    bars = source.daily_by_date(day)
                    store.append(bars)
                    manifest.mark(day)
                    manifest.save()
                    task.done = idx
                    task.count += len(bars)

                task.status = "done"
                task.message = f"完成，新增 {task.done} 个交易日、{task.count} 条记录"
            except Exception as exc:  # 明确报错，不静默吞掉
                task.status = "error"
                task.error = str(exc)
                task.message = "拉取失败：" + str(exc)

        threading.Thread(target=worker, daemon=True).start()
        return task

    def get(self, task_id: str) -> PullTask | None:
        with self._lock:
            return self._tasks.get(task_id)

    def to_dict(self, task: PullTask) -> dict[str, Any]:
        return {
            "task_id": task.id, "status": task.status,
            "done": task.done, "total": task.total, "count": task.count,
            "message": task.message, "error": task.error,
        }
