from __future__ import annotations

import sys
from pathlib import Path

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from application.comic_app_service import ComicAppService  # noqa: E402
from application.database_organize_service import DatabaseOrganizeService  # noqa: E402
from application.tag_app_service import TagAppService  # noqa: E402
from domain.comic import Comic  # noqa: E402
from infrastructure.persistence.json_storage import JsonStorage  # noqa: E402
import infrastructure.persistence.json_storage as json_storage_module  # noqa: E402
from infrastructure.persistence.repositories.comic_repository_impl import ComicJsonRepository  # noqa: E402
from infrastructure.persistence.repositories.recommendation_repository_impl import RecommendationJsonRepository  # noqa: E402
from infrastructure.persistence.repositories.tag_repository_impl import TagJsonRepository  # noqa: E402


def _setup(tmp_path, monkeypatch):
    JsonStorage._instances.clear()
    JsonStorage._locks.clear()
    monkeypatch.setattr(json_storage_module, "get_meta_dir", lambda: str(tmp_path))
    monkeypatch.setattr(
        JsonStorage,
        "_sync_catalog_index_payload",
        staticmethod(lambda *args, **kwargs: None),
    )

    comic_storage = JsonStorage("comics_database.json")
    comic_storage.write(
        {
            "comics": [
                Comic(id="LOCAL1", title="a", creator="[クレスタ (呉マサヒロ)]", tag_ids=["tag_001", "tag_003"]).to_dict(),
                Comic(id="LOCAL2", title="b", creator="[北極ホタル]", tag_ids=["tag_002"]).to_dict(),
                Comic(id="LOCAL3", title="c", creator="Clean Name", tag_ids=["tag_004"]).to_dict(),
                {**Comic(id="LOCAL4", title="d", creator="[鴨川屋 (鴨川たぬき)]").to_dict(), "author_alias": "手填别名"},
            ],
            "total_comics": 4,
        }
    )
    tag_storage = JsonStorage("tags_database.json")
    tag_storage.write(
        {
            "tags": [
                {"id": "tag_001", "name": "1. 同人志", "content_type": "comic"},
                {"id": "tag_002", "name": "2. 同人CG", "content_type": "comic"},
                {"id": "tag_003", "name": "3. 同人CG", "content_type": "comic"},
                {"id": "tag_004", "name": "人妻", "content_type": "comic"},
                {"id": "tag_005", "name": "1. 视频分类", "content_type": "video"},
            ],
            "total_tags": 5,
        }
    )
    JsonStorage("recommendations_database.json").write(
        {"recommendations": [], "total_recommendations": 0}
    )

    comic_repo = ComicJsonRepository(storage=comic_storage)
    tag_repo = TagJsonRepository(storage=tag_storage)
    rec_repo = RecommendationJsonRepository(storage=JsonStorage("recommendations_database.json"))
    service = ComicAppService(comic_repo=comic_repo, tag_repo=tag_repo)
    tag_service = TagAppService(tag_repo=tag_repo, comic_repo=comic_repo, recommendation_repo=rec_repo)
    return service, tag_service, comic_repo, tag_repo


def test_normalize_names_splits_authors_and_cleans_numbered_tags(tmp_path, monkeypatch):
    service, tag_service, comic_repo, tag_repo = _setup(tmp_path, monkeypatch)

    result = service.organize_normalize_names(tag_service=tag_service)

    assert result.success is True
    comics = {comic.id: comic for comic in comic_repo.get_all()}
    assert (comics["LOCAL1"].author, comics["LOCAL1"].author_alias) == ("クレスタ", "呉マサヒロ")
    assert (comics["LOCAL2"].author, comics["LOCAL2"].author_alias) == ("北極ホタル", "")
    assert comics["LOCAL3"].author == "Clean Name"
    # 已经手填过的别名不覆盖
    assert (comics["LOCAL4"].author, comics["LOCAL4"].author_alias) == ("鴨川屋", "手填别名")

    tags = {tag.id: tag for tag in tag_repo.get_all()}
    assert tags["tag_001"].name == "同人志"
    # 「2. 同人CG」改名后「3. 同人CG」与它同名，合并过去
    assert tags["tag_002"].name == "同人CG"
    assert "tag_003" not in tags
    assert set(comic_repo.get_by_id("LOCAL1").tag_ids) == {"tag_001", "tag_002"}
    # 视频标签不动
    assert tags["tag_005"].name == "1. 视频分类"

    assert result.data["authors_updated"] == 3
    assert result.data["aliases_added"] == 1
    assert result.data["tags_renamed"] == 2
    assert result.data["tags_merged"] == 1

    # 再跑一次什么都不变
    again = service.organize_normalize_names(tag_service=tag_service)
    assert again.data["authors_updated"] == 0
    assert again.data["tags_renamed"] == 0 and again.data["tags_merged"] == 0


def test_organize_options_include_normalize_names():
    service = DatabaseOrganizeService.__new__(DatabaseOrganizeService)
    options = service.get_options("comic").data["options"]
    assert any(option["action"] == "normalize_names" for option in options)
