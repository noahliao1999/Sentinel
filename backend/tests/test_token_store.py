import os
import stat

import pytest

from backend.app.services import token_store


def test_save_load_clear(tmp_path, monkeypatch):
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))

    assert token_store.load_token() == ""
    token_store.save_token("  my_token_123 \n")
    assert token_store.load_token() == "my_token_123"

    path = tmp_path / "token.txt"
    assert path.exists()
    mode = stat.S_IMODE(path.stat().st_mode)
    assert mode == 0o600, f"权限应仅本人可读写，实际 {oct(mode)}"

    token_store.clear_token()
    assert token_store.load_token() == ""


def test_save_empty_rejected(tmp_path, monkeypatch):
    monkeypatch.setenv("SENTINEL_DATA_DIR", str(tmp_path))
    with pytest.raises(ValueError):
        token_store.save_token("   ")
    assert not (tmp_path / "token.txt").exists()
