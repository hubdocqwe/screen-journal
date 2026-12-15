# 屏迹（ScreenJournal）

本机屏幕记录与工作回看工具：每 15 秒自动截图、压缩存储、重复画面跳过、图库时间线、OCR 全文搜索、应用使用记录、热力图、模板/AI 日报，全部数据保存在自己的电脑上。免费、无订阅、无遥测。

> 自建替代「小黑日报助手」的付费记录限制：本地记录不限量，AI 日报使用你自己的 OpenAI 兼容 API Key（可选）。

## 功能

- **自动截图**：默认 15 秒一张（可选 15 秒 ~ 30 分钟），支持多显示器、自定义时段、开机自启动。
- **智能省空间**：HEIC（默认质量 0.7）压缩；感知哈希（dHash）跳过重复画面；默认保留 90 天 / 上限 80GB，可改可关；清理只作用于屏迹自己保存的截图。
- **自动暂停**：键鼠空闲超过阈值、锁屏、休眠时自动暂停；支持排除指定应用（如密码管理器）。
- **图库与时间线**：按日期浏览缩略图、大图查看、前后翻页、Finder 显示、删除；兼容只读索引 `~/xiaohei-daily` 里小黑日报的旧截图（`XHDyyyyMMddHHmmss.png`）。
- **OCR 搜索**：Vision 本地中英文识别，支持按屏幕文字搜索（SQLite FTS5）。
- **应用记录与热力图**：统计前台应用使用时长；日历热力图展示每日活跃度。
- **日报**：本地模板日报（应用使用、屏幕时间线、OCR 摘录）；配置 API Key 后可调用 OpenAI 兼容接口生成 AI 日报，可复制/导出 Markdown。
- **自动更新**：通过 GitHub Releases 检查并自动下载、SHA256 校验、替换重启。

## 系统要求

- macOS 14.0 及以上（当前构建目标为 x86_64，适配本机 Intel Mac）。
- 首次运行需要授予「屏幕录制」权限（系统设置 → 隐私与安全性 → 屏幕录制）。

## 目录结构

```
ScreenJournal/
├── Sources/ScreenJournal/
│   ├── App/            # @main 入口、AppDelegate
│   ├── Models/         # 配置（UserDefaults）、通用工具
│   ├── Services/       # 数据库、截图、捕获引擎、OCR、日报、更新
│   └── Views/          # SwiftUI 界面
├── Resources/          # Info.plist、AppIcon.icns
├── scripts/
│   ├── setup_signing.sh   # 生成本地自签名代码签名证书（更新后保留屏幕录制权限）
│   ├── make_icon.sh       # 从 make_icon.swift 生成 AppIcon.icns
│   ├── build_app.sh       # 编译 + 组装 dist/屏迹.app + 签名
│   ├── install.sh         # 构建并安装到 /Applications/屏迹.app
│   └── release.sh         # 发版：打 zip + sha256，推送 GitHub，创建 Release
└── build/ dist/        # 构建产物（已 gitignore）
```

无第三方依赖，仅使用系统框架：SwiftUI / AppKit、ScreenCaptureKit、ImageIO、Vision、SQLite3、CryptoKit、Security、ServiceManagement。

## 构建与安装

```bash
cd ScreenJournal

# 1) 可选但推荐：生成本地固定的代码签名证书（只需一次）
#    证书放在独立钥匙串 ~/Library/Keychains/ScreenJournal.keychain-db，
#    避免 codesign 弹钥匙串密码框；更新后“屏幕录制”权限也能保留
scripts/setup_signing.sh

# 2) 构建并安装到 /Applications/屏迹.app，然后启动
scripts/install.sh
```

也可以只构建不安装：`scripts/build_app.sh`，产物在 `dist/屏迹.app`。

编译方式：`swiftc` 直接编译全部 Swift 源文件（不依赖 SwiftPM / Xcode）。脚本 `scripts/toolchain_env.sh` 做了两处本机工具链兼容处理：

- 本机 Command Line Tools 同时存在 `usr/include/swift/module.modulemap` 和 `bridging.modulemap`（重复定义 `SwiftBridging` 模块），构建时在 `~/Library/Caches/ScreenJournalToolchainShadow` 建一个只暴露 `bridging.modulemap` 的影子资源目录并通过 `-resource-dir` 使用，不改动系统文件。
- CLT 的 15.x SDK 接口由略有差异的编译器构建，当前编译器（6.0.3.1.10）拒绝加载，因此优先使用 `MacOSX14.5.sdk`（Swift 5.10 接口，可被当前编译器接受），部署目标仍为 macOS 14.0。

首次编译会花一两分钟编译系统 SwiftUI 接口模块，之后复用 `~/Library/Caches/ScreenJournalModuleCache` 缓存，增量构建只需几秒。设置 `SJ_OPT=-Onone` 可更快迭代，`SJ_OPT=-O` 用于发布。

首次启动会弹出引导：

1. 点击「授权屏幕录制」，到「系统设置 → 隐私与安全性 → 屏幕录制」勾选「屏迹」。
2. 如果已勾选但仍未生效，点击「重启屏迹」。
3. 点击「开始使用」，菜单栏出现相机图标即开始自动记录。

## 数据位置

- 应用数据/数据库：`~/Library/Application Support/ScreenJournal/db.sqlite`
- 新截图：`~/Pictures/屏迹/YYYY/MM/DD/HHmmss_<displayID>.heic`（可在设置中修改）
- 旧截图：`/Users/demo/xiaohei-daily`（只读索引，不移动、不删除）
- AI API Key：macOS 钥匙串（service `com.hubdocqwe.screenjournal`，account `ai-api-key`）
- 更新缓存：系统临时目录（安装完成后自动清理）

## 发布与自动更新

发布到 GitHub Releases（仓库 `hubdocqwe/screen-journal`，公开仓库以便免登录下载更新）：

```bash
scripts/release.sh 0.1.1
```

脚本会：更新 `Resources/Info.plist` 版本号 → 构建并签名 → 打包 `dist/ScreenJournal-vX.Y.Z.zip` 与 `.sha256` → 提交并推送 git → `gh release create` 上传 zip 与校验文件。

应用内「设置 → 关于与更新 → 检查更新」按以下顺序取更新：

1. **GitHub Pages 更新清单**（主通道）：`https://hubdocqwe.github.io/screen-journal/appcast.json`，镜像 `https://raw.githubusercontent.com/hubdocqwe/screen-journal/main/docs/appcast.json`。清单指向 `docs/downloads/ScreenJournal-vX.Y.Z.zip` 及 `.sha256`。
2. **GitHub Releases Atom feed**（兜底）：`https://github.com/hubdocqwe/screen-journal/releases.atom`。

本机网络环境下 GitHub Releases 的资源下载域名（`release-assets.githubusercontent.com`）经常超时，且未登录的 REST API 很容易 403，所以走 Pages 静态文件。下载后校验 SHA256、解压并用临时脚本替换 `屏迹.app` 后重启；下载超时设为 300 秒（Pages 可能限速到 ~20 KB/s）。自动检查默认开启（每 24 小时最多一次）。

`scripts/release.sh` 会自动把 zip/sha 复制到 `docs/downloads/`、生成 `docs/appcast.json`、提交推送、启用 Pages，并创建 GitHub Release。若某次 `git push` 因网络超时失败，重跑 `git push origin main --tags` 即可；`gh release create` 通常不受影响。

## 隐私与安全

- 默认完全本地；只有在你点击 AI 日报或检查更新时才会发起网络请求。
- 所有 SQL 均使用 `sqlite3_bind_*` 参数绑定，不做字符串拼接。
- 清理逻辑仅删除屏迹自己保存目录下的 self 截图，旧图目录永远是只读。
- 不接入任何统计/遥测 SDK。

## 常用排错

- **截图失败/提示未授权**：系统设置里移除再重新勾选「屏迹」，或重启应用。
- **更新后权限丢失**：确认 `scripts/setup_signing.sh` 已执行且 `security find-identity -v -p codesigning` 能看到 `ScreenJournal Local Signing`；若使用 ad-hoc 签名，更新后重新授权即可。
- **开机自启动失败**：需将应用放在 `/Applications` 下再开启。
- **AI 日报报错**：检查 Base URL 是否以 `/v1` 结尾、模型名是否正确、Key 是否有效及余额。
