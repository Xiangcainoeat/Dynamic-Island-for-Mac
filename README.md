<div align="center">

# 灵动岛 for Mac

**Dynamic Island for Mac** · [English](README.en.md) · [下载安装](#下载安装) · [本地构建](#本地构建) · [项目来源](#项目来源)

在 Mac 屏幕顶部查词、听发音、翻剪贴板、看天气，也能从同一个地方开始录屏。

**[下载 Mac 安装包 · v1.3.6 · Apple 芯片](https://github.com/Xiangcainoeat/Dynamic-Island-for-Mac/releases/download/v1.3.6/Dynamic-Island-for-Mac-1.3.6-arm64.dmg)**　[发布说明与校验文件](https://github.com/Xiangcainoeat/Dynamic-Island-for-Mac/releases/tag/v1.3.6)

![在杏花主题的灵动岛中点击 know，查看一行释义和英美发音](docs/screenshots/translation.png)

</div>

基于 **Atoll Local 1.3.6** 的独立二次开发版，上游为 [Atoll-Labs/Atoll](https://github.com/Atoll-Labs/Atoll)。采用 SwiftUI 和 AppKit，界面为简体中文。适用于 Apple 芯片 Mac，要求 macOS 15 或更高版本。

## 下载安装

1. 下载上方的 DMG，双击打开，将 **Dynamic Island for Mac** 拖到「应用程序」。安装包已包含运行所需资源，无需预装 Atoll。
2. 如果正在使用 Atoll 或 Atoll Local，请先保存会话内容并退出，再从「应用程序」打开新版，避免快捷键冲突。

本版采用本地临时签名，未经 Apple 公证，macOS 可能阻止首次打开。仅支持 Apple 芯片和 macOS 15 或更高版本。安装包使用系统提示音。

## 菜单栏分组

在 **设置 → 菜单栏分组 → 通用** 中开启。分组独立显示在系统菜单栏，点开即可启动或切换应用。

- **悬停打开** 默认等待 80 毫秒，滑块可在立即打开到 1 秒之间调节。关掉悬停后仍可点击打开。
- **固定到菜单栏** 让分组一直可用。未固定的应用分组在最后一个应用退出后隐藏，任意成员重新启动后恢复。关闭窗口时，应用可能还在运行。
- **折叠图标** 开启后，按住 ⌘ 将图标拖到箭头左侧，点箭头展开或收起。macOS 27 会在松手后重新计算位置。较早系统使用分隔线，请把图标拖到分隔线左侧。
- **外观** 提供聊天、浏览器、影音等 11 个透明底图标，也支持上传图片。可启用未读角标、运行圆点和自定义颜色。

### 图标微调

打开分组旁的 ⓘ，上传图标后可单独调节大小和上下位置。预览中，左右两枚图标用来对齐中间的自定义图标。点「重置」只还原这枚图标的缩放和位置。内置图标针对不同形状分别校准，保留原始宽高比。

![浏览器、游戏、机器人、聊天与办公图标调整前后对照](docs/screenshots/menu-icons.png)

macOS 27 上，输入法图标跟随折叠箭头。按住 ⌘ 拖到箭头左侧可随其他图标收起，放在右侧则保持显示。折叠不切换输入法。

![菜单栏分组设置示例，包含悬停延迟、折叠和分组列表](docs/screenshots/menu-groups.png)

读取程序坞角标及 macOS 27 的菜单栏位置需要辅助功能授权。macOS 27 的折叠依赖可选的系统内部接口，可能随系统更新变化。系统保留项和同一应用的多个原生图标可能无法分别折叠。关闭折叠会释放临时会话，应用本身的菜单栏开关保持原样。

## 点一下英文单词

在原文或译文中单击或拖选英文单词，鼠标旁就会出现查词卡。点「英」或「美」听发音，移开鼠标后卡片自动消失。释义只占一行，两个文本框保持原有大小。

- 按 **⌘ + 回车** 进行中英翻译。原文和译文都能整段朗读、复制，也可以交换语言。
- 点击「独立窗口」继续编辑同一份草稿。独立窗口和灵动岛都支持点词查询。
- 释义和音标取自本机系统词典。缺少词条时，若已安装相应语言包，可显示标有来源的参考翻译。部分词条没有音标。

## 录屏前先选声音

在「截屏」和「录屏」间切换，再选区域、整个屏幕或单个窗口。录屏时可以只录系统声音、只录麦克风、同时录两者，或全程静音。录制结束时点菜单栏停止按钮保存。

<p align="center">
  <img src="docs/screenshots/recording.png" alt="录屏卡片中的选区、整屏、窗口和四种音源选项" width="680">
</p>

选区控制画面裁剪范围。系统声音由 macOS 的共享范围决定。录屏使用 ScreenCaptureKit，使用麦克风时需要对应权限。

## 剪贴板留在岛内

展开剪贴板即可搜索历史、收藏常用内容或再次复制文本、图片和文件。复制后面板保持展开，方便连续取用。岛内历史和收藏保存在当前进程内，退出应用后清空。

![岛内剪贴板，使用示例文件名和文字展示搜索、收藏、复制与删除](docs/screenshots/clipboard.png)

## 常用城市，一点切换

从城市菜单添加地点。保存后直接切换常用城市，可以看逐时变化、五日预报，或打开系统「天气」。

| 白天 · 逐时预报 | 夜间 · 五日预报 |
| --- | --- |
| ![杭州白天逐时天气示例](docs/screenshots/weather-day.png) | ![杭州夜间五日天气示例](docs/screenshots/weather-night.png) |

地点搜索优先使用 Apple 地图和地理编码服务，必要时回退到 Open-Meteo。命令行本地签名版本使用 Open-Meteo 获取预报。截图由实际 SwiftUI 视图渲染，翻译文本、剪贴板和杭州天气均为演示内容。

## 其他新增与改进

| 功能 | 使用方式 |
| --- | --- |
| 音乐与歌词 | QQ 音乐播放卡片与歌词页均保留随机、单曲循环和列表循环。可微调歌词时间。只有逐行时间戳时，逐字进度为估算值。当前主分支还可以为正在播放的歌曲导入增强 LRC 或明文 QRC，按字词时间戳高亮。选择仅在本次运行有效。公开版 v1.3.6 安装包未包含导入功能。 |
| 日历 | 在月历中选择日期查看系统日程，授权完成或日程变化后刷新。 |
| 卡片布局 | 天气、日历、音乐、系统监控、用量和截录屏使用紧凑布局。翻译与终端共用更高的操作区域。可在设置中选择显示哪些工具。 |
| 主题 | 默认使用杏花背景，可切换内置主题，选择颜色或本地图片，分别调整压暗程度和透明度。 |
| 收起行为 | 点击卡片外始终收起。还可以开启鼠标移出收起，并为需要停留的组件设置例外。 |
| 中文界面 | 菜单、设置、搜索、权限说明和工具提示使用简体中文。 |

## 本地构建

如需自行编译，请准备以下环境。

- Apple 芯片 Mac，macOS 15 或更高版本。
- Xcode 命令行工具、Swift 6.1、macOS 15 SDK 和 Python 3.9 或更高版本。
- 本机已有的 [Atoll](https://github.com/Atoll-Labs/Atoll/releases) 应用。已验证的资源版本为 **2.3.3**。构建时从本机应用读取编译好的资源、中文语言表和媒体辅助组件，原应用保持不变。

```bash
git clone https://github.com/Xiangcainoeat/Dynamic-Island-for-Mac.git
cd Dynamic-Island-for-Mac
bash LocalBuild/build.sh
```

默认读取 `/Applications/Atoll.app`。如果原版放在其他地方，可显式指定路径。

```bash
ATOLL_APP="/path/to/Atoll.app" bash LocalBuild/build.sh
```

脚本从 GitHub 获取构建依赖，在临时目录编译，完成后输出 `Dynamic Island for Mac.app` 的路径。可将它移到「应用程序」。构建采用本地临时签名，没有公证。启动前请退出其他 Atoll 实例，以免同时响应快捷键。

首次翻译可能需要下载系统语言包。日历、屏幕录制、麦克风等功能需要相应的系统权限。查词使用本机词典，天气查询和在线歌词匹配需要网络。

## 项目来源

- [Atoll 上游源码快照](https://github.com/Atoll-Labs/Atoll/tree/fecd2dcb3d7a2447dd5a02a0ffd4d1783704050e) · [boring.notch](https://github.com/TheBoredTeam/boring.notch) · [致谢](CREDITS.md)
- [GPL v3 许可证](LICENSE) · [变更与署名](NOTICE) · [素材版权](COPYRIGHT_ASSETS) · [商标声明](TRADEMARKS)

这是社区维护的衍生项目，与 Apple 和 Atoll Labs 没有官方隶属关系。
