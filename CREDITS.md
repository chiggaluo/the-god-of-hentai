# 上游项目与第三方致谢 / Credits & Third-Party Notices

本项目（**亨泰之神 / The God of Hentai**）在多个开源项目的基础上重构、移植与参考而来。所有上游项目的版权归原作者及贡献者所有；本项目仅在保留其署名与许可证的前提下进行修改和整合。各上游项目的具体许可证与版权声明以其仓库为准。

This project is rebuilt, ported, and informed by several open-source projects. All copyrights in upstream projects belong to their original authors and contributors. This project modifies and integrates their work while preserving attribution and license notices. The authoritative license and copyright terms for each upstream project remain those in its repository.

## 上游项目 / Upstream Projects

| 项目 / Project | 仓库 / Repository | 许可证 / License | 在本项目中的用途与修改 / Usage and modifications |
| --- | --- | --- | --- |
| guoapp（小果影视） | https://github.com/Xanerix/guoapp | GPL-3.0 | **上游基础工程。** 原 guoapp 的多端架构、站源模块系统（Go 原生核心 + goja）、播放器、追剧、下载、多用户、备份/WebDAV、设置与诊断等能力被保留，并在其上重构出统一的液态玻璃外壳与多内容板块。 |
| guoapp 原始作者 fish2018 | https://github.com/fish2018 | 上游 README 说明源码改编自 fish2018 | **原始作者致谢。** guoapp 上游项目注明其源码来自 fish2018；本项目间接继承了这条上游脉络，在此一并署名前作者。 |
| KikoFlu | https://github.com/Meteor-Sage/KikoFlu<br>Fork: https://github.com/pa-jesusf/KikoFlu | GPL-3.0 | **音频模块移植来源。** `lib/kiko/` 下的音频模块、播放器、数据模型、设置与相关服务移植/改写自 KikoFlu，并保留其 GPL-3.0 许可与 `third_party/` 中相关补丁说明；在此基础上增加了 DLsite 音声与游戏资讯、中文界面适配和统一壳集成。 |
| JHenTai | https://github.com/jiangtian616/JHenTai | Apache-2.0 | **漫画模块参考。** 漫画数据组织、E-Hentai / ExHentai 解析规则（`eh_parser.dart` 等）对齐 JHenTai 的 `EHSpiderParser` 行为；阅读设置、偏好项和 JHenTai 数据迁移兼容性亦参考其实现。本项目使用独立数据库，不读写设备上的 JHenTai 数据。 |
| Readest | https://github.com/readest/readest | AGPL-3.0 | **EPUB 阅读与翻译参考。** EPUB 快速导入（复制原文件 + 元数据/封面提取）、阅读器交互、批注与翻译接口参数/回退行为参考 Readest 的实现思路；本项目中的阅读器为 Flutter/WebView 原生整合实现。 |
| Hentai-Park | https://github.com/twobirdsfly/Hentai-Park | AGPL-3.0 | **部分内置 IDJ 插件来源。** `assets/idj_plugins/subscription.json` 中部分插件描述注明“来源：Hentai-Park”（如 Pornhub Shorties、Tik.porn、PornPics 等），IDJ 插件运行时与订阅能力亦参考其插件接口设计。 |

## 其他依赖与致谢 / Other Dependencies & Thanks

- **Flutter & Dart packages**：`pubspec.lock` 中列出的全部依赖，包括 `media_kit` / `libmpv`、`video_player`、`just_audio`、`audio_service`、`ffmpeg_kit_flutter_new_min_gpl`、`flutter_riverpod`、`provider`、`dio`、`sqflite`、`hive`、`flutter_inappwebview`、`file_picker`、`dynamic_color`、`window_manager` 等。各包许可证见其包元数据与 Flutter `LicenseRegistry`。
- **Go native core**：`native/go.mod` 中列出的依赖，包括 `goja` 等，遵循各自许可证。
- **Media components**：`media_kit` / `libmpv`、FFmpeg 等媒体组件遵循其上游分发许可证（含 LGPL / GPL 条款，具体以所分发二进制为准）。
- **原 guoapp 赞助者**：[mnyyds](https://github.com/mnyyds) — 感谢其对上游 guoapp 项目的支持。

## 引用与再分发说明 / Attribution & Redistribution

1. 本项目整体以 **GNU GPL v3.0** 发布，完整条款见仓库根目录 `LICENSE`。
2. 上游项目代码、移植部分与第三方组件继续适用其各自许可证；本项目不改变、不替代上游版权与许可证。
3. 再分发本项目的源码或二进制时，请保留 `LICENSE`、本 `CREDITS.md`、上游项目名称/链接及上游许可证声明；对上游代码的修改应以源代码形式按相应许可证公开。
4. 如发现署名、链接或许可证说明有遗漏或错误，请通过仓库 Issue 联系，我们会核实并尽快补充或修正。