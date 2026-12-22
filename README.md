<div align="center">

<img src="assets/icon/hentai_god.png" width="120" alt="亨泰之神图标">

# 亨泰之神 · The God of Hentai

**多端一体化内容聚合客户端 · 音频 / 漫画 / 视频 / GAL 与小说**

在 [guoapp（小果影视）](https://github.com/Xanerix/guoapp) 的站源与播放工具链基础上重构的统一 Flutter 客户端，将音声、漫画、视频、GAL 与 EPUB 阅读整合进液态玻璃风格的统一界面。

[![Release](https://img.shields.io/github/v/release/chiggaluo/the-god-of-hentai?style=flat-square&color=3d4656)](https://github.com/chiggaluo/the-god-of-hentai/releases)
[![License](https://img.shields.io/badge/license-GPL--3.0-3d4656?style=flat-square)](LICENSE)
![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?style=flat-square&logo=flutter&logoColor=white)
![Platforms](https://img.shields.io/badge/platform-Android%20%7C%20iOS%20%7C%20Windows%20%7C%20macOS%20%7C%20Linux-8fa3bc?style=flat-square)

[简体中文](#简体中文) · [English](#english) · [上游与致谢](CREDITS.md)

</div>

> [!WARNING]
> 本项目包含成人向内容，仅面向 18 岁及以上用户。本项目仅供个人学习与技术研究，不托管、不上传、不分发任何内容；请遵守所在地法律法规及所在站点的服务条款。

---

## 简体中文

### 项目简介

**亨泰之神（The God of Hentai）** 是一个基于 Flutter 的多端内容聚合客户端。它在 guoapp 的站源模块、播放器与下载引擎之上重构为统一的应用外壳，将以下五个板块整合到同一套液态玻璃界面中：

- **音频**：ASMR One、Japanese ASMR、DLsite 音声
- **漫画**：E-Hentai / ExHentai
- **视频**：资讯（DickDrainers / IRMLAB / JavDB / JavLib）、片源（里番与 3D）、我的喜爱
- **GAL 与小说**：DLsite 游戏资讯与收藏、EPUB 电子书阅读与翻译
- **我的**：各模块设置、统一数据导入导出、外观与隐私设置

> 当前默认入口为统一壳 `lib/main.dart`；原 guoapp 独立入口仍保留在源码 `lib/main_guoapp.dart`。

### 新增功能（亨泰之神）

#### 1. 统一外壳与全局体验

- **五板块统一导航**：底部液态玻璃胶囊在音频、漫画、视频、GAL 与小说、我的之间切换；模块内的二级导航同样使用悬浮胶囊，切换板块时保留后台状态。
- **沉浸规则**：全屏播放视频时自动隐藏全局与二级胶囊；音频播放页和 EPUB 阅读页进入沉浸模式时隐藏胶囊与悬浮小播放器；全局小播放器可长按/拖动调整位置，不会因下拉刷新而消失。
- **安全模式**：每次启动默认开启，只模糊封面图片、不模糊文字与按钮；可通过底部胶囊临时解除或重新开启。
- **外观定制**：全局自定义背景图（选图、裁剪、持久化保存并自动应用）；液态玻璃组件；亮色 / 暗色主题；页面切换动画与减弱动态效果。
- **自定义软件名称**：可在「我的 › 软件设置」修改应用内名称、窗口标题与任务切换器显示名称；手机桌面的应用名由安装包元数据决定。
- **跨端适配**：手机、平板与桌面布局自适应；适配 iOS 刘海屏与灵动岛安全区；鼠标左键对应点按、右键对应长按，所有交互同时支持桌面与触屏。
- **中英双语**：软件界面与项目文档均提供简体中文和英文。

#### 2. 音频模块

- **多来源聚合**：ASMR One、Japanese ASMR（JASMR）与 DLsite 音声更新；支持按关键词、社团、RJ 号、CV、标签聚合搜索，来源之间可快速切换。
- **浏览与详情**：三站点封面保持原始比例；Japanese ASMR 复用 Cloudflare 会话并适配动态线路；DLsite 资讯页、RJ 搜索、作品详情、评分、销量、收藏数与标签简介；详情页采用左右分栏布局，顶栏显示评分与播放列表状态。
- **播放体验**：迷你播放器与全局悬浮小播放器、播放队列与播放列表、收藏、本地标记与在线标记、播放历史、歌词显示与全屏歌词锁定模式、音频设置。播放列表依赖 asmr.one 账号时会自动跳过不可用项。
- **我的标签页**：可自定义标签页显示与顺序；在线收藏与播放列表会纳入统一导入导出。

#### 3. 漫画模块

- **站点与账户**：E-Hentai / ExHentai 切换、Cookie 剪贴板导入、站内网页登录、账号密码登录与登录状态管理；可优先重定向至表站。
- **浏览与搜索**：首页与列表支持多种列表 / 瀑布流 / 平铺布局；搜索规则对齐 EHWiki；支持站点标签命名空间筛选、日文标题优先、缩略图尺寸与每行数量设置。
- **详情页**：评分与收藏操作、按命名空间分组展示 Tag、横向评论、页数 / 大小等信息；修复收藏卡片桃心显示等交互细节。
- **快速搜索**：本地分类保存、自定义分类名、可新建 / 重命名 / 删除分类；从详情页选中文本即可创建快速搜索并选择所属分类，支持关键词匹配高亮；快速搜索栏从右侧向左滑出，以可折叠分类展示，二级胶囊页保持一行两列卡片展示；分类与条目随统一数据导入导出迁移。
- **阅读器**：列表 / 单页 / 双页 / 左右阅读方向、图片间距、预加载、自动翻页、点击显隐 UI、图片加载失败重试、阅读进度与历史、主页「上次看到这里」标识、收藏自动入池。
- **规则与隐私**：本地屏蔽规则、随机池、评论与收藏夹偏好、应用锁、后台恢复验证、相册隐藏与模糊遮罩；独立数据库不读写设备上的 JHenTai 数据，兼容 JHenTai 数据导入导出。

#### 4. 视频模块

二级导航为 **资讯 / 片源 / 我的喜爱**。

**资讯**

- **DickDrainers**：网页会话与页面快照持久化、列表与详情、播放与下载。
- **IRMLAB**：全作品列表与详情，详情页图片支持点击放大查看，可返回原网页，列表缓存加载。
- **JavDB**：公开列表与搜索、JavDB 只读 IDJ 片源、Cookie 登录会话、详情与磁链；磁链绿色标识，支持离线加入收藏 / 想看；列表与详情使用本地快照缓存提升加载速度。
- **JavLib**：Cookie / 验证会话复用、三列列表布局、详情与收藏。

**片源（里番与 3D）**

- 基于 hanime1 模块与原生核心的发现、详情、播放、下载链路；复用 guoapp 的站源模块、播放器、下载与存储能力。
- 封面自适应比例，支持右下角加减缩放；作品支持播放地址解析与直链 / 本地视频内置播放。
- 「我的 › 片源（里番与 3D）设置」中管理站源、界面模式、历史记录、下载管理、播放、弹幕、存储、备份与网络。

**我的喜爱**

- 本地收藏与本地播放列表（默认 2D / 3D 列表），支持搜索、详情跳转；长按 / 右键作品可加入或移出指定播放列表。

**片源订阅与聚合播放**

- **IDJ 片源订阅**：内置通用 IDJ 插件运行时与订阅目录（共 39 个插件，包含 JavDB 只读、Pornhub Shorties、Tik.porn、PornPics 等）；支持订阅导入、启用 / 禁用来源、按来源独立搜索以及跨来源聚合识别播放。
- JAVDB、JavLib、DickDrainers 与 IRMLAB 的详情和播放接入已启用的片源，按来源聚合识别与解析；固定的 MissAV / Pornhub / 聚合站独立入口已统一收起到订阅片源管理中。

#### 5. GAL 与小说模块

**游戏资讯与我的喜欢**

- **DLsite 游戏资讯**：游戏作品列表、搜索与销量过滤、作品详情、评分 / 销量 / 收藏数 / 简介、跳转原页面；详情页左右分栏展示。
- **收藏与评价**：游戏喜欢、标记、个人评分与评价编辑（长按 / 右键编辑）；支持本地标签、社团、CV 喜爱管理。
- **我的喜欢**：游戏喜欢与标记、收藏的小说、书评，以及摘录 / 高亮 / 划线 / 笔记的分类浏览与导出。

**EPUB 小说**

- **书架与导入**：快速导入（复制原文件并读取元数据 / 封面，不在导入时解包全书）；后台按顺序预热阅读缓存；支持编辑书目信息与封面、批量导入、删除书籍但保留书评与笔记。
- **阅读器**：分页阅读与进度记忆、字体 / 字号 / 行高 / 背景 / 文字颜色与译文颜色设置；支持高亮、划线、笔记、总结、书评与内容复制导出。
- **内嵌音频**：解析 EPUB 3 内嵌音频并替换为自定义播放卡片，支持全局播放速度设置（播放中切换立即生效）。
- **刘海屏与灵动岛适配**：顶部插图限制在约 1/4 屏高并整体避让刘海与灵动岛安全区，不再被裁切或遮挡；灵动岛左侧显示「当前页数 / 总页数」，右侧显示时间与电量信息（桌面端对应显示进度条与百分比）。
- **自动翻译**：接入 Readest 免费翻译接口（Google / Azure Bing / Yandex）及失败回退链；优先翻译当前屏幕及上下临近段落，并提前预取后续约两页内容，滚动时自动续译；只翻译外文行并自动跳过中文行。

#### 6. 我的与数据迁移

- **统一收藏 / 设置导入导出**：一个 zip 文件打包软件整体设置与开关、音频（在线收藏与播放列表）、漫画（随机池、阅读进度、快速搜索、屏蔽规则、设置）、视频（我的喜爱、2D / 3D 列表、历史）和 GAL（本地标签 / 社团 / CV 喜爱、游戏收藏、小说）；支持 Windows 与 iOS 之间迁移，导入时按条目合并去重，不删除本机已有内容。
- **模块设置中心**：集中提供音声设置、漫画设置、片源（里番与 3D）设置、JAVDB / JavLib 设置与我的、Dick Drainer 设置与我的，以及软件设置。
- **软件设置**：EPUB 音频播放速度、自定义软件名称、自定义全局背景、统一数据导入导出。

### 原始功能（继承自 guoapp / 小果影视）

以下能力来自上游 guoapp，相关代码与模块在统一工程中保留，并主要复用于「视频 › 片源（里番与 3D）」、播放器、下载与设置链路；原 guoapp 独立入口仍可通过 `lib/main_guoapp.dart` 进入。

#### 站源模块系统

- 站源以 `.zip` 模块单独安装、更新和卸载，应用本体不内置固定站源；在线仓库、内置模块与手动安装三种来源。
- 站源模块由 Go 原生核心 + JavaScript 运行时（goja）驱动，支持模块权限域名提示、模块变量与站源切换。
- 卸载站源保留追剧、观看记录与下载，重新安装后恢复显示。
- 多用户与权限：管理员可设置用户可访问的站源、是否允许下载、启动登录与应用锁。

#### 多端播放器

- **界面模式**：自动识别、电视、手机、平板、窗口模式；手机锁定竖屏、电视强制横屏。
- **电脑**：左侧视频、右侧选集栏；宽屏 / 全屏；悬停控制条；支持空格、Enter、方向键、Page Up / Page Down、M 等快捷键。
- **手机**：竖屏沉浸式播放，上下翻页切集、左右滑动快进 / 快退、长按画面打开播放设置、长按两侧倍速播放、可锁定；双击两侧快退 / 快进，左半屏上下滑调亮度、右半屏调音量。
- **平板与电视**：横竖屏不同布局；电视遥控器播控浮层与按键操作。
- **通用能力**：下一集预缓冲与续播；倍速 0.5×–3×（0.05× 步进）；画质与倍速记忆；解码方式切换（硬解 / 软解 / 兼容渲染）；画中画与后台播放；离开应用自动小窗；投屏（iOS 不提供投屏）；弹幕发送、样式、显示区域、屏蔽词、合并与播放调试日记。

#### 追剧、历史与下载

- 追剧 / 不追分组，有新集时提示更新集数；后台每 30 分钟检查一批未完结追剧；支持搜索、按站源筛选、批量取消。
- 观看记录按今天 / 昨天 / 更早分组，支持搜索、筛选与多选删除。
- 下载页分「下载中」「已下载」，支持选集批量下载、暂停 / 继续 / 重试；下载完成后自动合并为普通 MP4（m3u8 合成、相应源解密），保存为 `下载目录/剧名/第 N 集.mp4`；支持补齐缺集与导出到系统 Movies 目录。
- WebDAV 同步与备份、本地完整备份 / 恢复、局域网 WebDAV 与模块服务、数据目录迁移；旧版备份与旧版下载保持兼容。
- 代理设置支持自动 / 直连 / 手动代理（HTTP、HTTPS、SOCKS5）。

#### 设置与隐私

- 原 guoapp 的九组设置：外观、播放、弹幕、下载、存储、代理、用户、关于、诊断。
- 主题取色（跟随系统或预设色）、浅色 / 深色 / 跟随系统；悬浮底栏、顶部导航或侧栏切换；主页模糊封面与限制级内容遮罩。
- 匿名使用统计与更新检查均可在设置中关闭；播放调试日记与诊断日志。

### 安装与获取

- **iOS**：在 [Releases](https://github.com/chiggaluo/the-god-of-hentai/releases) 下载当前版本的未签名 IPA（文件名形如 `hengtai-2.1.4+124-ios-unsigned.ipa`），使用自备签名或侧载工具安装。
- **Windows 便携版**：在同一 Release 下载 `hengtai-2.1.4+124-windows-x64.zip`，解压后运行 `亨泰之神.exe`；用户数据保存在程序旁的 `userdata` 目录。其他平台可使用 Flutter 3.x 与 Go 工具链按 [DEVELOPMENT.md](DEVELOPMENT.md) 自行构建，`scripts/deploy_windows_desktop.py` 可将新版本覆盖同步到固定部署目录并保留 `userdata`。
- 部分站点需要登录 Cookie、账号或本地网络代理，请按各模块设置自行配置。

### 使用说明

1. 首次启动默认开启安全模式（封面模糊），可通过底部胶囊按钮临时解除。
2. **漫画**：进入「我的 › 漫画设置 › 账户」登录 E-Hentai / ExHentai 账户，再在「快速搜索」中管理分类与常用搜索。
3. **视频**：在「资讯」切换 DickDrainers / IRMLAB / JavDB / JavLib；在「片源」管理里番与 3D 站源；在「我的」中打开对应视频设置。
4. **GAL 与小说**：在「小说」中导入 EPUB，点击「自动翻译」按设定语言与接口翻译外文段落；在「我的喜欢」查看游戏收藏与书籍笔记。
5. **数据迁移**：在「我的 › 数据导入导出」导出统一 zip，在另一台设备导入并按条目合并。

### 隐私、使用条款与免责声明

- **本地保存**：收藏、阅读进度、播放历史、搜索记录、设置与自定义背景均保存在本机；导入导出的 zip 文件由用户自行保管。
- **不托管内容**：本应用不存储、不上传、不分发任何音视频、漫画、小说或游戏文件；所有内容均来自第三方站点，版权归原权利人所有。
- **非官方关联**：本项目与 E-Hentai、DLsite、ASMR.one、JavDB、JavLib、DickDrainers、IRMLAB、Hanime1、Pornhub 等站点及其运营方无任何关联，相关名称与商标归各自权利人所有。
- **第三方模块与插件**：站源模块、IDJ 插件与翻译接口由第三方提供或托管，请只安装可信来源；因使用第三方模块产生的问题由使用者自行承担。
- **18 岁以上**：本项目包含成人向内容，请确认你已达到法定成年年龄，并遵守所在地法律法规及站点服务条款，不得用于违法或商业用途。
- **按现状提供**：本项目不对可用性、稳定性或适用性作任何保证，作者不承担由此产生的直接或间接损失。如不同意上述条款，请立即停止使用并卸载本应用。
- **侵权处理**：如认为本项目侵犯了你的合法权益，请通过 Issue 联系，核实后会及时处理。

### 上游项目与致谢

详细的上游仓库、许可证与修改说明见 [CREDITS.md](CREDITS.md)。主要上游项目：

- [guoapp](https://github.com/Xanerix/guoapp)（GPL-3.0）及原始作者 [fish2018](https://github.com/fish2018)：原始工程基础、站源模块、播放器、下载、追剧、多用户与备份等能力。
- [KikoFlu](https://github.com/Meteor-Sage/KikoFlu)（GPL-3.0，另见 fork [pa-jesusf/KikoFlu](https://github.com/pa-jesusf/KikoFlu)）：音频模块、播放器与相关设置的移植来源。
- [JHenTai](https://github.com/jiangtian616/JHenTai)（Apache-2.0）：漫画模块数据组织、E-Hentai / ExHentai 解析规则与阅读设置参考。
- [Readest](https://github.com/readest/readest)（AGPL-3.0）：EPUB 导入 / 阅读 / 批注与免费翻译接口行为参考。
- [Hentai-Park](https://github.com/twobirdsfly/Hentai-Park)（AGPL-3.0）：部分内置 IDJ 插件描述注明的来源项目。
- 感谢原 guoapp 赞助者 [mnyyds](https://github.com/mnyyds)，以及 Flutter、media_kit / libmpv、FFmpeg、goja、audio_service、just_audio 等所有第三方开源依赖。

本项目以 [GNU GPL v3.0](LICENSE) 发布。上游项目与第三方组件保留其各自许可证；再分发时请保留 [LICENSE](LICENSE)、[CREDITS.md](CREDITS.md) 及上游许可证声明。

### 开发

构建、测试、架构与发布流程见 [DEVELOPMENT.md](DEVELOPMENT.md)，参与开发与编写社区站源见 [CONTRIBUTING.md](CONTRIBUTING.md)，版本记录见 [CHANGELOG.md](CHANGELOG.md)。

---

## English

### Overview

**The God of Hentai** is a cross-platform Flutter content aggregation client rebuilt on top of the source-module, player, and download toolchain of [guoapp](https://github.com/Xanerix/guoapp). It brings five sections into a single liquid-glass interface:

- **Audio**: ASMR One, Japanese ASMR, and DLsite audio
- **Manga**: E-Hentai / ExHentai
- **Video**: Info (DickDrainers / IRMLAB / JavDB / JavLib), Sources (hentai & 3D), and My Favorites
- **GAL & Novels**: DLsite game information and favorites, plus an EPUB reader with translation
- **Mine**: module settings, unified data import/export, appearance, and privacy settings

> The unified entry point is `lib/main.dart`; the original standalone guoapp entry remains available in `lib/main_guoapp.dart`.

### New Features (The God of Hentai)

#### 1. Unified Shell & Global Experience

- **Five-section navigation**: a floating liquid-glass dock switches between Audio, Manga, Video, GAL & Novels, and Mine. Each module also uses a floating secondary capsule bar, and background state is preserved while switching.
- **Immersive behavior**: entering full-screen video playback hides both global and secondary navigation capsules; immersive audio playback and EPUB reading hide the capsules and floating mini-player. The global mini-player can be dragged with a long press and does not disappear on pull-to-refresh.
- **Safe mode**: enabled by default on every launch. It blurs cover images only, leaving text and buttons readable, and can be toggled from the bottom dock.
- **Appearance**: global custom background image with picking, cropping, persistence, and automatic application; liquid-glass widgets; light / dark themes; page-transition animations and reduced-motion support.
- **Custom app name**: change the in-app name, window title, and task-switcher label under Mine › Software Settings. The home-screen name is determined by the package metadata.
- **Cross-device input**: layouts adapt to phones, tablets, and desktops; safe areas cover iPhone notches and Dynamic Islands. Left-click maps to tap and right-click maps to long-press, so every interaction works on both desktop and touch devices.
- **Bilingual**: both the UI and documentation are available in Simplified Chinese and English.

#### 2. Audio

- **Aggregated sources**: ASMR One, Japanese ASMR (JASMR), and DLsite audio updates. Search by keyword, circle, RJ code, CV, or tag, and switch sources quickly.
- **Browsing & details**: original cover aspect ratios across all three sites; Japanese ASMR reuses Cloudflare sessions and adapts to dynamic routes; DLsite informational feeds, RJ search, work details, ratings, sales, favorite counts, tags, and descriptions; split left/right detail layout with rating and playlist status in the top bar.
- **Playback**: mini-player and global floating mini-player, queues and playlists, favorites, local and online marks, playback history, lyrics with a full-screen lyric lock mode, and audio settings. Playlist features that depend on an asmr.one account are skipped automatically when unavailable.
- **Mine tabs**: tab visibility and order are configurable; online favorites and playlists are included in unified export/import.

#### 3. Manga

- **Sites & account**: E-Hentai / ExHentai switching, cookie import from the clipboard, in-app web login, username/password login, and login-state management; optionally redirect to the non-exhentai site.
- **Browsing & search**: list, waterfall, and grid layouts; search syntax aligned with EHWiki; namespace-aware tag filters, Japanese-title preference, thumbnail size, and per-row count settings.
- **Detail page**: rating and favorite actions, tags grouped by namespace, horizontal comments, page count/size, and other metadata; favorite-heart display fixes.
- **Quick Search**: locally stored categories with custom names and create/rename/delete actions. Selecting text on a detail page creates a quick search with a chosen category and keyword highlighting. The quick-search drawer slides in from the right and presents collapsible categories; the secondary capsule page keeps a two-column card layout. Categories and entries travel with unified data export/import.
- **Reader**: list, single-page, double-page, left-to-right and right-to-left reading modes; image spacing, preloading, auto page turning, tap-to-toggle UI, failed-image retry, reading progress and history, “last read here” marker on the home page, and optional auto-add to the random pool after favoriting.
- **Rules & privacy**: local block rules, random pool, comment and favorite-folder preferences, app lock, background-resume verification, album hiding, and blur masks. A dedicated database does not read or write JHenTai data on the device, and JHenTai-compatible import/export is supported.

#### 4. Video

Secondary navigation: **Info / Sources / My Favorites**.

**Info**

- **DickDrainers**: persisted web session and page snapshots, lists and details, playback and downloads.
- **IRMLAB**: full catalog and details; detail images can be tapped to zoom, with a link back to the original page and cached list loading.
- **JavDB**: public lists and search, a read-only JavDB IDJ source, cookie login sessions, detail pages, and magnet links with green indicators and offline favorite / want-to-watch support; list and detail snapshots are cached locally for faster loading.
- **JavLib**: cookie / verification session reuse, three-column list layout, details, and favorites.

**Sources (Hentai & 3D)**

- Discovery, detail, playback, and download pipelines based on the hanime1 module and native core; reuses guoapp source modules, player, download, and storage capabilities.
- Adaptive cover aspect ratios with bottom-right zoom controls; work playback URL parsing and built-in playback for direct links and local video.
- Manage sources, UI modes, history, downloads, playback, danmaku, storage, backup, and network under Mine › Sources (Hentai & 3D) Settings.

**My Favorites**

- Local favorites and local playlists (default 2D / 3D lists), with search and detail navigation; long-press or right-click a work to add it to or remove it from a playlist.

**Source Subscriptions & Aggregated Playback**

- **IDJ source subscriptions**: built-in generic IDJ plugin runtime and subscription catalog (39 plugins, including read-only JavDB, Pornhub Shorties, Tik.porn, PornPics, and more). Supports subscription import, enabling/disabling sources, per-source search, and cross-source aggregated playback resolution.
- JavDB, JavLib, DickDrainers, and IRMLAB details and playback use enabled subscription sources with per-source detection and resolution. Fixed standalone MissAV / Pornhub / aggregator entries have been consolidated into subscription-source management.

#### 5. GAL & Novels

**Game Info & My Favorites**

- **DLsite game info**: catalog lists, search and sales filtering, work details, ratings / sales / favorite counts / descriptions, and opening the original page; split left/right detail layout.
- **Favorites & reviews**: game likes, marks, personal ratings, and review editing (long-press / right-click to edit); local tag, circle, and CV preference management.
- **My Favorites**: game likes and marks, saved novels, book reviews, and category-based browsing/export of excerpts, highlights, underlines, and notes.

**EPUB Novels**

- **Bookshelf & import**: quick import that copies the original file and reads metadata/cover without fully unpacking the book on import; background reading-cache prewarming; book metadata/cover editing, batch import, and deletion that keeps reviews and notes.
- **Reader**: paged reading with progress memory; font, font size, line height, background, text color, and translation color settings; highlighting, underlining, notes, summaries, book reviews, and copy/export.
- **Embedded audio**: parses EPUB 3 embedded audio into custom playback cards, with a global playback-speed setting that takes effect immediately during playback.
- **Notch & Dynamic Island adaptation**: top illustrations are capped at about one quarter of the viewport height and moved below the notch/Dynamic Island safe area so they are neither clipped nor covered. Current page / total pages appears on the left of the Dynamic Island, while time and battery appear on the right (desktop shows a progress bar and percentage instead).
- **Auto translation**: integrates Readest's free translation endpoints (Google / Azure Bing / Yandex) with automatic fallback. Translates the visible screen and adjacent paragraphs first, prefetches about two pages ahead, and continues automatically while scrolling. Only non-Chinese lines are translated; Chinese lines are skipped.

#### 6. Mine & Data Transfer

- **Unified favorites/settings export & import**: a single zip bundles global settings and toggles, audio (online favorites and playlists), manga (random pool, reading progress, quick searches, block rules, settings), video (My Favorites, 2D / 3D lists, history), and GAL (local tag / circle / CV favorites, game favorites, novels). It supports migration between Windows and iOS and merges/deduplicates entries on import without deleting existing local data.
- **Module settings hub**: audio settings, manga settings, Sources (Hentai & 3D) settings, JavDB / JavLib settings & Mine, Dick Drainer settings & Mine, and software settings.
- **Software settings**: EPUB audio playback speed, custom app name, custom global background, and unified data export/import.

### Inherited Features (from guoapp)

The following capabilities come from upstream guoapp and remain in the unified project, primarily powering Video › Sources (Hentai & 3D), the player, downloads, and settings. The original standalone entry is still available via `lib/main_guoapp.dart`.

#### Source Module System

- Sources are installed, updated, and removed as standalone `.zip` modules; the app itself does not hard-code a fixed set of sources. Modules can come from the online repository, built-in bundles, or manual installation.
- Modules run on a Go native core with a JavaScript runtime (goja), with module permission-domain prompts, module variables, and source switching.
- Removing a source keeps tracking, watch history, and downloads; reinstalling restores visibility.
- Multi-user and permissions: administrators can choose accessible sources per user, allow or deny downloads, require login at startup, and enable app lock.

#### Multi-Device Player

- **UI modes**: automatic, TV, phone, tablet, and window modes; phones lock to portrait and TV forces landscape.
- **Desktop**: video on the left and episode list on the right, wide/full-screen modes, hover controls, and shortcuts including Space, Enter, arrow keys, Page Up / Page Down, and M.
- **Phone**: portrait immersive playback, vertical swipe to change episodes, horizontal swipe to seek, long-press the video for playback settings, long-press both sides for speed playback, and lock mode; double-tap sides to seek, left-half vertical swipe for brightness, and right-half vertical swipe for volume.
- **Tablet & TV**: separate portrait/landscape layouts and a TV remote control overlay.
- **Shared capabilities**: next-episode prebuffering and resume; 0.5×–3× speed in 0.05× steps; remembered quality and speed; decoder switching (hardware / software / compatible rendering); picture-in-picture and background playback; automatic mini-window when leaving the app; casting (not available on iOS); danmaku sending, styles, display area, keyword blocking, merging, and a playback debug log.

#### Tracking, History & Downloads

- Following / not-following groups with new-episode counts; background check of unfinished followed shows every 30 minutes; search, source filtering, and batch removal.
- Watch history grouped into Today / Yesterday / Earlier, with search, filtering, and multi-select deletion.
- Downloads split into In Progress and Downloaded; batch episode selection, pause/resume/retry; automatic merging into standard MP4 files after download (m3u8 merging and source decryption), saved as `download directory/show name/episode N.mp4`; missing-episode repair and export to the system Movies folder.
- WebDAV sync and backup, full local backup/restore, LAN WebDAV and module services, data-directory migration, and compatibility with older backups and downloads.
- Proxy settings: automatic / direct / manual (HTTP, HTTPS, SOCKS5).

#### Settings & Privacy

- The original nine guoapp settings groups: Appearance, Playback, Danmaku, Download, Storage, Proxy, Users, About, and Diagnostics.
- System or preset accent colors; light / dark / system themes; floating bottom bar, top navigation, or sidebar; blurred home covers and adult-content masking.
- Anonymous usage statistics and update checks can both be disabled in settings; playback debug log and diagnostic logs are available.

### Installation

- **iOS**: download the current unsigned IPA from [Releases](https://github.com/chiggaluo/the-god-of-hentai/releases) (for example `hengtai-2.1.4+124-ios-unsigned.ipa`) and install it with your own signing or sideloading tool.
- **Windows portable build**: download `hengtai-2.1.4+124-windows-x64.zip` from the same Release, extract it, and run `亨泰之神.exe`; user data is stored in the `userdata` directory next to the executable. Other platforms can be built with Flutter 3.x and the Go toolchain by following [DEVELOPMENT.md](DEVELOPMENT.md); `scripts/deploy_windows_desktop.py` can overwrite-sync a new build to the fixed deployment directory while preserving `userdata`.
- Some sites require login cookies, accounts, or a local network proxy; configure them in the corresponding module settings.

### Usage Notes

1. Safe mode (blurred covers) is enabled by default on first launch and can be toggled from the bottom dock.
2. **Manga**: sign in to E-Hentai / ExHentai under Mine › Manga Settings › Account, then manage categories and common searches in Quick Search.
3. **Video**: switch between DickDrainers / IRMLAB / JavDB / JavLib under Info; manage hentai and 3D sources under Sources; open module-specific video settings from Mine.
4. **GAL & Novels**: import EPUB files under Novels and tap Auto Translate to translate foreign-language paragraphs with the selected endpoints; view game favorites and book notes under My Favorites.
5. **Migration**: export a unified zip from Mine › Data Import/Export and import it on another device to merge entries.

### Privacy, Terms & Disclaimer

- **Local storage**: favorites, reading progress, playback history, search history, settings, and custom backgrounds stay on the device; exported/imported zip files are kept by the user.
- **No content hosting**: this app does not store, upload, or distribute any audio, video, manga, novel, or game files. All content comes from third-party sites and remains the property of its respective rights holders.
- **No affiliation**: this project is not affiliated with E-Hentai, DLsite, ASMR.one, JavDB, JavLib, DickDrainers, IRMLAB, Hanime1, Pornhub, or their operators. Names and trademarks belong to their respective owners.
- **Third-party modules and plugins**: source modules, IDJ plugins, and translation endpoints are provided or hosted by third parties. Install only trusted sources; users are responsible for issues caused by third-party modules.
- **Adults only**: this project contains adult content. Confirm that you are of legal adult age and comply with local laws and site terms; do not use it for illegal or commercial purposes.
- **Provided as-is**: no warranty is made regarding availability, stability, or fitness for a particular purpose, and the author is not liable for direct or indirect damages. If you disagree with these terms, stop using and uninstall the app immediately.
- **Takedown requests**: if you believe this project infringes your rights, open an Issue and it will be handled after verification.

### Credits & License

See [CREDITS.md](CREDITS.md) for upstream repositories, licenses, and modification notes. Main upstream projects:

- [guoapp](https://github.com/Xanerix/guoapp) (GPL-3.0) and original author [fish2018](https://github.com/fish2018): original project foundation, source modules, player, downloads, tracking, multi-user support, and backup features.
- [KikoFlu](https://github.com/Meteor-Sage/KikoFlu) (GPL-3.0; also fork [pa-jesusf/KikoFlu](https://github.com/pa-jesusf/KikoFlu)): source of the ported audio module, player, and related settings.
- [JHenTai](https://github.com/jiangtian616/JHenTai) (Apache-2.0): reference for manga data organization, E-Hentai / ExHentai parsing rules, and reading settings.
- [Readest](https://github.com/readest/readest) (AGPL-3.0): reference for EPUB import, reading, annotation, and free translation endpoint behavior.
- [Hentai-Park](https://github.com/twobirdsfly/Hentai-Park) (AGPL-3.0): source noted by some bundled IDJ plugin descriptions.
- Thanks to the original guoapp sponsor [mnyyds](https://github.com/mnyyds), and to Flutter, media_kit / libmpv, FFmpeg, goja, audio_service, just_audio, and all other open-source dependencies.

This project is released under [GNU GPL v3.0](LICENSE). Upstream projects and third-party components retain their own licenses; redistributions should preserve [LICENSE](LICENSE), [CREDITS.md](CREDITS.md), and upstream license notices.

### Development

See [DEVELOPMENT.md](DEVELOPMENT.md) for build, test, architecture, and release instructions, [CONTRIBUTING.md](CONTRIBUTING.md) for contributing and writing community source modules, and [CHANGELOG.md](CHANGELOG.md) for version history.