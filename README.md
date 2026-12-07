# 富士相机 USB 工具

用 USB 直连富士相机（X-Processor 5 机身）的两个独立实现，共用同一套 PTP 协议结论。

| 目录 | 形态 | 能力 |
|---|---|---|
| [`fuji-harmony/`](fuji-harmony/README.md) | 鸿蒙原生 App（ArkTS / DevEco） | 传图 + 胶片模拟配方读写 |
| [`fuji-web-transfer/`](fuji-web-transfer/README.md) | 单文件网页（WebUSB） | 浏览器里直接传图，免安装 |

## 核心结论：两种连接模式互斥

富士的「连接模式」不是随便选的，它决定了相机开放哪些能力：

| | `USB CARD READER` | `USB RAW CONV./BACKUP RESTORE` |
|---|---|---|
| 上报的操作数 | 25 项 | 20 项 |
| `GetObjectHandles` | 正常列文件 | 恒返回 0 个对象 |
| `GetPartialObject` | 支持 | 不支持 |
| 私有属性 `0xD18C–0xD1A5` | — | 可读可写 |

所以传图必须用 CARD READER，读写配方必须用 RAW CONV.，改完要拔线重插才生效。

鸿蒙版会读 `OperationsSupported` 里的 `0x101B` 自动判别，分流到相册页或配方页。

## 配方

配方不是文件格式，就是相机的 24 个私有属性（`0xD18E–0xD1A5`）：

- `0xD192` 胶片模拟、`0xD199` 白平衡、`0xD190` 动态范围
- `0xD19D/0xD19E/0xD19F/0xD1A0/0xD1A2` 高光/阴影/色彩/锐度/清晰度，都是 ×10 有符号
- `0xD195` 颗粒、`0xD196/0xD197/0xD198` 彩色铬/彩色铬蓝/平滑肌肤，**值是 1 起始**

写入必须按相机的固定顺序（白平衡之后紧跟色温，再写 R/B 偏移），写动态范围前还要先关掉 D-Range 优先。

鸿蒙版支持直接粘贴社交平台上的配方文案，自动识别字段并覆盖写入指定槽位。

## 踩过的坑

两个项目的 README 里各有一节，记录调试中撞出来的十几个协议细节——`OpenSession` 事务号、`claimInterface` 必须 await、`PTPObjectInfo` 是 packed 结构、富士不支持 `0xFFFFFFFF` 递归遍历、效果类属性 1 起始等等。

## 免责

非官方工具，与富士胶片无关联。写相机设置存在风险，鸿蒙版的写入流程会先备份原槽位并支持还原，但仍建议先在 C7 这类不常用的槽位上试。
