from application.composite_score import (
    NEUTRAL_SCORE,
    PRIOR_RATING,
    adjusted_source_rating,
    build_composite_score,
    sql_composite_score,
)
from application.content_sorting import sort_content_items
import application.video_app_service as video_app_module
from application.video_app_service import VideoAppService
from application.watch_time_buffer import WatchTimeBuffer
from domain.video.entity import Video


def _score(media_type="video", **fields):
    composite = build_composite_score(fields, media_type)
    return composite["score"] if composite else None


def test_nothing_to_go_on_gives_none():
    assert _score() is None
    assert _score(source_rating=0, view_count=0, watch_seconds=0) is None
    # 只点开过一次、或随手翻了一页，看不出喜不喜欢
    assert _score(view_count=1) is None
    assert _score("comic", view_count=1, current_page=2, total_page=200) is None


def test_source_ratings_are_spread_out():
    """4.4 和 4.7 在原始分里只差 0.3，换算后要差出 1 分以上。"""
    low = _score(source_rating=4.4, source_rating_count=20000)
    high = _score(source_rating=4.7, source_rating_count=20000)
    assert high - low > 1
    assert _score("comic", source_rating=4.9) - _score("comic", source_rating=4.6) > 1


def test_few_votes_are_pulled_toward_prior():
    few = adjusted_source_rating(5.0, 3)
    many = adjusted_source_rating(4.6, 20000)
    assert PRIOR_RATING < few < many
    assert adjusted_source_rating(4.9, None) == 4.9


def test_single_open_does_not_count_but_watching_does():
    base = dict(source_rating=4.5, source_rating_count=1000)
    assert _score(**base, view_count=1) == _score(**base)
    reopened = _score(**base, view_count=5)
    watched = _score(**base, view_count=5, watch_seconds=3 * 3600)
    assert _score(**base) < reopened < watched <= 5.0
    assert _score(watch_seconds=3 * 3600) > NEUTRAL_SCORE


def test_short_video_is_judged_by_its_own_length():
    watched = dict(watch_seconds=300, view_count=1)
    assert _score(**watched, media_duration=300) > _score(**watched, media_duration=7200)
    # 长视频和不知道时长的一样，按固定刻度
    assert _score(**watched, media_duration=7200) == _score(**watched)


def test_finishing_a_comic_counts_more_than_starting_it():
    base = dict(source_rating=4.6, total_page=100)
    unread = _score("comic", **base, current_page=1)
    started = _score("comic", **base, current_page=20)
    finished = _score("comic", **base, current_page=100)
    assert unread < started < finished


def test_my_score_dominates():
    for media_type, source in (
        ("comic", dict(source_rating=4.9, source_rating_count=None)),
        ("video", dict(source_rating=4.7, source_rating_count=20000)),
    ):
        assert _score(media_type, **source, score=1) < 2
        assert _score(media_type, source_rating=3.5, source_rating_count=500, score=5) > 4.3
        # 打分每差 1 分，综合分差 0.85
        gap = _score(media_type, **source, score=4) - _score(media_type, **source, score=3)
        assert abs(gap - 0.85) < 0.011


def test_my_score_alone_is_used_as_is():
    assert _score(score=3.5) == 3.5
    assert _score("comic", score=2) == 2
    assert _score(score=5, source_rating=5, source_rating_count=10**6, watch_seconds=10**6) <= 5


def test_works_with_entity():
    video = Video.from_dict({"id": "X", "source_rating": 4.0, "source_rating_count": 50, "view_count": 2, "score": 4})
    composite = build_composite_score(video)
    assert composite["view_count"] == 2
    assert composite["my_score"] == 4


def test_sort_by_composite_keeps_unscored_last_both_ways():
    items = [
        {"id": "none", "title": "c"},
        {"id": "low", "title": "b", "score": 1.0},
        {"id": "high", "title": "a", "score": 5.0},
    ]
    assert [i["id"] for i in sort_content_items(items, "composite", "desc")] == ["high", "low", "none"]
    assert [i["id"] for i in sort_content_items(items, "composite", "asc")] == ["low", "high", "none"]


def test_sql_function_tolerates_bad_payload():
    assert sql_composite_score("video", '{"score": 4}') == 4
    assert sql_composite_score("video", "{broken") is None
    assert sql_composite_score("video", "[]") is None
    assert sql_composite_score("video", None) is None


class _Repo:
    """和真的仓库一样：取出来的是副本，只有 update_many_by_ids 会改到库里。"""

    def __init__(self, *videos):
        self.videos = {video.id: video for video in videos}
        self.writes = 0
        self.broken = False

    def get_by_id(self, video_id):
        video = self.videos.get(video_id)
        return Video.from_dict(video.to_dict()) if video else None

    def update_many_by_ids(self, ids, mutator):
        if self.broken:
            return 0
        found = [self.videos[i] for i in ids if i in self.videos]
        for video in found:
            mutator(video)
        self.writes += bool(found)
        return len(found)


class _WatchStorage:
    def __init__(self):
        self.document = {"pending": {}}

    def read_document(self):
        return self.document

    def atomic_update_document(self, update):
        self.document = update(self.document)
        return True


def _watch_service(local, preview=None):
    service = VideoAppService.__new__(VideoAppService)
    buffer = WatchTimeBuffer(_WatchStorage())
    service._watch_buffer = lambda: buffer
    service._get_repo_by_source = lambda source: preview if source == "preview" else local
    service._schedule_watch_merge = lambda: None
    return service, buffer


def test_record_activity_counts_opens_and_clamps_watch_seconds():
    repo = _Repo(Video.from_dict({"id": "V1"}))
    service, buffer = _watch_service(repo)

    assert service.record_video_activity("V1", opened=True).data["view_count"] == 1
    assert service.record_video_activity("V1", watch_seconds=99999).success
    result = service.record_video_activity("V1", watch_seconds="30")
    assert service.record_video_activity("V1").data == {"changed": False}
    assert not service.record_video_activity("missing", opened=True).success
    assert not service.record_video_activity("missing", watch_seconds=20).success

    expected = VideoAppService.MAX_WATCH_SECONDS_PER_REPORT + 30
    # 还没并进库里，但返回的已经算上了
    assert result.data["watch_seconds"] == expected
    assert buffer.pending() == {"local:V1": expected}
    assert repo.writes == 1 and repo.videos["V1"].watch_seconds == 0

    service._merge_watch_time()
    assert repo.writes == 2 and repo.videos["V1"].watch_seconds == expected
    assert repo.videos["V1"].view_count == 1 and repo.videos["V1"].last_view_time
    assert buffer.pending() == {}
    service._merge_watch_time()
    assert repo.writes == 2


def test_opening_another_video_merges_everything_in_one_write():
    local = _Repo(Video.from_dict({"id": "V1", "watch_seconds": 5}), Video.from_dict({"id": "V2"}))
    preview = _Repo(Video.from_dict({"id": "P1"}))
    service, buffer = _watch_service(local, preview)
    service.record_video_activity("V1", watch_seconds=20)
    service.record_video_activity("P1", source="preview", watch_seconds=40)

    assert service.record_video_activity("V2", opened=True).success
    assert local.writes == 1 and preview.writes == 1
    assert local.videos["V1"].watch_seconds == 25 and local.videos["V1"].view_count == 0
    assert local.videos["V2"].view_count == 1 and local.videos["V2"].watch_seconds == 0
    assert preview.videos["P1"].watch_seconds == 40
    assert buffer.pending() == {}


def test_watch_time_survives_a_failed_write_and_forgets_deleted_videos():
    repo = _Repo(Video.from_dict({"id": "V1"}), Video.from_dict({"id": "V2"}))
    service, buffer = _watch_service(repo)
    service.record_video_activity("V1", watch_seconds=20)
    service.record_video_activity("V2", watch_seconds=20)
    repo.broken = True
    service._merge_watch_time()
    assert not service.record_video_activity("V1", opened=True).success
    assert buffer.pending() == {"local:V1": 20, "local:V2": 20}

    repo.broken = False
    del repo.videos["V2"]
    service._merge_watch_time()
    assert repo.videos["V1"].watch_seconds == 20
    assert buffer.pending() == {}


def test_watch_merge_waits_while_reports_keep_coming(monkeypatch):
    class FakeTimer:
        made = []

        def __init__(self, delay, target, args=()):
            self.delay, self.target, self.args, self.cancelled = delay, target, args, False
            FakeTimer.made.append(self)

        def start(self):
            pass

        def cancel(self):
            self.cancelled = True

    now = [0.0]
    monkeypatch.setattr(video_app_module.threading, "Timer", FakeTimer)
    monkeypatch.setattr(video_app_module.time, "monotonic", lambda: now[0])
    monkeypatch.setattr(VideoAppService, "_watch_timers", {})
    repo = _Repo(Video.from_dict({"id": "V1"}))
    service, _buffer = _watch_service(repo)
    del service._schedule_watch_merge
    for _ in range(30):
        service.record_video_activity("V1", watch_seconds=20)
        now[0] += 20
    made = FakeTimer.made
    assert all(timer.cancelled for timer in made[:-1]) and not made[-1].cancelled
    assert made[0].delay == VideoAppService.WATCH_MERGE_IDLE_SECONDS
    # 一直在看也不会超过上限
    assert made[-1].delay == VideoAppService.WATCH_MERGE_MAX_SECONDS - 29 * 20
    assert repo.writes == 0
    made[-1].target(*made[-1].args)
    assert repo.writes == 1 and repo.videos["V1"].watch_seconds == 600
    assert VideoAppService._watch_timers == {}
