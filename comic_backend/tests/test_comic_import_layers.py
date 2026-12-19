from application.comic_import_layers import (
    build_default_comic_layers,
    build_saved_layer_marks,
    merge_saved_layers,
    is_group_folder_name,
    is_tag_folder_name,
)
from application.local_comic_import_service import LocalComicImportService


def _tree(spec, rel="."):
    """spec: {"名字": 图片数 或 {子目录...}}，键 "." 表示该目录直接放的图片数"""
    children = []
    images = 0
    for name, value in spec.items():
        if name == ".":
            images = value
            continue
        child_rel = name if rel == "." else f"{rel}/{name}"
        if isinstance(value, dict):
            children.append(_tree(value, child_rel))
        else:
            children.append({"id": child_rel, "real_name": name, "abs_path": child_rel, "direct_images": value, "children": []})
    node = {"id": rel, "real_name": rel.rsplit("/", 1)[-1], "abs_path": rel, "direct_images": images, "children": children}
    node["total_images"] = images + sum(_total(child) for child in children)
    return node


def _total(node):
    node.setdefault("total_images", node["direct_images"] + sum(_total(child) for child in node["children"]))
    return node["total_images"]


def _works(spec, saved=None):
    tree = _tree(spec)
    assignments, tags = merge_saved_layers(tree, saved) if saved is not None else build_default_comic_layers(tree)
    service = object.__new__(LocalComicImportService)
    node_map = service._build_node_map_from_tree(tree)
    items = service._build_export_payload_from_tree(tree, node_map, assignments, tags)
    return {item["作品文件地址"]: (item["作者名称"], item["标签名称列表"]) for item in items}


def test_folder_names():
    for name in ["1. 同人志", "2. 画集", "3. 同人音声", "2. 同人CG", "#合刊", "PIXIV FANBOX PNG", "Fanbox", "2023", "1. 同人志・CL-ev"]:
        assert is_group_folder_name(name), name
    assert is_group_folder_name("2023.01") and not is_tag_folder_name("2023.01")
    for name in ["[2014.12] あしこれ。その1", "PIXIV FANBOX 作品集 (kemono)", "01", "第一话", "同人志作家さん", "12345", "2023.13", "manga_translator_work", "フルカラー"]:
        assert not is_group_folder_name(name), name


def test_category_folders_are_not_works():
    works = _works({
        "[作者A]": {
            "1. 同人志": {"作品1": 20, "作品2": 18, "#合刊": {"合刊1": 30}},
            # 分类目录里散放一张图，以前会把整个作者判成作品层
            "2. 画集": {".": 1, "画集1": 150},
            "PIXIV FANBOX PNG": {
                "2020": 297,
                "2023": {"2023.01": {"帖子1": 10, "帖子2": 4}, "2023.05": 68},
            },
        },
        "[作者B]": {"作品3": {"01": 20, "02": 22}, "作品4": 30},
    })
    assert works == {
        "[作者A]/1. 同人志/作品1": ("作者A", ["同人志"]),
        "[作者A]/1. 同人志/作品2": ("作者A", ["同人志"]),
        "[作者A]/1. 同人志/#合刊/合刊1": ("作者A", ["同人志"]),
        "[作者A]/2. 画集/画集1": ("作者A", ["画集"]),
        "[作者A]/PIXIV FANBOX PNG/2020": ("作者A", ["PIXIV FANBOX PNG", "2020"]),
        "[作者A]/PIXIV FANBOX PNG/2023/2023.01/帖子1": ("作者A", ["PIXIV FANBOX PNG", "2023"]),
        "[作者A]/PIXIV FANBOX PNG/2023/2023.01/帖子2": ("作者A", ["PIXIV FANBOX PNG", "2023"]),
        "[作者A]/PIXIV FANBOX PNG/2023/2023.05": ("作者A", ["PIXIV FANBOX PNG", "2023"]),
        # 没有分类目录时和以前一样：章节名的目录归到作品里
        "[作者B]/作品3": ("作者B", []),
        "[作者B]/作品4": ("作者B", []),
    }


def test_category_folder_at_top_level():
    works = _works({"同人志": {"[作者A]": {"作品1": 20, "作品2": {"01": 3, "02": 4}}}, "[作者B]": {"作品3": 9}})
    assert works == {
        "同人志/[作者A]/作品1": ("作者A", []),
        "同人志/[作者A]/作品2": ("作者A", []),
        "[作者B]/作品3": ("作者B", []),
    }


def test_single_work_folder_unchanged():
    assert _works({".": 12}) == {".": ("", [])}
    assert _works({"作品": {"01": 10, "02": 12}}) == {"作品": ("", [])}


def test_saved_marks_win_and_new_folders_still_auto():
    spec = {"[作者A]": {"1. 同人志": {"作品1": 20, "作品2": 18}}}
    # 用户把「1. 同人志」改成一部作品（里面两本算章节），并把作者层的子目录记成标签
    saved = build_saved_layer_marks(_tree(spec), {".": "author", "[作者A]": "work"}, {"[作者A]": True})
    assert _works(spec, saved) == {"[作者A]/1. 同人志": ("作者A", ["同人志"])}

    # 之后新加的作者 B 按默认规则判断；作品 1 里新加的子目录不会把用户定下的作品拆开
    spec["[作者B]"] = {"作品3": 9, "作品4": 5}
    spec["[作者A]"]["1. 同人志"]["作品1"] = {"01": 10, "02": 10}
    assert _works(spec, saved) == {
        "[作者A]/1. 同人志": ("作者A", ["同人志"]),
        "[作者B]/作品3": ("作者B", []),
        "[作者B]/作品4": ("作者B", []),
    }


def test_saved_marks_ignore_folders_that_are_gone():
    spec = {"[作者A]": {"作品1": 5}}
    saved = build_saved_layer_marks(_tree(spec), {".": "author", "[作者A]": "work", "不存在": "work"}, ["不存在"])
    assert "不存在" not in saved["assignments"] and saved["tags"] == []
    assert _works(spec, saved) == {"[作者A]/作品1": ("作者A", [])}
    assert _works(spec, {}) == _works(spec)

class _Storage:
    def __init__(self, comics):
        self.data = {"comics": comics}
        self.writes = 0

    def read_document(self):
        return self.data

    def atomic_update_document(self, updater):
        self.data = updater(self.data)
        self.writes += 1
        return True


def _item(path, author, alias=""):
    return {"作品文件地址": path, "作者名称": author, "作者别名": alias}


def test_imported_authors_are_filled_but_manual_ones_kept():
    service = object.__new__(LocalComicImportService)
    service._db_storage = _Storage([
        {"id": "空", "import_source": "C:/库/a", "author": ""},
        {"id": "自动", "import_source": "C:/库/b", "author": "旧作者", "author_alias": "旧别名"},
        {"id": "手动", "import_source": "C:/库/c", "author": "我填的"},
        {"id": "无关", "import_source": "C:/别处/d", "author": ""},
    ])
    items = [_item("C:/库/a", "新作者", "别名"), _item("C:/库/b", "新作者"), _item("C:/库/c", "新作者")]
    authors = lambda: [(c["author"], c.get("author_alias")) for c in service._db_storage.data["comics"]]

    # 平时同步只补空的
    assert service.update_imported_authors(items) == 1
    assert authors() == [("新作者", "别名"), ("旧作者", "旧别名"), ("我填的", None), ("", None)]
    # 调整分组：原来自动识别的跟着改
    previous = [_item("C:/库/b", "旧作者"), _item("C:/库/c", "旧作者")]
    assert service.update_imported_authors(items, previous) == 1
    assert authors()[1:3] == [("新作者", ""), ("我填的", None)]
    # 没有要改的就不写库；识别不出作者时不会清掉已有的
    assert service.update_imported_authors(items, previous) == 0
    assert service.update_imported_authors([_item("C:/库/a", "")], [_item("C:/库/a", "新作者")]) == 0
    assert service._db_storage.writes == 2


def test_importing_author_folder_directly_uses_its_name():
    service = object.__new__(LocalComicImportService)

    def authors(root_path):
        tree = _tree({"1. 同人志": {"作品1": 3}, "2. 画集": {"画集1": 4}})
        tree["abs_path"] = root_path
        assignments, tags = build_default_comic_layers(tree)
        node_map = service._build_node_map_from_tree(tree)
        return {i["作者名称"] for i in service._build_export_payload_from_tree(tree, node_map, assignments, tags)}

    assert authors("G:/comic/[作者A (别名)]") == {"作者A"}
    assert authors("G:/comic/漫画合集") == {""}
