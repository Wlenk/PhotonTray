# PhotonTray

macOS 菜单栏上的功耗、处理器和设备控制面板。界面与设备分开：换一台设备只需要换一个 Core。

*A macOS menu bar panel for power, processor and device controls. The interface knows no device: a core program describes modules, levels and core clusters as JSON, and any device can bring its own.*

![面板：功耗、处理器、刷新率和各个模块](docs/panel.png)

<p align="center"><img src="docs/menubar.png" width="332" alt="菜单栏图标，浅色与深色"></p>

图中是一台平板的 Core 描述出来的面板，数值为示例。模块由 Core 决定，普通 Mac 上的默认 Core 只显示它能读到和能控制的内容。

```
┌──────────────┐   一行一个 JSON    ┌──────────────┐
│ PhotonTrayUI │ ◀───────────────▶ │     Core     │ ◀──▶ 设备
│   只管显示    │                    │  挡位、读数、  │
│              │                    │  核心分组、文字 │
└──────────────┘                    └──────────────┘
```

| 目录 | 内容 |
| --- | --- |
| `core/` | 默认 Core，面向普通的 Mac |
| `ui/` | 界面，子模块 [PhotonTrayUI](https://github.com/Wlenk/PhotonTrayUI) |
| [`PROTOCOL.md`](PROTOCOL.md) | **对接协议：怎样为自己的设备写 Core** |
| `examples/` | 两个最小的 Core |

## 下载

每次提交都会在 [Actions](https://github.com/Wlenk/PhotonTray/actions) 里编译出同时支持 Apple 芯片和 Intel 的 `PhotonTray-macos-universal.zip`；`v` 开头的标签会把它放到 [Releases](https://github.com/Wlenk/PhotonTray/releases)。

应用没有苹果开发者证书。首次打开被拦下时，到“系统设置 → 隐私与安全性”底部选择“仍要打开”。Intel 版本只验证过编译，没有实机测试过。

## 构建

需要 macOS 26 或更新的系统和命令行工具。

```sh
git clone --recursive https://github.com/Wlenk/PhotonTray.git
cd PhotonTray
PHOTON_CORE_BUILD_SCRIPT=core/build.sh sh ui/build-mac.sh
open ui/PhotonTray.app
```

检查：

```sh
sh core/build.sh
sh ui/tests/run.sh build/PhotonCore
```

## 参与

- 支持新的设备：照 [`PROTOCOL.md`](PROTOCOL.md) 写一个 Core，可以放在自己的仓库里。
- 改进普通 Mac 上的读数和控制：`core/`。
- 改进外观和动画：到 [PhotonTrayUI](https://github.com/Wlenk/PhotonTrayUI)。那里有不需要设备的示例数据。

## 许可

[GNU AGPL v3](LICENSE)。
