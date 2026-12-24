#!/usr/bin/env python3
"""The smallest useful core: one group of cores, one list of modes, one switch.

PHOTON_CORE=examples/minimal_core.py ui/PhotonTray.app/Contents/MacOS/PhotonTray
"""
import json
import os
import select
import sys

CORES = min(os.cpu_count() or 1, 32)
MODES = {"eco": "省电", "auto": "自动", "fast": "性能"}
mode, light = "auto", False


def say(**message):
    print(json.dumps(message, ensure_ascii=False), flush=True)


def describe():
    say(type="describe", protocol=1, core={"name": "MinimalCore"}, power=False,
        cpu={"clusters": [{"title": "核心", "cores": CORES}]},
        modules=[
            {"id": "mode", "title": "性能模式", "symbol": "gauge.with.dots.needle.50percent", "controls": [
                {"id": "mode.kind", "kind": "list",
                 "options": [{"value": value, "title": title} for value, title in MODES.items()]}]},
            {"id": "light", "title": "灯", "symbol": "lightbulb.fill", "action": "light"},
        ])


def state():
    load = min(100, 100 * os.getloadavg()[0] / CORES)
    say(type="state", status="示例 Core",
        cpu={"load": [load] * CORES, "summary": f"{load:.0f}%"},
        modules={"mode": {"text": MODES[mode], "on": mode != "auto"},
                 "light": {"text": "开启" if light else "关闭", "on": light}},
        controls={"mode.kind": {"value": mode}})


def choose(control, value):
    """Here a real core would talk to its device. Returns why it did not work, or None."""
    global mode, light
    if control == "mode.kind" and value in MODES:
        mode = value
    elif control == "light" and isinstance(value, bool):
        light = value
    else:
        return "不认识的设置"
    return None


dark, waiting = False, b""
while True:
    ready, _, _ = select.select([0], [], [], None if dark else 2)
    if ready:
        data = os.read(0, 65536)
        if not data:
            sys.exit(0)  # The interface has gone.
        *lines, waiting = (waiting + data).split(b"\n")
        for line in lines:
            message = json.loads(line)
            kind = message.get("type")
            if kind == "hello":
                describe()
            elif kind == "screen":
                dark = not message["on"]
            elif kind == "set":
                wrong = choose(message["control"], message["value"])
                say(type="result", id=message["id"], ok=wrong is None, **({"text": wrong} if wrong else {}))
            elif kind == "bye":
                sys.exit(0)
    if not dark:
        state()
