"""作品文件夹里的压缩包：能读出来、页数一致、读不了的说明原因。"""

import base64
import shutil
import tempfile
import zipfile
from pathlib import Path

import py7zr

from application import local_comic_import_service as import_module
from application import softref_comic_reader as reader_module
from application.comic_import_layers import build_default_comic_layers
from application.local_library_watch_service import LocalLibraryWatchService

PNG = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/w8AAgMBgN6QHdwAAAAASUVORK5CYII="
)


class _Env:
    """临时目录 + 单独的密码文件，不碰真实数据"""

    def __enter__(self):
        self.root = Path(tempfile.mkdtemp(prefix="comic_archives_")).resolve()
        self.source = self.root / "lib"
        self.source.mkdir()
        self._saved = (import_module._softref_passwords_file, reader_module._softref_passwords_file)
        for module in (import_module, reader_module):
            module._softref_passwords_file = lambda: self.root / "passwords.json"
        self.importer = object.__new__(import_module.LocalComicImportService)
        self.reader = reader_module.SoftRefComicReader()
        self.reader._get_raw_comic_record = lambda locator: {
            "id": locator,
            "storage_mode": "soft_ref",
            "soft_ref_locator": locator,
            "import_source": locator,
        }
        return self

    def __exit__(self, *_exc):
        import_module._softref_passwords_file, reader_module._softref_passwords_file = self._saved
        shutil.rmtree(self.root, ignore_errors=True)

    def image(self, rel):
        path = self.source / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(PNG)

    def zip(self, rel, names, extra=None):
        path = self.source / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(path, "w") as archive:
            for name in names:
                archive.writestr(name, PNG)
            for name, data in (extra or {}).items():
                archive.writestr(name, data)
        return path

    def sevenzip(self, rel, names, password=None, hide_names=False):
        path = self.source / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        with py7zr.SevenZipFile(path, "w", password=password) as archive:
            if hide_names:
                archive.set_encrypted_header(True)
            for name in names:
                archive.writestr(PNG, name)
        return path

    def scan(self, password=None):
        tree, node_map, _warnings = self.importer._build_softref_tree(self.source, archive_password=password)
        roles, tags = build_default_comic_layers(tree)
        items = self.importer._build_export_payload_from_tree(tree, node_map, roles, tags)
        return tree, {item["作品名称"]: item for item in items}

    def skipped(self, tree, works):
        issues = LocalLibraryWatchService._skipped_archives(str(self.source), tree, list(works.values()))
        return {Path(issue["path"]).name: issue["reason"] for issue in issues}

    def assert_readable(self, item):
        """页数和阅读器一致，并且每一页都真能读出来"""
        locator = item["作品文件地址"]
        assert self.reader.get_page_count(locator) == item["图片数量"]
        for page in range(1, item["图片数量"] + 1):
            assert self.reader.get_image_stream(locator, page)[0].read() == PNG


def test_archives_inside_a_work_folder_become_chapters():
    with _Env() as env:
        env.zip("[作者A]/作品X/第1话.zip", ["1.png", "2.png"])
        env.zip("[作者A]/作品X/第2话.cbz", ["第2话/1.png"])
        env.sevenzip("[作者A]/作品X/第10话.7z", ["1.png"])
        env.image("[作者A]/作品X/第3话/1.png")
        tree, works = env.scan()
        assert works["作品X"]["图片数量"] == 5
        env.assert_readable(works["作品X"])
        chapters = env.reader.get_chapter_outline(works["作品X"]["作品文件地址"])
        assert [(c["title"], c["page_count"]) for c in chapters] == [("第1话", 2), ("第2话", 1), ("第3话", 1), ("第10话", 1)]
        assert env.skipped(tree, works) == {}


def test_archive_with_the_same_name_as_a_folder_stays_separate():
    with _Env() as env:
        env.image("[作者A]/作品X/第1话/1.png")
        env.zip("[作者A]/作品X/第1话.zip", ["1.png"])
        env.zip("[作者A]/作品X/第2话.zip", ["1.png"])
        env.zip("[作者A]/作品X/第2话.cbz", ["1.png"])
        _tree, works = env.scan()
        env.assert_readable(works["作品X"])
        titles = [c["title"] for c in env.reader.get_chapter_outline(works["作品X"]["作品文件地址"])]
        assert sorted(titles) == sorted(["第1话", "第1话.zip", "第2话.zip", "第2话.cbz"])


def test_comic_suffixes_work_as_standalone_archives():
    with _Env() as env:
        env.zip("[作者A]/甲.cbz", ["1.png"])
        # 实际是 zip 的 .cbr 很常见
        env.zip("[作者A]/乙.cbr", ["1.png", "2.png"])
        env.sevenzip("[作者A]/丙.cb7", ["1.png"])
        _tree, works = env.scan()
        assert {name: item["图片数量"] for name, item in works.items()} == {"甲": 1, "乙": 2, "丙": 1}
        for item in works.values():
            env.assert_readable(item)


def test_unreadable_archives_are_listed_and_do_not_break_the_work():
    with _Env() as env:
        env.image("[作者A]/作品X/1.png")
        (env.source / "[作者A]/作品X/坏的.zip").write_bytes(b"not a zip")
        env.zip("[作者A]/作品X/设定.zip", [], {"a.txt": b"x"})
        env.zip("[作者A]/作品X/套娃.zip", [], {"里面.zip": b"x"})
        env.sevenzip("[作者A]/作品X/加密.7z", ["1.png"], password="x")
        env.sevenzip("[作者A]/作品X/全加密.7z", ["1.png"], password="x", hide_names=True)
        tree, works = env.scan()
        assert list(works) == ["作品X"]
        assert works["作品X"]["图片数量"] == 1
        env.assert_readable(works["作品X"])
        assert env.skipped(tree, works) == {
            "坏的.zip": "文件损坏，或者不是有效的压缩包",
            "设定.zip": "里面没有图片",
            "套娃.zip": "里面还是压缩包，不支持再套一层",
            "加密.7z": "有密码",
            "全加密.7z": "有密码",
        }


def test_password_unlocks_archives_inside_a_work_folder():
    with _Env() as env:
        env.image("[作者A]/作品X/1.png")
        env.sevenzip("[作者A]/作品X/加密.7z", ["1.png"], password="pw")
        env.sevenzip("[作者A]/作品X/全加密.7z", ["1.png"], password="pw", hide_names=True)

        tree, works = env.scan(password="wrong")
        assert works["作品X"]["图片数量"] == 1
        assert tree["unlocked_archives"] == []

        tree, works = env.scan(password="pw")
        assert works["作品X"]["图片数量"] == 3
        locator = works["作品X"]["作品文件地址"]
        assert env.importer._remember_softref_archive_password(locator, "pw", tree["unlocked_archives"])
        env.assert_readable(works["作品X"])

        # 存过密码以后，文件夹同步不填密码也算得对
        tree, works = env.scan()
        assert works["作品X"]["图片数量"] == 3
        assert env.skipped(tree, works) == {}


def test_locked_standalone_archive_is_still_imported_and_asks_for_password():
    with _Env() as env:
        env.sevenzip("[作者A]/加密.7z", ["1.png"], password="pw")
        env.image("[作者A]/作品X/1.png")
        tree, works = env.scan()
        assert works["加密"]["图片数量"] == 1
        assert env.skipped(tree, works) == {}
        try:
            env.reader.get_image_stream(works["加密"]["作品文件地址"], 1)
        except reader_module.SoftRefPasswordRequiredError:
            pass
        else:
            raise AssertionError("应该要求输入密码")
