from application.video_name_badges import auto_name_badges, normalize_version_badges, video_name_badges
from domain.video.entity import Video
from domain.video_recommendation.entity import VideoRecommendation


def _named(name):
    return {"local_source_filename": name}


def test_ltx_requires_ltx_marker_otherwise_plain_decensor():
    assert video_name_badges(_named("[AI去码&LTX] ABC-123 标题.mp4")) == ["LTX去码"]
    assert video_name_badges(_named("[AI去码] ABC-123.mp4")) == ["普通去码"]
    assert video_name_badges(_named("[去碼] ABC-123.mp4")) == ["普通去码"]
    assert video_name_badges(_named("[LTX] ABC-123.mp4")) == ["LTX去码"]


def test_uncensored_marker():
    assert video_name_badges(_named("[无码] ABC-123.mp4")) == ["无码"]
    assert video_name_badges(_named("【無碼】ABC-123.mkv")) == ["无码"]


def test_multiple_markers_in_fixed_order_without_duplicates():
    name = "[AI去码&LTX][无码][LTX] ABC-123.mp4"
    assert video_name_badges(_named(name)) == ["LTX去码", "无码"]


def test_only_bracket_markers_count():
    assert video_name_badges(_named("ABC-123 无码 LTX 去码.mp4")) == []
    assert video_name_badges(_named("[VR] ABC-123.mp4")) == []
    assert video_name_badges(_named("[无码流出版] ABC-123.mp4")) == []
    assert video_name_badges({}) == []


def test_falls_back_to_source_path():
    assert video_name_badges({"local_source_path": "D:\\videos\\[AI去码&LTX] ABC-123.mp4"}) == ["LTX去码"]


def test_manual_setting_overrides_file_name():
    item = {**_named("[AI去码&LTX] ABC-123.mp4"), "version_badges": ["无码", "普通去码", "乱写"]}
    assert video_name_badges(item) == ["普通去码", "无码"]
    assert auto_name_badges(item) == ["LTX去码"]
    # 手动设成空列表 = 不显示
    assert video_name_badges({**item, "version_badges": []}) == []
    # None = 自动
    assert video_name_badges({**item, "version_badges": None}) == ["LTX去码"]


def test_normalize_version_badges():
    assert normalize_version_badges(None) is None
    assert normalize_version_badges("无码, LTX去码") == ["LTX去码", "无码"]
    assert normalize_version_badges(["x"]) == []


def test_entities_round_trip_manual_badges():
    for cls in (Video, VideoRecommendation):
        manual = cls.from_dict({"id": "A", "version_badges": ["无码"]})
        assert manual.to_dict()["version_badges"] == ["无码"]
        auto = cls.from_dict({"id": "B"})
        assert auto.to_dict()["version_badges"] is None
    video = Video.from_dict({"id": "L", "local_source_filename": "[无码] X-1.mp4", "version_badges": ["LTX去码"]})
    assert video_name_badges(video) == ["LTX去码"]
