# PhotonCore

默认 Core，面向普通的 Mac。只使用系统自带的框架，不需要管理员权限。

```sh
sh build.sh
../build/PhotonCore --once    # 打印一份原始读数
../build/PhotonCore --serve   # 与界面通信，协议见 ../PROTOCOL.md
```

| 内容 | 来源 |
| --- | --- |
| 核心分组 | `hw.nperflevels`、`hw.perflevelN.*`；顺序参考设备树中的 `cluster-type`。都在 `Sampler.m` 的 `coreClusters` 里 |
| 核心负载 | Mach 的处理器计数 |
| 整机功率 | 电源控制器的 `PowerTelemetryData.SystemLoad`；没有时，用电池供电的 Mac 取电池放电功率 |
| 剩余和充满时间 | macOS 自己的估计 |
| 性能模式 | 只读：是否为系统低电量模式 |
| 屏幕颜色 | 可切换：主屏自带的描述文件，或 sRGB |

没有的读数不会显示，也不会用估计值代替。
