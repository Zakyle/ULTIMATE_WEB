import pytest

from domain.base.entity import normalize_cover_crop
from domain.comic.entity import Comic
from domain.video.entity import Video


@pytest.mark.parametrize(
    "value, expected",
    [
        ({"x": 0.1, "y": 0.2, "w": 0.5, "h": 0.4}, {"x": 0.1, "y": 0.2, "w": 0.5, "h": 0.4}),
        # 超出图片范围时收回到图内
        ({"x": 0.8, "y": -0.3, "w": 0.5, "h": 0.4}, {"x": 0.5, "y": 0.0, "w": 0.5, "h": 0.4}),
        ({"x": "0.25", "y": "0", "w": "0.5", "h": "1"}, {"x": 0.25, "y": 0.0, "w": 0.5, "h": 1.0}),
        # 整张图 = 默认显示，不保存
        ({"x": 0, "y": 0, "w": 1, "h": 1}, None),
        ({"x": "a", "y": 0, "w": 1, "h": 1}, None),
        ({"x": 0, "y": 0, "w": float("nan"), "h": 1}, None),
        (None, None),
        ("0,0,1,1", None),
    ],
)
def test_normalize_cover_crop(value, expected):
    assert normalize_cover_crop(value) == expected


def test_comic_update_meta_sets_and_clears_cover_crop():
    comic = Comic.from_dict({"id": "C1", "title": "t", "display": {"cover": {"aspect_ratio": "2 / 3"}}})
    comic.update_meta({"cover_crop": {"x": 0.1, "y": 0.1, "w": 0.6, "h": 0.6}})
    data = comic.to_dict()
    assert data["display"]["cover_crop"] == {"x": 0.1, "y": 0.1, "w": 0.6, "h": 0.6}
    assert data["display"]["cover"] == {"aspect_ratio": "2 / 3"}  # 其他显示信息保留

    restored = Comic.from_dict(data)
    restored.update_meta({"cover_crop": None})
    assert "cover_crop" not in restored.to_dict()["display"]
    assert restored.to_dict()["display"]["cover"] == {"aspect_ratio": "2 / 3"}


def test_video_set_cover_crop_round_trip():
    video = Video.from_dict({"id": "V1", "title": "t"})
    video.set_cover_crop({"x": 0.5, "y": 0, "w": 0.5, "h": 1})
    assert Video.from_dict(video.to_dict()).display["cover_crop"] == {"x": 0.5, "y": 0.0, "w": 0.5, "h": 1.0}
