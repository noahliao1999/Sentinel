"""断点续传清单：记录哪些交易日已经拉取完成。

清单是 JSON 文件，存在数据目录里（项目外）。重启拉取命令时读它，
跳过已完成的交易日，避免重复请求、也防止限频。
"""

import json
from datetime import date

from data.paths import manifest_path


class PullManifest:
    """已拉取交易日的记录。"""

    def __init__(self):
        self._path = manifest_path()
        self._days: set[str] = set()
        self._load()

    def _load(self) -> None:
        if not self._path.exists():
            return
        try:
            payload = json.loads(self._path.read_text(encoding="utf-8"))
            self._days = set(payload.get("completed_days", []))
        except (json.JSONDecodeError, OSError):
            # 清单损坏时按空处理，重新拉取是安全的（写入会覆盖）
            self._days = set()

    def contains(self, day: date) -> bool:
        return day.isoformat() in self._days

    def mark(self, day: date) -> None:
        self._days.add(day.isoformat())

    def save(self) -> None:
        self._path.write_text(
            json.dumps({"completed_days": sorted(self._days)}, ensure_ascii=False, indent=2),
            encoding="utf-8",
        )

    def __len__(self) -> int:
        return len(self._days)
