# Swipe NAS Player（改造版）

> ** Semantic version:** `1.1.0` · 跨平台（Android / Windows）抖音式 NAS / 本地视频滑动播放器
>
> 本项目是 [`youppos/swipe_nas_player`](https://github.com/youppos/swipe_nas_player) 的**二次改造分支**，在原项目基础上做了大量面向个人 NAS 使用场景的增强。**版权与开源协议仍归原作者所有，详见文末声明。**

## 与原项目的关系

- **上游项目**：[youppos/swipe_nas_player](https://github.com/youppos/swipe_nas_player)，由 `youppos` 以 **GPL-3.0** 协议开源。
- **本分支性质**：个人使用目的的 fork，改造内容集中在 WebDAV 数据源、预览图链路、删除策略、跨网络访问与双端构建产物上。
- **声明**：本项目**无意与原作者竞争或冒名**。若原作者 `youppos` 提出任何删除、更名或停止分发的要求，我们将**立即删除本仓库及全部 Release 产物**，不作异议。

## 我们在原项目基础上做了什么

在保留上游核心（离线优先、三实例播放器池、隐私保护、待清理箱、本地 LLM 底座等）的前提下，本分支新增/改造了以下内容：

### 1. WebDAV 数据源（从接口占位到完整可用）
- 实现完整的 WebDAV 数据源：`PROPFIND Depth:1` 目录发现、Basic 认证、复用 `127.0.0.1` 随机端口 + Token 的本地 HTTP `Range` 代理，让 `libmpv` 在手机上也能流畅拖动进度条。
- **健壮的路径编码**：对每个路径段单独 `Uri.encodeComponent`，正确处理 `#` `?` `@` 空格与中文目录名（例如 `录播#小彤叹气`）；修复了因 `#` 被当作 fragment 导致超大目录（如 `restore` 分享）扫描中断的问题。
- **重试机制**：`PROPFIND` 遇到 408 / 429 / 5xx / 网络抖动自动退避重试 3 次，手机上扫描大目录不再轻易失败。
- **图形化加源**：不再手动拼完整路径。填入地址/账号密码后可**浏览 NAS 目录、点选文件夹加入媒体库**；凭据自动记住，下次加源免密。

### 2. 预览图（sidecar）链路
- WebDAV 与本地视频统一改为读取**预生成的大图 sidecar**（`swipe_nas_player预览/<视频完整文件名>.jpg`，最长边 1920/1080），命中即零流量秒开，缺失才回落到抓帧。
- **自动触发生成**：加入 WebDAV 源时探测预览图，缺失则调用 NAS 侧轻量服务在后台批量生成（幂等）。
- **Windows 后台预览**：本地媒体库新增「后台预览」按钮，用 detached worker 生成预览，关闭 App 后仍在后台继续。

### 3. 删除与待清理
- 默认删除改为把视频 **MOVE 到 `.swipe_trash/<相对路径>`** 待清理箱；修复了群晖 WebDAV 的 `MOVE` 不会自动建父目录导致 HTTP 500 的问题（MOVE 前逐级 `MKCOL` 建目录链）。
- 长按视频、长按文件夹均可批量选中其下全部视频并删除，复用底部「删除所选」。

### 4. 多网络环境访问
- 设置页新增「远程访问 / WebDAV 主机地址」：可在**跟随原地址 / 局域网 / Tailscale / 自定义地址**之间切换，只换主机不改文件夹路径，切一次重新扫描即可。
- **地址与令牌全部改为本机可配置**：局域网地址、Tailscale 地址、预览服务令牌均由用户在设置页填写并保存在本机；**源码中不含任何真实内网地址或令牌**。

### 5. 双端构建与分发
- Android 仅构建 `arm64-v8a`，签名固定（可覆盖安装），versionCode 抬到 20.9 亿基数 + 构建序号，解决「已安装更高版本无法覆盖」的问题。
- Windows Release 打包附带 `preview_worker.exe`，支持后台预览。
- 编译产物通过 GitHub Actions 构建，并以语义化版本发布到 Releases。

## 下载安装

前往本仓库的 [Releases](https://github.com/rogereerr/swipe_nas_player/releases) 页面下载对应平台的产物：

- **Android**：`swipe_nas_player_v1.1.0_arm64-v8a.apk`
- **Windows**：`swipe-nas-player-windows-app-v1.1.0.zip`（解压后运行 `swipe_nas_player.exe`）

> 首次使用：到「设置 → 远程访问 → 编辑快捷地址与预览令牌」填入你的局域网 / Tailscale 地址与 NAS 预览服务令牌；这些信息只保存在本机，不会随应用分发。

## 本地开发与验证

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze
flutter test
# Windows 本机快速预览 UI（加载内置演示数据源）
flutter run -d chrome
```

架构细节见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。云端构建配置见 `.github/workflows/`。

## 开源协议与商业授权 / License

本项目为上游的衍生作品，沿用其 **GPLv3 + 商业双授权** 模式：

- **开源协议（个人免费使用）**：基于 [GNU General Public License v3.0 (GPL-3.0)](LICENSE) 开源。你可免费使用、学习、修改与分发，但任何衍生或打包分发的应用同样须以 GPL-3.0 开源并公开完整源代码。
- **商业授权**：闭源商用、规避 GPL 义务或商业支持，请联系上游原作者 `youppos`（见 [上游仓库 Issues](https://github.com/youppos/swipe_nas_player/issues)）。

> **English Summary**: This is a derivative fork of [youppos/swipe_nas_player](https://github.com/youppos/swipe_nas_player), distributed under the same **GPLv3 + Commercial dual license**. If the original author `youppos` requests removal or renaming, this repository and all release assets will be taken down immediately.

## 免责声明

本项目为个人学习与自用目的的改造分支，与原作者 `youppos` 无隶属关系。若原作者提出删除、更名或停止分发的要求，我们将**立即删除本仓库及全部 Release 产物**，不作异议。
