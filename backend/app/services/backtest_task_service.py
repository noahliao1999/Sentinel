"""BacktestTaskService：在后台线程执行回测，保存进度与滚动日志供 API 轮询。

用户要能实时看到"是不是真的在算、算到哪了"，所以除进度外还记录逐步日志。
回测本身无副作用，任务只保留最近有限条日志，避免长时间运行内存膨胀。
"""

import threading
import time
import traceback
import uuid
from dataclasses import dataclass, field
from datetime import date
from typing import Any

from .backtest_service import BacktestService


@dataclass
class BacktestTask:
    id: str
    status: str = "pending"      # pending / running / done / error
    done: int = 0
    total: int = 0
    message: str = ""
    error: str | None = None
    logs: list[str] = field(default_factory=list)
    report: dict[str, Any] | None = None
    _lock: threading.Lock = field(default_factory=threading.Lock, repr=False)

    def log(self, text: str) -> None:
        """线程安全地追加一条带时间戳的日志（保留最近 500 条）。"""
        stamped = f"[{time.strftime('%H:%M:%S')}] {text}"
        with self._lock:
            self.logs.append(stamped)
            if len(self.logs) > 500:
                del self.logs[:-500]

    def snapshot(self) -> dict[str, Any]:
        with self._lock:
            return {
                "task_id": self.id, "status": self.status,
                "done": self.done, "total": self.total,
                "message": self.message, "error": self.error,
                "logs": list(self.logs),
                "has_report": self.report is not None,
            }


class BacktestTaskService:
    """管理回测任务：启动后台线程、查询进度与日志、取回报告。"""

    def __init__(self, service: BacktestService | None = None):
        self._service = service or BacktestService()
        self._tasks: dict[str, BacktestTask] = {}
        self._lock = threading.Lock()

    def start(self, start: date, end: date, params=None) -> BacktestTask:
        task = BacktestTask(id=uuid.uuid4().hex[:12])
        with self._lock:
            self._tasks[task.id] = task

        def worker():
            try:
                task.status = "running"
                task.log(f"开始回测：{start} 至 {end}")
                task.message = "正在准备数据…"
                task.log("正在加载历史数据…")

                def on_progress(done: int, total: int, message: str):
                    task.done = done
                    task.total = total
                    task.message = message
                    task.log(message)

                report = self._service.run(
                    start, end, params, on_progress=on_progress, on_log=task.log,
                )
                task.report = report.model_dump(mode="json")
                task.status = "done"
                task.done = task.total or 1
                task.message = "回测完成"
                task.log(
                    f"回测完成：最终权益 {report.metrics.final_equity:,.0f} 元"
                    f"（{report.metrics.total_return_pct:+.2f}%），"
                    f"共 {len(report.trades)} 笔交易，胜率 {report.metrics.win_rate_pct:.1f}%"
                )
            except Exception as exc:
                task.status = "error"
                task.error = str(exc)
                task.message = "回测失败：" + str(exc)
                task.log(task.message)
                task.log(traceback.format_exc(limit=3))

        threading.Thread(target=worker, daemon=True).start()
        return task

    def get(self, task_id: str) -> BacktestTask | None:
        with self._lock:
            return self._tasks.get(task_id)
