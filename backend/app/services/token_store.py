"""Tushare Token 的本机持久化。

Token 存在数据目录下的 token.txt（默认 ~/vigil-data/token.txt），权限 600。
放在项目外，既不进 git，也不依赖浏览器/端口——换浏览器或换端口仍能读到。
"""

import os
from pathlib import Path

from data.paths import data_dir

TOKEN_FILE = "token.txt"


def token_path() -> Path:
    return data_dir() / TOKEN_FILE


def load_token() -> str:
    """读取已保存的 Token，没有则返回空串。"""
    path = token_path()
    if not path.exists():
        return ""
    try:
        return path.read_text(encoding="utf-8").strip()
    except OSError:
        return ""


def save_token(token: str) -> None:
    """保存 Token，文件权限设为仅当前用户可读写（600）。"""
    value = (token or "").strip()
    if not value:
        raise ValueError("Token 不能为空")

    path = token_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    # 用原子写，避免中途断电留下半个 token
    tmp = path.with_suffix(".tmp")
    fd = os.open(str(tmp), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(value + "\n")
    except Exception:
        if tmp.exists():
            tmp.unlink()
        raise
    os.chmod(str(tmp), 0o600)
    os.replace(str(tmp), str(path))
    os.chmod(str(path), 0o600)


def clear_token() -> None:
    """删除已保存的 Token。"""
    path = token_path()
    if path.exists():
        path.unlink()
