"""
漫画导入的默认层级标记：哪一层是作者、哪一层是作品，哪些文件夹只是分类。

文件夹同步和导入页的「默认标记」都用这里的规则。

标记的含义（与 local_comic_import_service 一致）
    assignments[node_id] = "author" / "work"   该目录的子目录是作者 / 作品
    tag_assignments[node_id] = True            该目录的子目录名记成作品的标签

分类文件夹
    「1. 同人志」「2. 画集」「PIXIV FANBOX PNG」「2023」「2023.01」这类目录只是分类，
    判断作品层时把它们当作透明的：里面的子目录才是作品，不会因为层级深浅不一，
    或者分类目录里散放了几张图，就把整个分类当成一部作品、里面的作品都变成章节。
    分类名和年份会记成标签（年月太细，不记）。
"""

from __future__ import annotations

import re
from typing import Any, Dict, List, Optional, Set, Tuple

from core.name_parsing import strip_tag_order_prefix

_CHAPTER_BASIC = re.compile(r"^(?:\d{1,4}|[a-z]{1,2}|[ivxlcdm]{1,6}|[一二三四五六七八九十百千零〇两]{1,6})$")
_CHAPTER_WORD = re.compile(
    r"^(?:第)?(?:\d{1,4}|[a-z]{1,2}|[ivxlcdm]{1,6}|[一二三四五六七八九十百千零〇两]{1,6})(?:话|章|回|节|卷|集|部)?$"
)
_CHAPTER_EN = re.compile(r"^(?:ch|chap|chapter|ep|episode|vol|volume)[\divxlcdm\-_.]{1,8}$")

_YEAR = re.compile(r"^(?:19|20)\d{2}\s*年?$")
_YEAR_MONTH = re.compile(r"^(?:19|20)\d{2}\s*[.\-_/年]\s*(?:0?[1-9]|1[0-2])\s*月?$")
_CATEGORY_WORDS = {
    "同人志", "同人誌", "同人本", "同人", "同人cg", "cg", "cg集", "同人音声", "音声", "音声作品",
    "画集", "畫集", "图集", "圖集", "画册", "畫冊", "插画", "插畫", "插图", "イラスト", "イラスト集",
    "单行本", "單行本", "単行本", "短篇", "短篇集", "短編", "短編集", "短编", "短编集",
    "杂志", "雜誌", "雑誌", "连载", "連載", "商业志", "商業誌", "合集", "合刊", "本子", "漫画", "漫畫",
    "汉化", "漢化", "生肉", "无修", "無修正", "无修正", "其他", "其它", "未分类", "未分類",
    "misc", "other", "others", "artbook", "artbooks", "doujin", "doujinshi", "manga", "comic", "comics",
    "illust", "illusts", "illustration", "illustrations", "tankoubon", "anthology",
}
# 「同人志・CL-ev」这种：分类名后面跟着系列名
_CATEGORY_SEPARATORS = "・·"
_PLATFORMS = {"pixiv", "fanbox", "fantia", "patreon", "twitter", "推特", "kemono", "skeb", "gumroad"}
_PLATFORM_EXTRAS = {"png", "jpg", "jpeg", "psd", "原图", "原圖", "高清", "差分", "投稿", "cg", "合集"}


def is_chapter_like_name(name: str) -> bool:
    # 「第1话」文件夹和「第1话.zip」并存时，后一个会叫「第1话__2」
    compact = re.sub(r"__\d+$", "", str(name or "").strip())
    compact = re.sub(r"[【】\[\]（）()]", "", compact)
    compact = re.sub(r"[_\-\s]", "", compact).lower()
    if not compact:
        return False
    return bool(_CHAPTER_BASIC.match(compact) or _CHAPTER_WORD.match(compact) or _CHAPTER_EN.match(compact))


def _category_text(name: str) -> str:
    return strip_tag_order_prefix(name).lstrip("#＃").strip().lower()


def _is_category_name(name: str) -> bool:
    text = _category_text(name)
    if not text:
        return False
    if text in _CATEGORY_WORDS:
        return True
    for word in _CATEGORY_WORDS:
        if len(text) > len(word) + 1 and text.startswith(word) and text[len(word)] in _CATEGORY_SEPARATORS:
            return True
    tokens = [token for token in re.split(r"[\s_\-]+", text) if token]
    return bool(tokens) and any(token in _PLATFORMS for token in tokens) and all(
        token in _PLATFORMS or token in _PLATFORM_EXTRAS for token in tokens
    )


def is_tag_folder_name(name: str) -> bool:
    """分类名或年份：记成标签"""
    return bool(_YEAR.match(_category_text(name))) or _is_category_name(name)


def is_group_folder_name(name: str) -> bool:
    """分类名、年份或年月：判断作品层时当作透明"""
    return is_tag_folder_name(name) or bool(_YEAR_MONTH.match(_category_text(name)))


def _flatten_tree(tree: Dict[str, Any]) -> Dict[str, Dict[str, Any]]:
    node_map: Dict[str, Dict[str, Any]] = {}

    def walk(node: Dict[str, Any], parent_id: Optional[str]) -> None:
        node_id = str(node.get("id") or "")
        children = [child for child in (node.get("children") or []) if isinstance(child, dict)]
        node_map[node_id] = {
            "id": node_id,
            "real_name": str(node.get("real_name") or node.get("name") or ""),
            "direct_images": int(node.get("direct_images") or 0),
            "parent_id": parent_id,
            "child_ids": [str(child.get("id") or "") for child in children],
        }
        for child in children:
            walk(child, node_id)

    if isinstance(tree, dict):
        walk(tree, None)
    return node_map


def build_default_comic_layers(tree: Dict[str, Any]) -> Tuple[Dict[str, str], Dict[str, bool]]:
    """返回 (assignments, tag_assignments)"""
    node_map = _flatten_tree(tree)
    root = node_map.get(".")
    if not root:
        return {}, {}
    if root["direct_images"] > 0 and not root["child_ids"]:
        return {".": "work"}, {}

    groups: Set[str] = {
        node_id
        for node_id, node in node_map.items()
        if node_id != "." and node["child_ids"] and is_group_folder_name(node["real_name"])
    }

    # 以下都在「去掉分类目录」后的树上算：分类目录的子目录直接算作它上一层的子目录
    def parent_of(node_id: str) -> Optional[str]:
        parent_id = node_map[node_id]["parent_id"]
        while parent_id in groups:
            parent_id = node_map[parent_id]["parent_id"]
        return parent_id

    layer_cache: Dict[str, List[str]] = {}

    def layer(parent_id: str) -> List[str]:
        if parent_id not in layer_cache:
            result: List[str] = []
            for child_id in (node_map.get(parent_id) or {}).get("child_ids") or []:
                if child_id in groups:
                    result.extend(layer(child_id))
                else:
                    result.append(child_id)
            layer_cache[parent_id] = result
        return layer_cache[parent_id]

    def depth(node_id: str) -> int:
        count = 0
        current = parent_of(node_id)
        while current is not None:
            count += 1
            current = parent_of(current)
        return count

    def is_ancestor_or_same(ancestor_id: str, node_id: Optional[str]) -> bool:
        current = node_id
        while current is not None:
            if current == ancestor_id:
                return True
            current = parent_of(current) if current in node_map else None
        return False

    def has_conflict(a: str, b: str) -> bool:
        return any(
            is_ancestor_or_same(x, y) or is_ancestor_or_same(y, x)
            for x in layer(a)
            for y in layer(b)
        )

    def order(existing: str, target: str) -> tuple:
        above = below = False
        for x in layer(existing):
            for y in layer(target):
                if is_ancestor_or_same(x, y):
                    above = True
                if is_ancestor_or_same(y, x):
                    below = True
        return above, below

    def should_remove(existing_role: str, new_role: str, existing_id: str, target_id: str) -> bool:
        if not has_conflict(existing_id, target_id):
            return False
        if existing_role == new_role:
            return True
        existing_above, target_above = order(existing_id, target_id)
        if existing_role == "author" and new_role == "work":
            return not existing_above
        if existing_role == "work" and new_role == "author":
            return not target_above
        return True

    def apply(target_id: str, role: str, base: Dict[str, str]) -> Dict[str, str]:
        result = dict(base)
        for existing_id, existing_role in list(result.items()):
            if existing_id != target_id and should_remove(existing_role, role, existing_id, target_id):
                del result[existing_id]
        result[target_id] = role
        return result

    defaults: Dict[str, str] = {".": "author"}
    # 分类目录里散放的图片不参与判断
    image_nodes = sorted(
        (
            node
            for node_id, node in node_map.items()
            if node_id != "." and node_id not in groups and node["direct_images"] > 0
        ),
        key=lambda node: depth(node["id"]),
        reverse=True,
    )
    for node in image_nodes:
        work_id = node["id"]
        real_parent = node.get("parent_id")
        if is_chapter_like_name(node["real_name"]) and real_parent in node_map and real_parent not in groups:
            work_id = real_parent
        target = parent_of(work_id)
        defaults = apply(work_id if target is None else target, "work", defaults)
    if root["direct_images"] > 0:
        defaults = apply(".", "work", defaults)

    # 标记落回真实目录：夹在中间的分类目录跟着上一层标同样的角色
    # 一层全是分类目录时，这一层本身不标（否则导入页里分类目录会显示成「作品目录」）
    assignments = dict(defaults)
    for node_id, role in defaults.items():
        stack = [child_id for child_id in node_map[node_id]["child_ids"] if child_id in groups]
        while stack:
            group_id = stack.pop()
            assignments[group_id] = role
            stack.extend(child_id for child_id in node_map[group_id]["child_ids"] if child_id in groups)
    for node_id in list(assignments):
        child_ids = node_map[node_id]["child_ids"]
        if child_ids and all(child_id in groups for child_id in child_ids):
            del assignments[node_id]

    # 子目录全是分类名 / 年份、且至少有一个真是分类目录的，记成标签层
    # （混着作品的不记，否则作品名也成了标签）
    tag_assignments: Dict[str, bool] = {}
    for node_id, node in node_map.items():
        child_ids = node["child_ids"]
        if (
            child_ids
            and any(child_id in groups for child_id in child_ids)
            and all(is_tag_folder_name(node_map[child_id]["real_name"]) for child_id in child_ids)
        ):
            tag_assignments[node_id] = True
    return assignments, tag_assignments


def build_default_comic_assignments(tree: Dict[str, Any]) -> Dict[str, str]:
    return build_default_comic_layers(tree)[0]


def build_saved_layer_marks(tree: Dict[str, Any], assignments: Dict[str, Any], tag_assignments: Any) -> Dict[str, Any]:
    """把用户在「调整分组」里改好的标记存下来；known 记下当时已有的目录，之后新出现的目录才按默认规则判断"""
    node_map = _flatten_tree(tree)
    roles = {
        str(node_id): str(role)
        for node_id, role in (assignments or {}).items()
        if str(node_id) in node_map and str(role) in ("author", "work")
    }
    if isinstance(tag_assignments, dict):
        tag_ids = [str(node_id) for node_id, value in tag_assignments.items() if value]
    else:
        tag_ids = [str(node_id) for node_id in (tag_assignments or [])]
    return {
        "assignments": roles,
        "tags": sorted(node_id for node_id in set(tag_ids) if node_id in node_map),
        "known": sorted(node_map),
    }


def merge_saved_layers(tree: Dict[str, Any], saved: Optional[Dict[str, Any]]) -> Tuple[Dict[str, str], Dict[str, bool]]:
    """用户保存过的标记优先；保存之后才出现的目录用默认规则补上，但不会拆开用户定下的作品"""
    assignments, tags = build_default_comic_layers(tree)
    if not isinstance(saved, dict) or not saved.get("known"):
        return assignments, tags
    node_map = _flatten_tree(tree)
    known = set(saved.get("known") or [])
    saved_roles = {
        node_id: role
        for node_id, role in (saved.get("assignments") or {}).items()
        if node_id in node_map and role in ("author", "work")
    }
    saved_works = {child_id for node_id, role in saved_roles.items() if role == "work" for child_id in node_map[node_id]["child_ids"]}

    def keep_default(node_id: str) -> bool:
        if node_id in known:
            return False
        current: Optional[str] = node_id
        while current is not None:
            if current in saved_works:
                return False
            current = node_map[current]["parent_id"]
        return True

    merged = dict(saved_roles)
    merged.update({node_id: role for node_id, role in assignments.items() if keep_default(node_id)})
    merged_tags = {node_id: True for node_id in saved.get("tags") or [] if node_id in node_map}
    merged_tags.update({node_id: True for node_id in tags if keep_default(node_id)})
    return merged, merged_tags
