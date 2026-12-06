import pytest

from application.composite_score import (
    NEUTRAL_RATING,
    PRIOR_RATING,
    adjusted_source_rating,
    build_composite_score,
)
from application.video_app_service import VideoAppService
from domain.video.entity import Video


def test_no_rating_and_no_activity_gives_none():
    assert build_composite_score({}) is None
    assert build_composite_score({"source_rating": 0, "view_count": 0, "watch_seconds": 0}) is None


def test_unwatched_score_equals_bayesian_adjusted_rating():
    result = build_composite_score({"source_rating": 4.6, "source_rating_count": 20000})
    assert result["score"] == pytest.approx(4.6, abs=0.01)
    assert result["engagement"] == 0


def test_few_votes_are_pulled_toward_prior():
    few = adjusted_source_rating(5.0, 3)
    many = adjusted_source_rating(4.6, 20000)
    assert PRIOR_RATING < few < many


def test_clicks_and_watch_time_raise_score_but_cap_at_five():
    base = build_composite_score({"source_rating": 3.8, "source_rating_count": 100})["score"]
    clicked = build_composite_score({"source_rating": 3.8, "source_rating_count": 100, "view_count": 5})["score"]
    watched = build_composite_score(
        {"source_rating": 3.8, "source_rating_count": 100, "view_count": 5, "watch_seconds": 3 * 3600}
    )["score"]
    assert base < clicked < watched <= 5.0


def test_watch_time_weighs_more_than_clicks():
    clicks_only = build_composite_score({"view_count": 10})["score"]
    watch_only = build_composite_score({"watch_seconds": 10 * 60 * 60})["score"]
    assert watch_only > clicks_only > NEUTRAL_RATING


def test_works_with_entity():
    video = Video.from_dict({"id": "X", "source_rating": 4.0, "source_rating_count": 50, "view_count": 2})
    assert build_composite_score(video)["view_count"] == 2


class _Repo:
    def __init__(self, video):
        self.video = video
        self.saved = 0

    def get_by_id(self, video_id):
        return self.video if video_id == self.video.id else None

    def save(self, video):
        self.saved += 1
        return True


def test_record_activity_counts_opens_and_clamps_watch_seconds():
    video = Video.from_dict({"id": "V1"})
    repo = _Repo(video)
    service = VideoAppService.__new__(VideoAppService)
    service._get_repo_by_source = lambda source: repo

    assert service.record_video_activity("V1", opened=True).success
    assert service.record_video_activity("V1", watch_seconds=99999).success
    assert service.record_video_activity("V1", watch_seconds="30").success
    assert service.record_video_activity("V1").data == {"changed": False}
    assert not service.record_video_activity("missing", opened=True).success

    assert video.view_count == 1
    assert video.last_view_time
    assert video.watch_seconds == VideoAppService.MAX_WATCH_SECONDS_PER_REPORT + 30
    assert repo.saved == 3
