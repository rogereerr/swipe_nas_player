# Swipe NAS Player

开源、纯离线优先、跨平台（Android / iOS / 平板 / Chrome 预览）的本地与局域网 NAS 短视频滑动播放器，支持像刷抖音一样流畅浏览本地文件夹与 SMB 共享中的大体积视频，内置防误删待清理箱、冷热数据硬盘瘦身助手、防社死隐私保护及本地大模型（Ollama / LM Studio / vLLM）扩展底座。

## 核心特性

- **纯离线、隐私优先**：无广告、无遥测、无公网上传；SMB 密码与 AI Key 均通过系统级 Keystore / Keychain 加密存储。
- **多数据源直连**：
  - 本地指定目录递归扫描（过滤隐藏目录与 `.swipe_trash`）。
  - 局域网 **SMB v2/v3** 直连：内置 `127.0.0.1` 随机端口 + Token 校验的本地 HTTP `Range` 流式代理（完整支持 `200`/`206`/`416`），让 `media_kit` (`libmpv`) 在 Android / iOS 上丝滑拖动进度条。
  - 预留 WebDAV 数据源接口（v1.1 扩展）。
- **抖音式沉浸刷片体验与 3 实例池防 OOM**：
  - 严格维护 `[prev, current, next]` 最多 3 个活跃播放器实例，划出窗口立即释放解码器内存，下一个视频静默预缓冲首帧。
  - 播放模式：顺序播放、列表循环、单片循环、无重复随机洗牌（预留本地推荐加权模式）。
  - 全套手势：单击暂停/播放、双击红心收藏、水平拖动进度 HUD、右侧区域长按上下拖动 `0.5x ~ 5.0x` 无级变速、双指缩放与平移。
- **边刷边清理（防误删）与硬盘瘦身助手**：
  - 默认删除移入同源根目录 `.swipe_trash/` 待清理箱（支持撤销、恢复与一键清空腾空间），也可在设置中切换为二次确认彻底物理删除。
  - Drift (SQLite) 精确记录播放次数、最后观看时间与完播率；“硬盘瘦身助手”一键筛出 `0 播放` 或长期未看的冷门大文件，支持批量移入待清理箱或导出待 FFmpeg / HandBrake 转码清单。
- **瀑布流与隐私封面缓存**：
  - 响应式适配手机（底部导航 + 2 列）与平板/宽屏（侧边 `NavigationRail` + 3~5 列）。
  - 单并发 LIFO 懒加载封面提取，自动写入 `.nomedia` 隔绝系统相册，并执行 **500 MB LRU** 容量自动淘汰。
- **防社死隐私保护**：
  - 切后台自动暂停并覆盖全屏高斯模糊隐私遮罩，Android 原生支持 `FLAG_SECURE` 防截屏与多任务卡片偷窥。
  - 支持应用 PIN 码与指纹/面容（`local_auth`）解锁。
- **Phase 2 本地大模型（BYOK）底座**：
  - 支持配置局域网 OpenAI 兼容接口（Ollama / LM Studio / vLLM），实现连通性测试与带限流延时的视觉自动打标扩展。

## 架构说明

详细架构请参考 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

## 云端编译与下载 APK（GitHub Actions）

项目已配置 `.github/workflows/build-apk.yml`，每次推送到 `main` 分支都会在 GitHub 云端自动执行：
1. `dart run build_runner build`
2. `flutter analyze` 与 `flutter test`
3. `flutter build apk --release --split-per-abi`

编译完成后，前往仓库的 **Actions** → 最新一次 `Build Android APK` 运行记录 → **Artifacts** 下载 `swipe-nas-player-arm64-v8a-apk` 安装到手机，或在终端执行：

```bash
gh run download --name swipe-nas-player-arm64-v8a-apk
```

## 本地开发与验证

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze
flutter test
# Windows 本机快速预览 UI（加载内置演示数据源）
flutter run -d chrome
```

## 开源协议与商业授权 / License

本项目采用 **GPLv3 + 商业双授权（Dual Licensing）** 模式：

- **开源协议（个人免费使用）**：本项目基于 [GNU General Public License v3.0 (GPL-3.0)](LICENSE) 开源。你可以免费使用、学习、修改和分发本项目，但任何基于本项目的修改、衍生作品或打包分发的应用，均须同样以 **GPL-3.0** 协议开源并公开完整源代码。
- **商业授权（Commercial License）**：如企业或个人希望将本项目集成到**闭源商业应用**中、规避 GPL-3.0 的开源传染义务，或需要专属商业支持与定制，请通过本仓库 [Issues](https://github.com/youppos/swipe_nas_player/issues) 联系作者（`youppos`）获取商业授权。

> **English Summary**: This project is dual-licensed under the **[GNU GPL v3.0](LICENSE)** and a **Commercial License**. Free for personal, educational, and open-source use under GPL-3.0 (derivative works and distributed apps must also be open-sourced under GPL-3.0). For closed-source commercial use, redistribution without GPL-3.0 obligations, or custom licensing, please contact `youppos` via GitHub Issues.
