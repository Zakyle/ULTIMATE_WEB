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


def test_prefers_ltx_then_hd_then_size():
    magnets = [
        _magnet(1, "19.80GB", hd=True, subtitle=True),
        dict(_magnet(2, "6.00GB", hd=True), name="ABC-123-UC-LTX"),
        dict(_magnet(3, "9.00GB"), name="ABC-123.ltx"),
        dict(_magnet(4, "7.95GB", tags=["高清"]), name="ABC-123-U.LTX模型破解.torrent"),
    ]
    picked = build_card_magnet(magnets)
    assert picked["magnet"].endswith("4".zfill(40))
    assert picked["size_text"] == "7.95GB"
    assert picked["is_hd"] is True
    assert picked["count"] == 4
    assert picked["any_subtitle"] is True


def test_hd_beats_bigger_and_subtitle_is_ignored():
    magnets = [
        _magnet(1, "18GB", subtitle=True),
        _magnet(2, "2GB", hd="True"),
        _magnet(3, "3GB", hd="False", tags=["高清"]),
    ]
    assert build_card_magnet(magnets)["magnet"].endswith("3".zfill(40))


def test_ltx_name_falls_back_to_link():
    picked = build_card_magnet(["magnet:?xt=urn:btih:a", "magnet:?xt=urn:btih:b&dn=X-1-LTX"])
    assert "LTX" in picked["magnet"]


def test_plain_string_magnets_are_supported():
    picked = build_card_magnet(["magnet:?xt=urn:btih:abc"])
    assert picked["magnet"] == "magnet:?xt=urn:btih:abc"
    assert picked["any_subtitle"] is False


def test_size_bytes_units():
    assert size_bytes("1.5GB") == 1.5 * 1024 ** 3
    assert size_bytes("700MB") == 700 * 1024 ** 2
    assert size_bytes("") == 0
