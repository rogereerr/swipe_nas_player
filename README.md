# Swipe NAS Player（改造版）

> **版本：** `1.1.0`（语义化版本）· 跨平台（Android / Windows）抖音式 NAS / 本地视频滑动播放器
>
> 离线优先，像刷抖音一样滑动浏览本地文件夹与 NAS 共享中的视频，内置防误删待清理箱与防社死隐私保护。

## 与原项目的关系

- **上游项目**：[youppos/swipe_nas_player](https://github.com/youppos/swipe_nas_player)，由 `youppos` 以 **GPL-3.0** 协议开源。
- **本分支性质**：面向个人 NAS 使用场景的改造版（fork），改动集中在 WebDAV 数据源、预览图链路、删除策略、跨网络访问与双端构建产物上。
- **声明**：本项目无意与原作者竞争或冒名。若原作者 `youppos` 提出任何删除、更名或停止分发的要求，我们将立即删除本仓库及全部 Release 产物，不作异议。

## 功能特性

在保留上游核心（离线优先、三实例播放器池、隐私保护、待清理箱、本地 LLM 底座等）的前提下，本分支提供：

### WebDAV 数据源
- 完整实现：`PROPFIND Depth:1` 目录发现、Basic 认证、本地 HTTP `Range` 代理，让 `libmpv` 在手机上也能流畅拖动进度条。
- 路径编码稳健，`#` `?` `@`、空格与中文目录名均可正常扫描。
- 大目录扫描带自动重试，网络抖动不易中断。
- 图形化加源：填入地址与账号密码后可浏览 NAS 目录、点选文件夹加入媒体库，凭据自动记住。

### 预览图（sidecar）
- 视频可读取预生成的大图 sidecar（`swipe_nas_player预览/<视频完整文件名>.jpg`，最长边 1920/1080），命中即零流量秒开，缺失时回落到抓帧。
- Windows 本地媒体库提供「后台预览」按钮，关闭程序后仍在后台继续生成。
- 预生成脚本与 NAS 触发服务随仓库提供，部署方式见下方「预览图生成」。

### 删除与待清理
- 默认删除把视频移入 `.swipe_trash/<相对路径>` 待清理箱，支持撤销与恢复。
- 长按视频或文件夹可批量选中其下视频并删除。

### 多网络环境访问
- 设置页可在「跟随原地址 / 局域网 / Tailscale / 自定义地址」之间切换 WebDAV 主机，只换主机不改文件夹路径。
- 局域网地址、Tailscale 地址与预览服务令牌均在设置页填写并保存在本机。

### 双端构建
- Android 仅构建 `arm64-v8a`，固定签名，可直接覆盖安装。
- Windows Release 附带 `preview_worker.exe`。

## 下载安装

前往本仓库的 [Releases](https://github.com/rogereerr/swipe_nas_player/releases) 页面下载：

- **Android**：`swipe_nas_player_v1.1.0_arm64-v8a.apk`（arm64-v8a，固定签名，可直接覆盖旧版）
- **Windows**：`swipe-nas-player-windows-app-v1.1.0.zip`（解压后运行 `swipe_nas_player.exe`）

## 预览图生成

预览图是**可选增强**：不生成也能正常使用——App 会在首次打开视频时抓帧作为封面，只是更慢、更耗流量。预生成后封面可秒开且几乎不耗流量。生成逻辑不在 App 内，按你的使用场景任选其一：

### 场景一：Windows 本地视频
App 的「后台预览」会调用 `ffmpeg.exe`。把它放到程序所在目录，或安装到系统 PATH，再点「后台预览」即可批量生成。

### 场景二：NAS 上的 WebDAV 视频
App 加入 WebDAV 源时会探测预览图；缺失时会向 NAS 上的轻量触发服务请求后台生成。该服务需要你自行部署一次（仅依赖 Python 3 + ffmpeg）：

1. 本仓库 `scripts/preview/` 提供三个文件：`gen_preview_big.sh`（生成）、`verify_big.sh`（校验）、`preview_trigger_server.py`（触发服务）。
2. 在 NAS 上准备一个 ffmpeg/ffprobe（含 HEVC 解码的静态版即可），把生成脚本放到你自己的目录。
3. 用环境变量启动触发服务（示例）：
   ```bash
   SWIPE_TOKEN='你自定义的令牌' \
   SWIPE_GEN_SCRIPT='/你的路径/gen_preview_big.sh' \
   SWIPE_LOG_DIR='/你的路径/logs' \
   SWIPE_PORT='你选的端口' \
   nohup python3 preview_trigger_server.py > trigger_server.log 2>&1 &
   ```
   群晖等 NAS 可用「任务计划 → 开机启动脚本」设置自启。端口 `SWIPE_PORT` 由你自行决定。
4. 在 App「设置 → 远程访问 → 编辑快捷地址与预览令牌」填入：NAS 的 IP 或 Tailscale 地址、令牌、以及你设置的 `SWIPE_PORT` 端口。触发服务使用与 WebDAV 相同的主机，端口按你部署时填的值。

**「令牌」是什么？** 令牌（token）就是**你自己编的一个密码**，用来防止别人随便调用你 NAS 上的预览生成服务。不需要去任何地方申请——第 3 步 `SWIPE_TOKEN` 里填什么字符串（例如 `my-nas-2026`），App 里就填一模一样的，两边一致才能通过校验。

> 若你不想部署服务，令牌不用管，App 也能正常播放与抓帧封面，只是没有批量预生成。网络的局域网 / Tailscale 切换见「多网络环境访问」。

## 本地开发与验证

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze
flutter test
flutter run -d chrome   # 浏览器快速预览 UI（内置演示数据）
```

架构细节见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)，云端构建配置见 `.github/workflows/`。

## 开源协议 / License

本项目为上游衍生作品，沿用其 **GPLv3 + 商业双授权** 模式：

- **开源协议（个人免费使用）**：基于 [GNU General Public License v3.0 (GPL-3.0)](LICENSE) 开源。你可免费使用、学习、修改与分发，但任何衍生或打包分发的应用同样须以 GPL-3.0 开源并公开完整源代码。
- **商业授权**：闭源商用、规避 GPL 义务或商业支持，请联系上游原作者 `youppos`（见 [上游仓库 Issues](https://github.com/youppos/swipe_nas_player/issues)）。

> **English Summary**: A derivative fork of [youppos/swipe_nas_player](https://github.com/youppos/swipe_nas_player), distributed under the same **GPLv3 + Commercial dual license**.

## 免责声明

本项目为个人学习与自用目的的改造版，与原作者 `youppos` 无隶属关系。若原作者提出删除、更名或停止分发的要求，我们将立即删除本仓库及全部 Release 产物，不作异议。
