# Fconnect · 鸿蒙版

富士相机 USB 传图与胶片配方工具。

富士相机 USB 直连传图的 HarmonyOS 原生应用。协议层与网页版完全一致，用 ArkTS 重写。

## 为什么不是套壳

网页版依赖 WebUSB，而 **ArkWeb 不支持 WebUSB**。理论上可以用 `javaScriptProxy` 把 `usbManager` 桥给 H5 做 polyfill，但实测不可行：

- `runJavaScript` 不支持传对象，只能传字符串
- **异步方法拿不到返回值**，`transferIn` 这种必须回传数据的调用没法实现
- 官方明确说大文件不要走 JSBridge 传 Base64

而一次 `transferIn` 要回传最多 64 KB 二进制，一张 RAF 就是几十 MB、几百次往返。所以直接原生重写。

## 导入步骤

1. DevEco Studio 5.0 及以上，`File → Open` 选择 `fuji-harmony` 目录
2. 首次打开会提示同步，等 `hvigor` 同步完成
3. 菜单 `File → Project Structure → Signing Configs`，勾选 **Automatically generate signature**（需要登录华为账号）
4. 手机开启开发者模式和 USB 调试，连上电脑
5. 点运行

如果同步后 `build-profile.json5` 里的 `signingConfigs` 还是空的，说明签名没生成，第 3 步没做成。

## 相机设置

和网页版一样，两项必须对：

1. `MENU → 网络/USB 设置 → 连接模式` → **USB CARD READER**
2. `MENU → 网络/USB 设置 → USB 电源/通讯设置` → **自动**
3. 改完**拔线重插**，模式是插线那一刻协商的

用 `USB RAW CONV./BACKUP RESTORE` 模式会连上但列不出文件——那个模式不开放文件系统。

## 连接模式自动分流

连上相机后先读 `OperationsSupported` 判断模式，然后自动进入对应页面：

| 判别依据 | 模式 | 进入 |
|---|---|---|
| 支持 `GetPartialObject (0x101B)` | USB CARD READER | 相册（传图） |
| 不支持 `0x101B` | USB RAW CONV./BACKUP RESTORE | 配方页（读 C1–C7） |

实测依据（X-E5 固件 1.12）：CARD READER 报 25 项操作且带 `0x101B`，RAW CONV. 报 20 项且没有。
配方模式会再补一次 `GetDevicePropValue(0xD18C)` 探测，读不到就明确报错而不是进空白页。

## 配方导入

配方页底部「导入」→ 粘贴社交平台上的文案 → 「识别」→ 选槽位 → 「覆盖写入 Cx」。

解析器只认「参数：值」的行，正文段落自动跳过。支持的字段与写法：

| 文案 | 属性 | 说明 |
|---|---|---|
| 胶片模拟：ETERNA BLEACH BYPASS | `0xD192` | 认中英文别名（EB / 漂白 / 经典负片 / CN / ACROS…） |
| 白平衡：5200K R+1 B+1 | `0xD199` + `0xD19C` + `0xD19A/B` | 带 K 走色温，否则认自动/日光/阴天/荧光… |
| 色调曲线：H-1.5 S-1 | `0xD19D` / `0xD19E` | ×10 有符号 |
| 动态范围：DR400 | `0xD190` | 只接受 100/200/400 |
| 色彩效果 / 彩色fx蓝色 | `0xD196` / `0xD197` | 关/弱/强，**属性值是 1 起始**（1/2/3） |
| 色彩 / 锐度 / 清晰度 | `0xD19F` / `0xD1A0` / `0xD1A2` | ×10 |
| 颗粒 | `0xD195` | 关 / 弱·小 / 强·小 / 弱·大 / 强·大，**1–5 扁平枚举** |
| 降噪 | `0xD1A1` | 走富士私有编码（-4…+4 → 0x8000…0x5000） |

**只写文案里出现的字段**，没提到的参数保持相机原值 —— 这样「只改色调曲线」这类局部配方不会冲掉别的设置。

写入顺序必须按相机的固定序列（不是简单升序）：`D190 → D192 → D195 → D196 → D197 → D198 → D199 → D19C → D19A → D19B → D19D…`。
白平衡之后必须紧跟色温，再写 R/B 偏移。写动态范围时还会补一个 `0xD191 = 0`（D-Range 优先关闭），否则相机拒绝设置 DR。

写入流程：备份原槽位 → 选槽 → 写名称 → 按序逐项写 → 回读校验。失败或回读不一致会列出具体参数名，底栏「还原 Cx」可以把备份写回去。

## 界面

四个视图用状态机切换：`connect → loading → gallery`，预览和导出是叠加层。

- **配色跟随系统深/浅色**，应用内不提供开关。`EntryAbility` 监听 `environment` 事件，把结果写进 `AppStorage`，页面用 `@StorageProp('isDark')` 响应
- **底栏是浮动玻璃胶囊**（高 48，左右各 18 留白），上滑隐藏、下滑回来；**一旦有选中项就常驻**，不再跟随滑动
- 底栏中间显示「已选择 N 张，总大小」，筛选与导出在两端
- 隐藏时会把底栏组件从树上摘掉（`barGone`），否则 `backgroundBlurStyle` 的材质层会留下一条半透明残影
- 系统栏只在 `EntryAbility` 里设置一次（状态栏/导航条都透明）。页面里不要再设 `navigationBarColor`，否则会在底部刷出一条不透明色带
- **导出不再单独开页**，改为全屏模糊遮罩 + 居中玻璃卡片：线性进度条、已下载/总字节、实时速率（400ms 采样 + 指数平滑）、当前文件名。导出期间相册仍在底层，只是被压住
- 网格用 `contentEndOffset` 给底部留滚动余量，而不是给 List 加 `padding` —— 后者会在视口内切出一条死区，看起来像"没铺满"

## 代码结构

```
entry/src/main/ets/
├── entryability/EntryAbility.ets    入口、沉浸式、系统配色监听
├── common/Theme.ets                 双主题色板（含玻璃令牌）
├── pages/Index.ets                  ArkUI 界面（连接 / 加载 / 相册 / 预览 / 导出）
└── model/
    ├── Types.ets                    共享类型
    ├── Ptp.ets                      PTP 常量、容器打包解析、游标读取器
    ├── UsbLink.ets                  usbManager 传输层
    └── FujiSession.ets              PTP 会话、递归遍历、下载
```

四个 model 文件与网页版的对应关系：

| 鸿蒙 | 网页版 | 说明 |
|---|---|---|
| `Ptp.ets` | 内联的容器函数 + `Reader` | 逐行对应 |
| `UsbLink.ets` | `USBLink` 类 | 把 WebUSB 换成 usbManager |
| `FujiSession.ets` | `FujiSession` 类 | 逐行对应 |
| `Index.ets` | 网格 + 灯箱 + 日志 | ArkUI 重写 |

## 已经踩过并规避的坑

网页版调试时撞出来的问题，这里都直接写对了：

- `OpenSession` 必须是会话第一个事务，事务号从 1 开始（`tryOpen` 里每次 `resetTransaction`）
- `claimInterface` 之后**必须**调 `setInterface`，否则 `bulkTransfer` 一律返回 -1
- `interfaceClass` 在鸿蒙里叫 `clazz`
- 端点方向：`direction === 1` 是 IN，`0` 是 OUT
- `GetStorageIDs` 可能返回多块存储，自动遍历找有内容的那块
- 富士不支持 `ParentObjectHandle = 0xFFFFFFFF` 递归，必须手动 BFS 遍历目录树
- `PTPObjectInfo` 是 packed 结构，`ThumbCompressedSize` 在偏移 14
- `GetStorageInfo` 的容量是 UINT64
- PTP 事务必须串行（`SerialQueue`）
- 页面重连会残留会话，`0x201E` 时先 `CloseSession` 再重连

## ⚠️ 未经真机验证的部分

**这个工程没有在真机上跑过。** 协议逻辑是从已验证的网页版照搬的，但鸿蒙特有的部分需要你实测：

| 待验证项 | 位置 | 如果出问题 |
|---|---|---|
| USB 权限是否够 | `module.json5` | 若 `getDevices()` 返回空，试着加 `ohos.permission.USB` |
| `bulkTransfer` 是否填充传入的 buffer | `UsbLink.read()` | 若读到的全是 0，改用返回值的 ArrayBuffer 方案 |
| `claimInterface` 第三个参数 | `UsbLink.connect()` | 传 `true` 是强制占用，被拒时试 `false` |
| PixelMap 解码大图 | `Index.decodeImage()` | 超大 JPEG 可能内存不足，加 `desiredSize` 缩放 |
| 文件写入沙箱 | `Index.downloadSelected()` | 路径在 `filesDir/photos/`，用文件管理器访问 |

真机上第一件事是点连接，然后看底部「诊断日志」：

```
系统报告 N 个 USB 设备
  设备 0: FUJIFILM X-E5 VID=0x4cb PID=0x313
已获得 USB 访问权限
设备管道已建立
找到 PTP 接口 0（class 6）
claimInterface 成功
setInterface 成功
→ op 0x1002 tid=1 p=[1]
  ← resp 0x2001 OK
相机报告支持 25 项操作
```

哪一行断了，问题就在那一层。`支持 25 项操作` 是 CARD READER 模式的标志（RAW CONV. 模式只有 20 项）。

## 与网页版的功能差异

| 功能 | 网页版 | 鸿蒙版 |
|---|---|---|
| 列卡 / 缩略图 | ✅ | ✅ |
| 大图预览 | ✅ 双击 | ✅ 长按 |
| 预览翻页 | ✅ 滚轮 / 方向键 | ✅ 上一张 / 下一张按钮 |
| 大图内标记 | ✅ 空格 | ✅ 右上角按钮 |
| 批量下载 | ✅ 目录选择器 | ✅ 存到应用沙箱 |
| 诊断日志 | ✅ 复制 / 清空 | ✅ 复制 / 清空 |

鸿蒙版的预览翻页做成了按钮而不是手势，因为大图区域的手势容易和系统返回手势冲突。如果实测不冲突，可以改成左右滑动。

## 后续可加

- 存到系统相册（`photoAccessHelper`，需要 `WRITE_IMAGEVIDEO` 权限）
- 用 `@ohos.file.picker` 让用户选保存目录
- 后台任务（`backgroundTaskManager`）保证切后台不断传
- 相机热插拔监听（`usbManager.on('usbDeviceChange')`）
