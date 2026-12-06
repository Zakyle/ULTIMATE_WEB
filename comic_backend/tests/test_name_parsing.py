import sys
from pathlib import Path

import pytest

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from core.name_parsing import split_author_alias, strip_tag_order_prefix  # noqa: E402
from domain.comic.entity import Comic  # noqa: E402


@pytest.mark.parametrize(
    "raw, expected",
    [
        ("[クレスタ (呉マサヒロ)]", ("クレスタ", "呉マサヒロ")),
        ("[北極ホタル]", ("北極ホタル", "")),
        ("(C99) [鴨川屋 (鴨川たぬき)]", ("鴨川屋", "鴨川たぬき")),
        ("【社团（作者）】", ("社团", "作者")),
        ("A (B) (C)", ("A", "B、C")),
        ("(只有括号)", ("只有括号", "")),
        ("Vchan", ("Vchan", "")),
        ("", ("", "")),
    ],
)
def test_split_author_alias(raw, expected):
    assert split_author_alias(raw) == expected


def test_split_author_alias_is_idempotent_on_clean_names():
    assert split_author_alias(split_author_alias("[クレスタ (呉マサヒロ)]")[0]) == ("クレスタ", "")


@pytest.mark.parametrize(
    "raw, expected",
    [
        ("1. 同人志", "同人志"),
        ("1. 同人志・CL-ev", "同人志・CL-ev"),
        ("2.商业志", "商业志"),
        ("10．画集", "画集"),
        ("3.5", "3.5"),
        ("1.", "1."),
        ("人妻", "人妻"),
    ],
)
def test_strip_tag_order_prefix(raw, expected):
    assert strip_tag_order_prefix(raw) == expected


def test_comic_entity_keeps_author_alias():
    comic = Comic.from_dict({"id": "LOCAL1", "title": "t", "author": "クレスタ", "author_alias": "呉マサヒロ"})
    assert comic.to_dict()["author_alias"] == "呉マサヒロ"
    comic.update_meta({"author_alias": ""})
    assert comic.author_alias == ""
