"""记住分集视频看到第几集：本地库、预览库各记各的。"""
from application.video_app_service import VideoAppService
from domain.video.entity import Video


class _Repo:
    def __init__(self, *videos):
        self.videos = {video.id: video for video in videos}
        self.saves = 0

    def get_by_id(self, video_id):
        return self.videos.get(video_id)

    def save(self, video):
        self.saves += 1
        return True


def _service(local, preview):
    service = VideoAppService.__new__(VideoAppService)
    service._video_repo = local
    service._video_rec_repo = preview
    return service


def test_remembers_episode_per_library():
    local = _Repo(Video.from_dict({"id": "A", "title": "a", "total_units": 3}))
    preview = _Repo(Video.from_dict({"id": "A", "title": "a", "total_units": 0}))
    service = _service(local, preview)
    assert service.update_video_progress("A", 2).success
    assert local.videos["A"].current_unit == 2
    assert preview.videos["A"].current_unit == 1
    # 在线源的集数和 total_units 对不上也能记
    assert service.update_video_progress("A", 12, source="preview").success
    assert preview.videos["A"].current_unit == 12
    # 同一集不重复写
    assert service.update_video_progress("A", 2).success
    assert local.saves == 1


def test_rejects_bad_episode():
    local = _Repo(Video.from_dict({"id": "A", "title": "a", "total_units": 3}))
    service = _service(local, _Repo())
    for unit in (0, -1, "x", None):
        assert not service.update_video_progress("A", unit).success
    assert not service.update_video_progress("B", 1).success
    assert local.saves == 0
