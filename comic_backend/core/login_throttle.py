"""密码输错太多次就要等：先给几次机会，之后等的时间越来越长。按设备地址分开算，只记在内存里。"""
from __future__ import annotations

import ipaddress
import math
import threading
import time
from collections import OrderedDict
from typing import Any, Callable

FREE_TRIES = 5
WAITS = (30, 60, 300, 900)
# 这么久没再输错，从头算
FORGET_AFTER = 3600
MAX_CLIENTS = 2000


def client_key(remote_addr: Any, forwarded_for: Any = "") -> str:
    """只有本机转发过来的（frontend_server）才信 X-Forwarded-For，而且只信它自己加的最后一个。"""
    text = str(remote_addr or "").strip()
    try:
        address = ipaddress.ip_address(text)
        if address.is_loopback:
            last = str(forwarded_for or "").split(",")[-1].strip()
            if last:
                address = ipaddress.ip_address(last)
    except ValueError:
        return text or "unknown"
    mapped = getattr(address, "ipv4_mapped", None)
    if mapped:
        address = mapped
    if address.version == 6 and not address.is_loopback:
        # 一台设备能随便换后半段，按 /64 算一家
        return str(ipaddress.ip_network(f"{address.packed.hex(':', 2)}/64", strict=False))
    return str(address)


class LoginThrottle:
    def __init__(self, clock: Callable[[], float] = time.monotonic):
        self._clock = clock
        self._lock = threading.Lock()
        self._clients: "OrderedDict[str, list]" = OrderedDict()  # 地址 -> [错了几次, 等到什么时候, 上次出错]

    def wait_seconds(self, client: str) -> int:
        with self._lock:
            entry = self._clients.get(client)
            return max(0, math.ceil(entry[1] - self._clock())) if entry else 0

    def failed(self, client: str) -> int:
        """记一次输错，返回接下来要等几秒。"""
        with self._lock:
            now = self._clock()
            entry = self._clients.pop(client, None)
            if not entry or now - entry[2] > FORGET_AFTER:
                entry = [0, 0.0, now]
            entry[0] += 1
            entry[2] = now
            wait = 0 if entry[0] < FREE_TRIES else WAITS[min(entry[0] - FREE_TRIES, len(WAITS) - 1)]
            entry[1] = now + wait
            self._clients[client] = entry
            while len(self._clients) > MAX_CLIENTS:
                self._clients.popitem(last=False)
            return wait

    def passed(self, client: str) -> None:
        with self._lock:
            self._clients.pop(client, None)
