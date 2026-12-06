from domain.video.entity import (
    Video,
    apply_source_rating_from_detail,
    video_source_rating_from_detail,
)
from domain.video_recommendation.entity import VideoRecommendation


def test_rating_from_detail_reads_rating_and_count():
    assert video_source_rating_from_detail({"rating": 4.43, "rating_count": "1234"}) == (4.43, 1234)


def test_rating_from_detail_ignores_missing_or_out_of_range():
    assert video_source_rating_from_detail(None) == (0.0, 0)
    assert video_source_rating_from_detail({"rating": 0, "rating_count": 99}) == (0.0, 0)
    assert video_source_rating_from_detail({"rating": 8.8}) == (0.0, 0)
    assert video_source_rating_from_detail({"rating": "bad"}) == (0.0, 0)


def test_apply_rating_updates_entity_only_when_changed():
    video = Video.from_dict({"id": "JAVDBabc", "code": "ABC-123"})
    assert apply_source_rating_from_detail(video, {"rating": 4.1, "rating_count": 50}) is True
    assert (video.source_rating, video.source_rating_count) == (4.1, 50)
    assert apply_source_rating_from_detail(video, {"rating": 4.1, "rating_count": 50}) is False
    # 远端这次没给评分时保留原值
    assert apply_source_rating_from_detail(video, {"rating": 0}) is False
    assert video.source_rating == 4.1


def test_entities_round_trip_rating_fields():
    for cls in (Video, VideoRecommendation):
        item = cls.from_dict({"id": "X", "source_rating": "3.75", "source_rating_count": 12})
        data = item.to_dict()
        assert data["source_rating"] == 3.75
        assert data["source_rating_count"] == 12
        assert cls.from_dict({"id": "Y"}).to_dict()["source_rating"] == 0.0
