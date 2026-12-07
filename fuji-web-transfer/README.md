# 富士相机网页传图工具

浏览器里通过 WebUSB 直连富士相机，浏览缩略图、选择照片、下载到本地。照片不经过任何服务器，全部在本地内存中流转。

已在 **FUJIFILM X-E5（固件 1.12）+ macOS + Chrome** 上实测通过，能正常列出并下载整卡照片。

## 使用前提

**浏览器**：桌面版 Chrome / Edge，或 Android 版 Chrome。
Safari、Firefox 都没有实现 WebUSB，iPhone 上用不了。

**访问方式**：必须是 `https://` 或 `localhost`。直接双击打开 `file://` 会被浏览器拦掉 WebUSB。

```bash
cd fuji-web-transfer
python3 -m http.server 8765
# 然后浏览器打开 http://localhost:8765
```

## 相机设置（最关键的一步）

1. `MENU → 网络/USB 设置 → 连接模式` → **USB CARD READER**
2. `MENU → 网络/USB 设置 → USB 电源/通讯设置` → **自动**
3. **改完必须拔线重插** —— 连接模式是插线那一刻协商的，不拔不生效

### 为什么必须是 CARD READER

X-E5 实测两种模式的能力差异：

| | USB RAW CONV./BACKUP RESTORE | USB CARD READER |
|---|---|---|
| 相机报告的操作数 | 20 项 | 25 项 |
| `GetPartialObject` | 不支持 | 支持 |
| `GetObjectHandles` 结果 | 恒为 0 个对象 | 正常返回 |
| 能否传图 | **不能** | 能 |

RAW CONV. 模式虽然也报"支持 GetObjectHandles"，但返回空列表——它是给 X RAW Studio 做机内 RAW 转换、给 TETHER APP 做备份还原用的，不开放文件系统。

第 2 项 `USB 电源/通讯设置` 是第五代机身（X-T5、X-E5、X100VI 等）才有的。选成「电源开/通讯关」时相机只取电不通讯，浏览器连设备都看不到。

**线材**：必须是能传数据的线。附赠的充电线经常只有电源针脚。

## 操作

1. 点右上角「连接相机」→ 浏览器弹出设备选择框 → 选中你的富士
2. 自动遍历存储卡目录树，读取全部元数据（底部实时显示进度）
3. 缩略图随滚动加载
4. 点卡片选中，或「全选」；顶部两个下拉框可按照片 / RAW / 视频筛选，并按时间、大小、名称排序（筛选与排序叠加生效）
5. **双击卡片看大图** —— 立刻显示已缓存的缩略图，同时后台加载原图并显示百分比进度。右侧是竖向缩略图条，点任意一张即可跳转；滚轮、方向键、`Esc` 关闭。RAW 和视频只显示缩略图（浏览器无法解码 RAF）
6. 点「下载选中」——支持目录选择器的浏览器会让你先选一个文件夹，之后逐张写入；否则每张单独弹下载。进度条显示已下载 / 总字节和实时速率

大图预览的翻页与标记：

| 操作 | 效果 |
|---|---|
| 右侧缩略图条 | 点击跳转，当前项红色描边，已标记项右上角红点 |
| 鼠标滚轮 | 上/下切换（170ms 节流） |
| `↑ ↓ ← →` | 切换 |
| **`空格`** 或右上角「加入下载」 | 标记 / 取消当前这张 |
| `Esc` / 点空白处 / 右上角 × | 关闭 |

翻页范围是**当前筛选结果**——先按「仅 RAW」筛选再双击，就只会在 RAW 之间翻。

大图里的标记会直接同步到网格和「下载选中」，所以典型用法是：双击进大图 → 滚轮翻页、看到想要的按空格 → `Esc` 退出 → 点「下载选中」，一次拷走。底部信息栏会实时显示已标记数量。

底部「诊断日志」可以展开，里面记录了每条 PTP 命令的操作码、事务号、响应码和耗时，带「复制」「清空」按钮。连不上时先看它，或者把内容复制出来排查。

## 配方模式

连上相机后会自动判别当前 USB 模式：

| 判据 | 模式 | 进入 |
|---|---|---|
| 支持 `GetPartialObject (0x101B)` | USB CARD READER | 相册（传图） |
| 不支持 `0x101B` | USB RAW CONV./BACKUP RESTORE | 配方页（C1–C7） |

配方页会扫描 C1–C7 并列出每个槽位的全部参数。点「导入配方」，把社交平台上的文案粘进去：

```
胶片模拟：ETERNA BLEACH BYPASS
白平衡：5200K  R+1 B+1
色彩效果：关
色彩：+1
色调曲线：H-1.5  S-1
动态范围：DR400
彩色fx蓝色：弱
锐度：0
```

点「识别」→ 选槽位 → 「覆盖写入」。解析器只认「参数：值」的行，后面的风格描述自动跳过。

**只写文案里出现的字段**，没提到的参数保持相机原值。写入前会备份原槽位，底栏「还原 Cx」可以写回去。任何一项被拒或回读不一致都会列出具体参数名。

几个编码细节（踩过的坑）：

- 彩色铬效果 / 彩色铬效果蓝 / 平滑肌肤 的值是 **1 起始**（1=关 2=弱 3=强），写 0 会被拒
- 颗粒是 **1–5 扁平枚举**（1=关 2=弱小 3=强小 4=弱大 5=强大）
- 写入必须按相机的固定顺序，白平衡之后紧跟色温，再写 R/B 偏移
- 写动态范围前会补 `0xD191 = 0`（D-Range 优先关闭），否则相机拒绝
- DR400 需要相机 ISO ≥ 800

## 外观与屏幕适配

配色跟鸿蒙版一致，跟随系统深/浅色自动切换：

- **亮色**：白底 + 顶部蓝色晕染
- **暗色**：深灰底 + 浅灰点缀

界面用半透明玻璃面板（`backdrop-filter`）和圆角卡片，背景是两层径向渐变叠加出来的光感。

启动时会读 `devicePixelRatio` 和视口宽度，分三档：

| 判据 | 布局 |
|---|---|
| 宽度 ≤ 640 | 手机：顶栏收紧、网格三列、浮动玻璃底栏、筛选改为底部面板 |
| 宽度 ≤ 1100 且指针为粗指针 | 平板 |
| 其余 | 桌面：顶部工具栏 |

`devicePixelRatio` 用来把描边压到 1 个物理像素（`--hairline`），高分屏上边框不会发虚。手机上门卡片右上角有 ⤢ 按钮直接进大图，不依赖双击。

## 已知限制

**只读**。不写入、不删除、不格式化。所有操作都是 PTP 的读取类命令。

**macOS 的接口独占**。第一次连接常会失败一次，报 `Unable to claim interface`。处理顺序：`Cmd+Q` 完全退出 Chrome（不是关标签页）→ 拔插相机 → 重开 Chrome。工具内置了一次"释放残留占用再重试"，能兜住一部分情况。

**一次只连一台相机**。X RAW Studio、图像捕捉、FilmKit 网页版占着相机时，这里会连不上。

**缩略图可能缺失**。`GetThumb` 不是所有文件都有（尤其视频和 RAW），拿不到就显示占位图标，不影响下载。

**速度**。走 PTP 分块读取，每块 1 MB，比读卡器慢。传几十张 JPEG 没问题，搬整张卡还是建议拔卡。

**只在 X-E5 上验证过**。其他第五代机身（X-T5、X-H2、X100VI、X-M5 等）理论上通用，但各机身的 `OperationsSupported` 和目录结构可能有差异。日志里的「相机报告支持 N 项操作」是最快的自查手段。

## 实现说明

协议层参考 [filmkit](https://github.com/eggricesoy/filmkit)（MIT）的 PTP 容器打包与 WebUSB 传输实现；照片枚举、缩略图、分块下载按 ISO 15740 自行实现。

用到的 PTP 操作：

| 操作码 | 名称 | 用途 |
|---|---|---|
| 0x1002 | OpenSession | 建立 PTP 会话 |
| 0x1004 | GetStorageIDs | 列出存储卡 |
| 0x1005 | GetStorageInfo | 容量、剩余空间、存储描述 |
| 0x1007 | GetObjectHandles | 列出目录下的对象句柄 |
| 0x1008 | GetObjectInfo | 读文件名 / 大小 / 尺寸 / 拍摄时间 |
| 0x100A | GetThumb | 取缩略图 |
| 0x101B | GetPartialObject | 分块下载（1 MB/块） |
| 0x1009 | GetObject | 整体下载（相机不支持分块时的退路） |

### 踩过的坑（真机调试记录）

这些都是实测撞出来的，不是理论推演：

**① `claimInterface` 返回 Promise，必须 await。**
它是同步返回、异步生效的。漏掉 await 会导致接口实际没占用，后续 `selectAlternateInterface` 报 `has not been claimed`，而 Promise 的拒绝又不会同步抛异常，`try/catch` 完全接不住——日志显示"成功"，实际全错。

**② claim 之后不能立刻 select。**
Chrome 的接口状态机还没稳定，会抛 `An operation that changes interface state is in progress`。需要退避重试（60/120/180ms…），实测第 1–2 次就能成功。

**③ `interfaceClass` 在 `USBAlternateInterface` 上，不在 `USBInterface` 上。**
从 `intf.interfaceClass` 读永远是 `undefined`，要从 `intf.alternate.interfaceClass` 读。

**④ `OpenSession` 必须是会话里的第一个事务。**
事务号从 1 开始。如果先发 `GetDeviceInfo` 占掉 tid=1，`OpenSession` 变成 tid=2，相机会回 `0x2006 ParameterNotSupported`。

**⑤ `GetStorageIDs` 可能返回多块存储。**
X-E5 在 RAW CONV. 模式下报 2 块（一块是空的内部存储），CARD READER 模式下报 1 块。只查第一块会误判为"卡是空的"。

**⑥ 不能指望 `ParentObjectHandle=0xFFFFFFFF` 递归。**
MTP 规范里这个值是"所有对象"，但富士不实现递归语义，只返回根目录的直接子项（就一个 `DCIM`）。必须手动广度优先遍历：列目录 → 遇到 Association(0x3001) 入队 → 直到没有子目录。

**⑦ `PTPObjectInfo` 是 packed 结构。**
`ThumbCompressedSize` 在偏移 **14** 而不是 16。按对齐结构读会整体错位 2 字节，文件名全乱码。

**⑧ `GetStorageInfo` 的容量字段是 UINT64。**
按 32 位读会得到荒谬的数字。另外 `FreeSpaceInImages` 可能返回 `0xFFFFFFFF` 作为"未知"的哨兵值。

**⑨ PTP 事务必须严格串行。**
用 `SerialQueue` 把所有命令排成一条链。并发发命令会让事务 ID 错乱，之后所有响应都对不上号。

**⑩ 页面刷新会留下未关闭的会话。**
再次连接时 `OpenSession` 返回 `0x201E SessionAlreadyOpen`，此时要先 `CloseSession` 再彻底重置 USB（release → close → open → claim），否则事务号是错位的，重试也没用。

## 想改的话

单文件，没有构建步骤，改完刷新即可。几个常用调整点：

- `PART_CHUNK`（默认 1 MB）：相机不稳就调小到 256 KB
- `READ_CHUNK`（默认 64 KB）：WebUSB 单次 bulk IN 长度。macOS 上对大请求容易静默失败，别调太大
- `FORMAT` 表：补你自己机身的 RAW 格式码
