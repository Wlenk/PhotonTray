# 对接协议（第 1 版）

界面（[PhotonTrayUI](https://github.com/Wlenk/PhotonTrayUI)）不认识任何机型、挡位和菜单。它启动后问 Core“你有什么”，照着回答把面板搭出来，之后只做两件事：显示 Core 发来的数值，把用户的选择交回给 Core。

换一台设备，只需要换一个 Core，界面不用改。默认的 `core/` 面向普通的 Mac；你的设备可以照本文另写一个。

## 1. 连接方式

### 独立程序（推荐）

界面启动 `PhotonTray.app/Contents/MacOS/PhotonCore --serve`，双方通过标准输入输出通信：**一行一个 JSON 对象**，UTF-8，以 `\n` 结尾。每发一行都要刷新缓冲区。

- 开发时用环境变量 `PHOTON_CORE=/路径/你的程序` 替换，此时标准错误会直接显示在终端里；平时标准错误被丢弃。
- 输入结束（EOF）或收到 `bye` 时，Core 应自行退出，两秒后仍未退出会被强制结束。
- Core 意外退出，两秒后重新启动；两分钟内退出五次则暂停一段时间。重启后界面会重新发送 `hello` 和最近的 `watch`、`screen`。
- 屏幕亮着时，超过 16 秒没有任何消息就显示“Core 没有响应”。没有变化也请至少每 5 秒发一次，`{"type":"state"}` 即可。
- 单行上限：Core 发出 1 MiB，界面发出 256 KiB。不是 JSON 对象的行会被忽略。

### 内置在应用里

有些设备的服务只接受指定的程序连接。这时可以把 Core 编译进应用：实现名为 `PhotonBuiltInCore` 的类，遵守 `ui/Sources/TrayCore.h` 中的 `PhoCore`。收发的消息与独立程序完全相同，只是不经过文本。

```sh
PHOTON_BUILT_IN=examples/BuiltInCore.m sh ui/build-mac.sh
```

- `initWithReceiver:` 给你回调块，收到 `hello` 之前不要调用它。
- `send:` 是界面发来的消息。两个方向都在主线程，耗时的工作请放到别处，结果回主线程再发。
- 可选的 `readings` 返回“逐项读数”菜单的各行文字。

## 2. 顺序

```
界面                                   Core
 │  hello ─────────────────────────────▶ │
 │ ◀───────────────────────── describe   │  有什么：核心分组、模块、控件、文字
 │ ◀───────────────────────────── state  │  现在怎样
 │  watch（面板打开）──────────────────▶ │  可以测得勤一些
 │ ◀───────────────────────────── state  │  周期发送
 │  set（用户选了一项）────────────────▶ │
 │ ◀──────────────────────────── result  │  成功或失败
 │ ◀───────────────────────────── state  │  设备真正的新状态
 │  screen（熄屏）─────────────────────▶ │  停止测量
 │  bye ───────────────────────────────▶ │  退出
```

`describe` 之前的 `state` 会被忽略。设备能力变化时（例如接上了新的外设）可以随时再发一次 `describe`，面板会重建，此前的状态全部作废，需要重新发送。

## 3. 界面 → Core

| 消息 | 说明 |
| --- | --- |
| `{"type":"hello","protocol":1}` | 请发送 `describe` 和第一份 `state`。 |
| `{"type":"watch","expanded":true,"open":"mode"}` | 面板是否打开，以及正在看哪个模块：模块的 `id`、`"power"`、`"cpu"` 或 `""`。收起时只有菜单栏图标可见，可以少测一些。 |
| `{"type":"screen","on":false}` | 熄屏或系统睡眠。收到后请停止周期工作，亮屏后立即发一份 `state`。 |
| `{"type":"set","id":7,"control":"mode.kind","value":"eco"}` | 用户的选择。`id` 每次不同，在 `result` 中原样返回。 |
| `{"type":"bye"}` | 即将退出。 |

不认识的 `type` 请忽略，以后的版本可能会增加。

### `set` 的值

| 控件 | `value` |
| --- | --- |
| `list`、`segments`、`stops` | 所选项的 `value`，类型与描述中一致（字符串或数字） |
| `toggle` | `true` / `false` |
| `slider` | 整数，松手时发送一次 |
| `button` | `true` |
| 模块的 `action` | 与模块当前 `on` 相反的布尔值 |

**Core 必须自己检查每个值**，不要因为它来自界面就直接写给硬件。

## 4. `describe`：有什么

```json
{"type": "describe", "protocol": 1,
 "core": {"name": "MyCore"},
 "text": {"flow.device": "平板", "flow.device.symbol": "ipad.landscape"},
 "power": true,
 "cpu": {"clusters": [{"title": "能效核心", "cores": 4}, {"title": "性能核心", "cores": 6}]},
 "modules": [
   {"id": "mode", "title": "性能模式", "symbol": "gauge.with.dots.needle.50percent", "controls": [
     {"id": "mode.kind", "kind": "list", "options": [
       {"value": "eco", "title": "省电", "symbol": "leaf"},
       {"value": "fast", "title": "性能", "symbol": "hare.fill"}]}]}]}
```

| 字段 | 说明 |
| --- | --- |
| `protocol` | 必须是 `1`。 |
| `text` | 替换界面自带的文字，键名见 `ui/Sources/TrayWords.m`。`{0}`、`{1}` 是占位符。 |
| `power` | `false` 时没有功耗模块，默认 `true`。 |
| `cpu.clusters` | **核心分组由 Core 决定**，界面不假定任何组合。顺序必须与 `state.cpu.load` 一致。最多 4 组、共 32 核。不写则没有处理器模块。`width` 可选，指定这一组的宽度，默认按核心数平分。 |
| `modules` | 最多 24 个，按顺序排列。 |

### 模块

| 字段 | 说明 |
| --- | --- |
| `id`、`title` | 必填。`id` 不可重复。 |
| `symbol` | SF Symbols 图标名。 |
| `style` | `"wide"` 表示占满一行，它的第一个控件必须是 `stops`。不写则是半行的圆角按钮。 |
| `action` | 点击图标时要设置的控件 `id`，让模块本身成为开关。它不必出现在 `controls` 里。 |
| `controls` | 展开后的控件，最多 32 个。没有控件时点击任何位置都相当于点图标。 |

### 控件

所有模块的控件共用一个命名空间，`id` 不可重复。`note`、`space` 和带 `open` 的 `button` 可以不写 `id`。

| `kind` | 样子 | 字段 |
| --- | --- | --- |
| `list` | 竖排选项，带图标 | `options`（最多 16 项） |
| `segments` | 横排分段 | `title`、`options`（最多 10 项） |
| `stops` | 带刻度的滑块，只能是 `wide` 模块的第一个控件 | `options`（2 到 10 项） |
| `toggle` | 开关 | `title` 必填 |
| `slider` | 连续滑块 | `title` 必填，`from`、`to` 为整数，`unit` |
| `button` | 按钮 | `title` 必填；`open` 只能是 `x-apple.systempreferences:` 开头的系统设置地址 |
| `note` | 说明文字 | `text`、`lines`（1 到 6） |
| `trace` | 数值随时间的曲线 | `title`、`from`、`to`（默认 0 到 144） |
| `space` | 留白 | `height` |

选项是 `{"value", "title", "symbol"}`，`symbol` 只用于 `list`。

描述有错时，面板底部会写出位置，例如 `Core 的描述有误：modules[0].controls[1] options`。文字超过 400 个字符会被截断。

## 5. `state`：现在怎样

每次只需发送变化的部分：

- `modules`、`controls` 按 `id` 合并，某个 `id` 的内容整体替换，`null` 表示删除；
- `status`、`readings`、`title`、`cpu`、`power` 出现即整体替换。

**没有的数值请不要发，或者发负数，不要用 0 代替。** 界面会显示“—”或隐藏。

```json
{"type": "state", "status": "已连接",
 "cpu": {"load": [41, 32, 25, 19, 3, 20, 6, 1, 0, 0], "summary": "18%"},
 "power": {"system_w": 9.6, "external": false, "percent": 57},
 "modules": {"mode": {"text": "省电", "on": true}},
 "controls": {"mode.kind": {"value": "eco"}}}
```

| 字段 | 说明 |
| --- | --- |
| `status` | 面板底部的一句话。 |
| `readings` | 字符串数组，“逐项读数”菜单。 |

### `modules.<id>`

`text` 是标题下的小字，`on` 决定图标是否点亮，`enabled` 默认 `true`。还没有状态的模块不可点击。

### `controls.<id>`

| 字段 | 说明 |
| --- | --- |
| `value` | 当前值。`trace` 的当前读数也写在这里。 |
| `enabled` | 默认 `true`。 |
| `allow` | 当前可选的 `value` 数组，其余变灰。不写表示全部可选。 |
| `title`、`text` | 替换描述中的标题、`note` 的文字。 |
| `preview` | 用于 `stops`：拖动时标题旁显示的文字，`{value}` 换成所指的选项。 |

### `cpu`

| 字段 | 说明 |
| --- | --- |
| `load` | 每个核心的负载 0 到 100，按分组顺序连续排列。 |
| `state` | 每个核心：`"on"`、`"asleep"`（休眠）、`"parked"`（停用）。可不写。 |
| `summary` | 标题右侧的文字。 |
| `details` | 每组一段文字，例如频率。 |
| `facts` | 最多 3 个大数字：`{"title","value","unit","hot"}`。 |
| `rows` | 最多 8 行：`{"title","value","state","hot"}`。`hot` 以警示色显示。 |

### `power`

| 字段 | 说明 |
| --- | --- |
| `system_w` | 整机功率，瓦。 |
| `battery` | 设备没有电池时发 `false`。 |
| `battery_w` | 电池功率，**充电为正**，放电为负。 |
| `percent`、`external`、`warning` | 电量；是否接电源；是否以警示色显示。 |
| `hours_left`、`hours_full` | 还能用多久、多久充满，小时。 |
| `summary`、`note` | 有 `summary` 时用它代替自动生成的那句话；`note` 在没有能量流向时显示。 |
| `flow` | 能量流向图：`input_w`、`discharge_w`、`charge_w`、`system_w`、`cpu_w`。应满足 `input_w + discharge_w = charge_w + system_w`。`cpu_w` 不知道就不写。 |
| `filling` | 最多 6 行 `{"title","hours"}` 或 `{"title","value"}`，例如“充到 80% 还要”。 |
| `lasting` | 最多 3 列 `{"title","hours"或"value","state"}`，例如“当前负载”。 |
| `detail` | 底部的小字，例如循环次数。 |

### `title`

菜单栏图标用到的数值，都可以省略：`watts`（默认取 `power.system_w`）、`frames`、`degrees`、`throttle`（因发热降了几档）、`bell`、`external`、`help`（鼠标提示的附加文字）。

## 6. `result`：选择的结果

```json
{"type": "result", "id": 7, "ok": false, "text": "电量过低，不能切换"}
```

用户选择后，界面立即显示新值，直到收到同一个 `id` 的 `result`，或等满 6 秒，然后回到 `state` 里的值。因此：

1. 先让设备执行，再回 `result`；
2. 随后发一份 `state`，**写设备真正的值，不要写用户要求的值**。

`text` 会在面板底部显示 6 秒。失败又没有写 `text` 时，显示一句通用的提示。

如果设备需要较长时间，先回 `{"ok":true,"text":"正在切换"}`，并在 `state` 中反映进展。

## 7. 从哪里开始

| 文件 | 内容 |
| --- | --- |
| [`examples/minimal_core.py`](examples/minimal_core.py) | 最小的独立 Core，不到 100 行 |
| [`examples/BuiltInCore.m`](examples/BuiltInCore.m) | 最小的内置 Core |
| [`core/PhotonCore.m`](core/PhotonCore.m) | 默认 Core，普通 Mac |
| [`core/Sampler.m`](core/Sampler.m) 中的 `coreClusters` | 默认 Core 的核心分组 |

```sh
# 直接运行，手工输入一行 hello 看看回答
echo '{"type":"hello","protocol":1}' | python3 examples/minimal_core.py

# 用界面自己的解析器检查描述和读数，不需要屏幕
sh ui/tests/run.sh 你的程序

# 放进界面里看效果
PHOTON_CORE=你的程序 ui/PhotonTray.app/Contents/MacOS/PhotonTray
```

协议的不兼容改动会提高 `protocol`。增加可选字段不会，所以请忽略不认识的内容。
