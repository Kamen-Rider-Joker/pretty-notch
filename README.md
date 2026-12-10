# Pretty Notch

一个为 macOS 刘海屏打造的原生 SwiftUI 状态与音乐面板。鼠标移到屏幕顶部中央，黑色岛屿从刘海自然展开；收起后只留下两翼的实时状态，常驻菜单栏。

![Pretty Notch 展开预览](Screenshots/preview.png)

> 上图为运行窗口截图与桌面背景的合成预览；原始窗口渲染见 [Screenshots/expanded.png](Screenshots/expanded.png)，顶部肩部细节见 [Screenshots/seam-detail.png](Screenshots/seam-detail.png)。菜单栏拥挤时的收起/恢复过渡见 [Screenshots/crowding-animation.gif](Screenshots/crowding-animation.gif)。

![设置窗口](Screenshots/settings.png)

## 功能

- **刘海悬浮展开**：鼠标进入刘海热区后自动展开，离开后收起。
- **换歌提示**：切歌（下一首 / 上一首，或播放器自动续播）时，收起态会向下轻微展开 34 pt，显示新歌的歌名与歌手，2.6 秒后自动收回；面板已经展开、鼠标停在刘海上、或菜单栏拥挤让位时不触发。
- **流畅动画**：窗口尺寸使用自写的弹簧积分器（120 Hz，仅动画期间运行），SwiftUI 内容使用 spring 过渡；刘海轮廓在动画中连续变形，而不是两张图交叉淡入。
- **实时性能监控**：CPU、GPU、统一内存占用，附 32 个采样点的趋势线；趋势图可在设置里切换成按占比填充的环形图。
- **局域网 IP 常显**：展开面板右下角显示当前主网卡的 IPv4（优先 Wi‑Fi / 以太网，VPN 隧道排最后），点击即可复制；断网时显示“IP 未连接”。
- **灵动岛式音乐卡片**：显示封面（无封面时自动生成渐变占位）、标题、歌手/专辑、进度、动态波形（柱状 / 点阵 / 霓虹 / 对称 / 细线 / 电平，可在设置中切换），并提供上一首 / 播放暂停 / 下一首。
- **收起态四指标**：左右各两行，排版对称。左翼薄荷点 CPU、长春花点 GPU；右翼桃点内存、紫点下载速度（下行字节差分，不含上传）。右下那行可在设置里换成输入法 / 时钟 / 局域网 IP。收起态播放歌曲时，左翼只显示 24 pt 圆形封面（播放时 16 秒转一圈，暂停即停在当前角度）、右翼让位给整块音乐波形；停止播放后恢复 CPU/GPU 与内存/网速四指标。展开后四指标始终保留在岛的两侧上沿，不会因为面板展开而消失。展开面板不再显示空的音乐区，高度从 376 收紧到 234，只保留系统指标。
- **同步歌词**：按歌名/歌手在线匹配同步歌词，在卡片中显示当前一句；QQ 音乐曲目优先使用 QQ 音乐歌词接口，其它播放器使用 LRCLIB。可在设置中关闭。
- **20 款菜单栏图标**：全部来自 SF Symbols，可在设置窗口或菜单栏子菜单中即时切换，并持久化。
- **低功耗设计**：后台串行队列采样、媒体读取走内置适配器的常驻事件流、收起时迷你波形由 Core Animation 在渲染服务器插值、尊重“减弱动态效果”辅助功能设置。
- **菜单栏拥挤时自动让位**：读取前台 App 菜单和右侧状态项的实际占位；状态持续 1 秒后才响应，避免菜单栏短暂变化造成闪烁。空间不足时收起状态向刘海中心缩短、两翼内容淡出，只留下原生刘海；空间恢复后反向伸长。首次使用需在设置中授权辅助功能。
- **原生设置窗口**：悬停行为、菜单栏（图标与拥挤让位）、音乐与歌词、采样频率、关于；两列卡片各按内容高度排布，不留空白。

## 环境

- macOS 14.0 或更高版本
- Xcode 16 或更高版本（工程使用 Xcode 16+ 的可同步源码目录格式）
- 已在 macOS 27.2 / Xcode 27.2 / Apple M5 Pro（1800 × 1169 pt，刘海 220 × 38 pt）上验证

## 构建与运行

```bash
# Debug 构建
make build

# 直接启动
make run

# Release 构建（ad-hoc 签名，位于 build-release）
make release

# 生成可分发的 zip（dist/PrettyNotch-1.4-macOS.zip）
make dist
```

也可以直接打开 `PrettyNotch.xcodeproj`，选择 `PrettyNotch` scheme 后运行。应用是 `LSUIElement`（无 Dock 图标），启动后请查看菜单栏右侧的声波图标。

- 默认悬停自动展开；指针需在刘海上停留 0.3 秒才触发（设置 › 行为 › 悬停延迟 可调 0–0.65 秒），拖拽窗口/文件经过顶部时不触发。
- 菜单栏菜单也可以“展开面板 / 收起面板”，展开后指针离开即收起。
- 设置窗口中的“菜单栏”区域提供全部 20 个图标选项卡。

可用图标：声波、音符、星光、闪电、月夜、日光、云朵、心形、叶子、火焰、水滴、命令键、光盘、电台、节拍器、仪表、空气、光圈、芯片、速度表。

## 音乐来源与权限

macOS 15.4 起，系统收紧了私有 MediaRemote 框架：只有 Apple 签名或持有私有 entitlement 的进程才能读取全局 Now Playing 信息。本项目按以下顺序读取：

1. **内置 MediaRemoteAdapter（默认）**：随 App 打包的 Perl 脚本 + 私有框架，通过系统自带的 `/usr/bin/perl` 加载 MediaRemote。适用于 macOS 14+，支持 QQ 音乐、Music、Spotify、浏览器等所有向系统注册 Now Playing 的播放器，不依赖自动化或辅助功能授权。
2. **macOS 14.x 直接 MediaRemote**：适配器不可用时回退，可取得系统级封面。
3. **Apple Events 自动化**：适配器不可用时读取 Music、Spotify、QuickTime Player。
4. **QQ 音乐辅助功能**：适配器不可用时读取其播放控制栏；需要辅助功能权限，并保持可访问窗口。

使用内置适配器时不会弹出自动化提示。只有回退到 Apple Events 时，首次读取播放状态才会请求一次授权；如果误点了“不允许”，请在：

**系统设置 › 隐私与安全性 › 自动化 › Pretty Notch**

中重新开启，或在应用设置中点击“重新请求”。QQ 音乐的辅助功能回退与“菜单栏拥挤时隐藏”共用辅助功能权限。

无封面时，应用会根据曲目信息生成稳定的渐变色调，因此不同歌曲仍然有自己的“岛”配色。适配器路径默认不拉取封面二进制，以降低每轮 JSON 体积。

QQ 音乐由内置适配器读取，即使主窗口关闭也能显示当前歌曲；没有封面时使用占位封面。

### 歌词

“显示歌词”默认开启：QQ 音乐曲目优先请求 QQ 音乐歌词接口，其它播放器请求 LRCLIB；用歌名、歌手匹配，并用本地时长筛选最佳同步歌词，在音乐卡中显示当前一句。未匹配到歌词时不显示。仅发送歌名和歌手，不上报其他数据。

![QQ 音乐同步歌词](Screenshots/lyrics.png)

![QQ 音乐读取效果](Screenshots/qq-music.png)

内置适配器来自 [ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter)（MIT License），仅作为资源打包，不链接进应用。

## 辅助功能权限

“菜单栏拥挤时隐藏”需要辅助功能权限，用来读取其它 App 菜单与状态项的边界。首次启用时，在设置窗口的行为区域点击“去授权”，或前往：

**系统设置 › 隐私与安全性 › 辅助功能 › Pretty Notch**

勾选后，应用每 1.5 秒轻量检查一次菜单栏；前台 App 切换时会立即复查。未授权时该功能不生效，面板保持原样显示。

## 性能设计

- **CPU / 内存**：直接读取 Mach host statistics，无子进程、无 shell 调用；默认每 2 秒采样一次，可在设置中改为 1 / 2 / 3 / 5 秒。
- **GPU**：读取 IOAccelerator 的 `PerformanceStatistics`，不向 Metal 提交任何工作。
- **音乐**：内置适配器保持一个常驻 `stream` 进程，系统 Now Playing 变化时推送更新；20 秒看门狗只做低频兜底读取。不再每 4 秒启动 Perl。
- **动画**：弹簧计时器只在窗口尺寸变化时运行；波形与旋转封面都由 Core Animation 在渲染服务器插值，展开和收起状态都不逐帧重建 SwiftUI；播放进度仅在展开时创建。
- **事件驱动而非轮询**：指针跟踪用全局 `mouseMoved` 监听代替原来的 10 Hz 定时器，停留展开与移开收起改由一次性定时器触发；显卡利用率缓存 `IOAccelerator` 服务并只取单个属性；媒体流看门狗从 20 秒放宽到 120 秒；菜单栏拥挤检测从 1.5 秒放宽到 4.5 秒（切换前台 App 时仍会立即重测）；屏幕休眠时暂停指标采样。Release 版在 M5 Pro 上实测收起空闲约 0.0–0.1% CPU、0 唤醒轮询，展开约 1–2% CPU（开启歌词）。
- **菜单栏空间**：仅在开启“拥挤时隐藏”时每 1.5 秒读取一次 Accessibility 元素边界，并给 AX 查询设置 0.5 秒超时；不截图、不轮询像素。关闭该功能后计时器停止，前台 App 切换时立即复查。
- **辅助功能**：系统开启“减弱动态效果”时，窗口直接切换、波形停止循环动画、SwiftUI 过渡关闭。
- **网络地址**：直接调用 `getifaddrs` 读取接口地址，不启动 `ipconfig` 子进程；最多每 5 秒随采样刷新一次，接口按 en → bridge → 其它 → VPN 排序，排除 AirDrop 等临时链路。
- **网络**：仅在开启歌词且曲目变化时向歌词服务（LRCLIB 或 QQ 音乐歌词接口）发送歌名和歌手；时长只在本地用于筛选。结果缓存在内存，不上报其他数据。

## 项目结构

```text
Sources/
├── App/          # @main、AppDelegate、AppModel、Debug 预览夹具
├── Core/         # 刘海布局、硬件信息、网络地址、指标模型、设计 token、20 款图标
├── Services/     # 系统监控、Now Playing、MediaRemoteAdapter、歌词、播放器适配
├── Windows/      # NSPanel、弹簧窗口控制器、设置窗口
├── MenuBar/      # NSStatusItem 与 20 图标子菜单
├── Views/        # 岛屿形状、指标卡、音乐卡、设置界面
└── Resources/    # Assets.xcassets / AppIcon / MediaRemoteAdapter 脚本与二进制
Config/Info.plist
PrettyNotch.xcodeproj
Scripts/          # App Icon 生成脚本
```

## 设计说明

- 岛屿是一条与屏幕顶端贴合的连续 `Shape`：收起时是 38 pt 高的窄条，展开为 660 × 376 的面板；展开时顶部两角通过 18 pt 的凹形肩部圆滑接入屏幕边缘，底部两角为圆角；物理刘海作为中心缺口与黑色表面自然融合。
- 外层面板使用严格的 `#000000` 纯黑填充，与硬件刘海一致，不做渐变或环境色叠加。
- 面板不使用窗口投影，也没有透明留白，鼠标命中区域与可见岛屿完全一致。
- 面板是 `NSPanel` + `.nonactivatingPanel`，悬浮在菜单栏之上，不抢当前应用焦点。托管视图重写了 `acceptsFirstMouse`，所以第一次点击播放按钮就有效，而不是先激活窗口。
- 三级信息层级：菜单栏图标 → 收起时的刘海两翼 → 悬停展开的完整面板。保持“一眼可读”的工具节奏。
- 菜单栏空间不足时，先等待 1 秒确认状态稳定，再由同一弹簧积分器把窗口宽度从 370 pt 收到 220 pt 刘海宽度；两翼内容随剩余宽度淡出，收稳后窗口才真正退出屏幕，不保留透明命中层。恢复时也延迟 1 秒后反向伸长。悬停计时仍在运行，所以原生刘海仍可唤出完整面板。
- 收起条底部 R 角为 14 pt，与硬件刘海一致；展开过程中平滑过渡到 30 pt 面板圆角。

## 开发辅助

Debug 构建支持从命令行生成窗口截图（不影响 Release）：

```bash
# 展开状态，带演示曲目
./build/Build/Products/Debug/PrettyNotch.app/Contents/MacOS/PrettyNotch \
  --snapshot "$PWD/Screenshots/expanded.png" --expanded --demo-track --quit-after-snapshot

# 设置窗口
./build/Build/Products/Debug/PrettyNotch.app/Contents/MacOS/PrettyNotch \
  --snapshot-settings "$PWD/Screenshots/settings.png" --quit-after-snapshot
```

## 已知限制

- MediaRemote 是私有 API，且内置适配器通过 `/usr/bin/perl` 加载私有框架，不适用于 Mac App Store；本项目面向本地自用与开源分发。
- 内置适配器只能读取向系统注册了 Now Playing 的播放器；未注册的播放器需要播放器自身提供脚本/辅助功能接口。QQ 音乐已通过适配器支持，适配器失败时才回退到辅助功能读取。
- 应用没有做公证。Release 构建使用 ad-hoc 签名，首次打开可能需要在 Finder 中右键 → 打开。
- 在线歌词依赖 LRCLIB / QQ 音乐歌词接口；部分现场版或冷门曲目可能匹配不到，或时间轴与当前版本有偏差，可在设置中关闭。QQ 音乐歌词接口若变更，应用会回退到 LRCLIB。
- 仅在单刘海屏 + 外接屏环境验证；多屏切换会重新计算刘海位置，但更复杂的拓扑（合盖、竖屏）仍建议实测。
