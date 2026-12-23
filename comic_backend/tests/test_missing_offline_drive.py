"""磁盘 / 网络位置没连上时，里面的内容不能当成被删：不计数，「清理全部」跳过。"""
import os

import application.local_library_watch_service as watch
from application.local_library_watch_service import LocalLibraryWatchService


class _Comic:
    is_deleted = False
    storage_mode = "soft_ref"
    cover_path = ""

    def __init__(self, comic_id, path):
        self.id = comic_id
        self.title = comic_id
        self.import_source = path
        self.soft_ref_locator = path


def test_offline_drive_is_not_counted_or_cleaned(monkeypatch, tmp_path):
    import infrastructure.persistence.repositories as repositories

    gone = str(tmp_path / "gone")
    away = "\\\\offline-host\\share\\work"
    removed = []

    class _Repo:
        def get_all(self):
            return [item for item in (_Comic("GONE", gone), _Comic("AWAY", away), _Comic("HERE", str(tmp_path))) if item.id not in removed]

        def delete_many_by_ids(self, ids):
            removed.extend(ids)

    real_exists = os.path.exists
    monkeypatch.setattr(repositories, "ComicJsonRepository", _Repo)
    monkeypatch.setattr(watch.os.path, "exists", lambda path: False if str(path).startswith("\\\\offline-host") else real_exists(path))

    service = LocalLibraryWatchService()
    result = service.scan_missing("comic", use_cache=False)
    offline = {item["id"]: item["offline"] for item in result["items"]}
    # UNC 路径只有 Windows 才认得出「盘」
    if os.name == "nt":
        assert offline == {"GONE": False, "AWAY": True}
        assert (result["count"], result["offline_count"]) == (1, 1)

        # 空列表不是「全部」
        assert service.cleanup_missing("comic", [])["removed_ids"] == []
        assert service.cleanup_missing("comic")["removed_ids"] == ["GONE"]
        # 单独选中的照办
        assert service.cleanup_missing("comic", ["AWAY"])["removed_ids"] == ["AWAY"]
