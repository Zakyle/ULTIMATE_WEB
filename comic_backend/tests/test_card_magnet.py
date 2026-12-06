from application.card_magnet import build_card_magnet, size_bytes


def _magnet(n, size, subtitle=False, hd=False, tags=None):
    return {
        "magnet": f"magnet:?xt=urn:btih:{n:040d}",
        "size_text": size,
        "has_subtitle": subtitle,
        "is_hd": hd,
        "tags": tags or [],
    }


def test_empty_or_invalid_magnets_give_none():
    assert build_card_magnet(None) is None
    assert build_card_magnet([]) is None
    assert build_card_magnet([{"name": "no link"}]) is None


def test_prefers_subtitle_then_hd_then_size():
    magnets = [
        _magnet(1, "9.80GB", hd=True),
        _magnet(2, "3.10GB", subtitle=True),
        _magnet(3, "5.41GB", subtitle=True, hd=True),
        _magnet(4, "6.00GB", subtitle=True, hd=True),
    ]
    picked = build_card_magnet(magnets)
    assert picked["magnet"].endswith("4".zfill(40))
    assert picked["size_text"] == "6.00GB"
    assert picked["has_subtitle"] is True
    assert picked["count"] == 4
    assert picked["any_subtitle"] is True


def test_string_flags_and_subtitle_tags_are_understood():
    magnets = [
        _magnet(1, "8GB", subtitle="False", hd="True"),
        _magnet(2, "2GB", tags=["字幕"]),
    ]
    picked = build_card_magnet(magnets)
    assert picked["magnet"].endswith("2".zfill(40))
    assert picked["has_subtitle"] is True


def test_plain_string_magnets_are_supported():
    picked = build_card_magnet(["magnet:?xt=urn:btih:abc"])
    assert picked["magnet"] == "magnet:?xt=urn:btih:abc"
    assert picked["any_subtitle"] is False


def test_size_bytes_units():
    assert size_bytes("1.5GB") == 1.5 * 1024 ** 3
    assert size_bytes("700MB") == 700 * 1024 ** 2
    assert size_bytes("") == 0
