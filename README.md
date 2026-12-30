<p align="center"><img src="AppScope/resources/base/media/app_icon.png" width="88" alt="Audnext"></p>
<h1 align="center">Audnext for HarmonyOS</h1>
<p align="center">连接自己的 Audnext 站点，在鸿蒙手机和平板上接着听。</p>
<p align="center">
  <a href="https://github.com/hicocos/Audnext-HarmonyOS/releases/tag/0.0.3">下载 0.0.3</a> ·
  <a href="docs/build.md">构建与签名</a> ·
  <a href="CHANGELOG.md">更新日志</a> ·
  <a href="docs/android-parity.md">安卓逐条对照</a> ·
  <a href="https://github.com/hicocos/Audnext">服务端</a> ·
  <a href="https://github.com/hicocos/Audnext-HarmonyOS/issues">反馈</a>
</p>

![登录、深色首页、专辑详情和播放器](docs/screenshots/glass.jpg)

<p align="center">使用虚构书库的 ArkUI 原生预览。<a href="docs/screens.md">查看局域网登录、书架、跟读和折叠屏布局</a></p>

> **0.0.3 适用于 HarmonyOS NEXT 5.0 及以上系统。** 发行页提供源码和未签名的 Release HAP。普通手机不能直接安装未签名文件。请按[构建与签名指南](docs/build.md)使用 DevEco Studio 为自己的设备签名。从 0.0.1 或 0.0.2 升级时，请保留原包名和签名，避免丢失本机数据。

## 连接站点

应用不附带书库。书目、音频、账号和使用权限来自你选择的 Audnext 站点。

- **HTTPS**　输入管理员提供的地址，如 `https://books.example.org`。省略协议时使用 HTTPS。扫码或从相册选码需要完整 HTTPS 地址。私有站点如需自建证书，可在证书提示下为该地址导入管理员提供的 PEM 或 DER 格式 CA。
- **局域网 HTTP**　仅在可信 Wi-Fi 或有线网络中，手动输入如 `http://192.168.1.20:8080` 或 `http://[fd12::8]:8080` 的地址，核对后勾选风险提示。只接受私有 IP。域名和公网地址使用 HTTPS。证书异常不会自动降级。
- **登录**　输入用户名和密码。站点要求首次绑定 Telegram 时再输入 12 位绑定码。站点允许时可注册、重设密码或用积分续期。进入「我的 → 服务器与账号」切换账号或删除本机登录记录。

**HTTP 会明文传输密码、登录凭据和收听内容。请优先使用 HTTPS。** 同一次 Wi-Fi 连接中，能核对设备启动计数、网络标识、站点和端口时可复用授权。有线网络或无法核对启动计数时只在当前应用进程内有效。换网、断开重连、重启设备或手动暂停后需重新确认。暂停期间仍能播放许可有效的本机副本。[查看站点要求与连接边界](docs/protocol.md)

## 日常使用

| 想做的事 | 操作 |
| --- | --- |
| 继续收听 | 在首页横幅左右滑动换书，点「继续收听」才播放。轻点底栏封面可续播并展开播放器，长按或上滑只展开。 |
| 找书 | 在「发现 → 找书」查书名、作者或演播者。按书库和收听状态筛选，可选书名、最近入库或搜索相关度。 |
| 看专辑 | 简介默认展开，长简介可收至四行。横滑切换目录、书签与相关作品，各自保留浏览位置。宽屏上可同时浏览简介和目录。长按章节可加书签或写笔记。 |
| 收藏和编排 | 可收藏整本或单集，在书单混排整本和选集。搜索 `5-12` 可圈选范围，到「已选」核对后添加。同一专辑的选集按原集序归组。 |
| 调节播放 | 目录、倍速、定时、音效、书签和更多位于播放器底部。支持 0.5 到 3 倍速、单书倍速、13 种本地音效、跳过静音与片头片尾。 |
| 睡前与复听 | 按分钟、章数或连播条数定时，支持淡出、到时播完本章和回听睡前片段。可导入带时间的字幕，点封面右下角跟读，也可拖动端点复听片段。 |
| 离线与跨端 | 按站点授权下载。新安装可使用移动流量下载，可在「应用设置 → 网络」开启「仅在 Wi-Fi 下下载」。换设备前先暂停，在「我的 → 进度同步」查看回执或处理冲突。 |
| 管理个人记录 | 查看足迹、日历、收听明细和消息。在书签汇总组合筛选并勾选导出笔记，在账号安全中分卷导出已同步记录。 |
| 外观和桌面 | 液态玻璃下可选网格、点阵或波纹，也可切换经典、深浅色和宽屏侧边播放器。长按桌面图标添加「继续收听」服务卡片，可在应用设置中隐藏卡片的书名、封面和进度。 |

## 与安卓端的对应关系

本版逐条对照了[安卓 0.0.1 至 0.0.32 的 92 条更新](https://github.com/hicocos/Audnext-App/blob/0.0.32/CHANGELOG.md)，也采用了[安卓 0.0.33 源码中的 3 项界面设计](https://github.com/hicocos/Audnext-App/blob/fdc322ca571a187bd22364d5457f57a29b106fb4/CHANGELOG.md)。[95 条对照记录](docs/android-parity.md)列出了鸿蒙端的入口、实现和平台差异。登录和首页随昼夜切换海湾插画，专辑、播放器与底栏跟随封面换色。清透玻璃下可开启声音光效。系统播放器在 API 13 起提供音量事件，API 12 的系统播放通路保留静态效果。

- 原生 ArkTS / ArkUI 界面，Media Kit、Audio Kit 和 C++ 音频处理。与站点使用同源会话，需要管理员开放相应的同源播放和下载权限。独立 App 设备证书登录与此会话分开。
- 鸿蒙 AVSession 向系统提供章节、播放状态、收藏和当前播放列表。锁屏、蓝牙和卡片上可见的按钮由设备决定。安卓厂商播放岛和蓝牙整库浏览没有直接对应的鸿蒙实现。
- 新安装默认开启版本检查，可在「关于 Audnext」关闭。启动或返回前台时每 6 小时最多自动检查一次。点「稍后」将同一版本延后 24 小时。支持手动检查、下载并校验新版 HAP，再通过系统文件选择器保存。公开包仍需自行签名。

## 开发与验证

仓库根目录是 DevEco Studio 工程。配置好 HarmonyOS 命令行工具、JDK 17、Node.js 和 Python 3 后执行以下命令。

```sh
npm ci
npm test
./scripts/build.sh release
python3 scripts/verify_hap.py --stage dist
```

[构建与签名](docs/build.md) · [站点协议](docs/protocol.md) · [验证记录](docs/validation.md) · [真机验收清单](docs/device-checklist.md)

本版已在隔离环境与 [Audnext v0.2.3](https://github.com/hicocos/Audnext/releases/tag/v0.2.3) 联调。尚未完成真机安装、切换物理网络、系统播控、桌面卡片、蓝牙和长时间熄屏验证。

## 隐私与许可

[隐私说明](PRIVACY.md)介绍站点通信、设备存储、权限和数据管理。公开反馈请移除真实账号、Cookie、内网地址、书库内容和签名材料。

本项目采用 [AGPL-3.0](LICENSE)。品牌和界面沿用 Audnext 安卓客户端，海湾与潮汐美术来自 [Audnext Desktop 0.3](https://github.com/hicocos/Audnext-Desktop/tree/beaaca7ef1e5197856ebde98f105f4aed6632fc2/apps/assets)，可用[资源转换脚本](scripts/prepare_artwork.py)生成。功能图标来自 [Kubai Icons](https://github.com/kubai087/kubai-icons)，随应用提供[许可说明](entry/src/main/resources/rawfile/kubai-icons.txt)。
