<p align="center"><img src="AppScope/resources/base/media/app_icon.png" width="88" alt="Audnext"></p>
<h1 align="center">Audnext for HarmonyOS</h1>
<p align="center">连接自己的 Audnext 站点，在鸿蒙手机和平板上接着听。</p>
<p align="center">
  <a href="https://github.com/hicocos/Audnext-HarmonyOS/releases/tag/0.0.1">下载 0.0.1</a> ·
  <a href="docs/build.md">构建与签名</a> ·
  <a href="CHANGELOG.md">更新日志</a> ·
  <a href="https://github.com/hicocos/Audnext">服务端</a> ·
  <a href="https://github.com/hicocos/Audnext-HarmonyOS/issues">反馈</a>
</p>

> **首个公开版本 0.0.1** 面向 HarmonyOS NEXT 5.0 及以上系统。发布页提供源码和**未签名的 Release HAP**。下载后不能直接安装到普通手机。请按[构建与签名指南](docs/build.md)在 DevEco Studio 中为自己的设备签名。熄屏长播、蓝牙和来电中断等[真机场景](docs/device-checklist.md)仍待验证。

<p align="center">
  <img src="docs/screenshots/login.jpg" width="23%" alt="填写站点地址">
  <img src="docs/screenshots/home.jpg" width="23%" alt="首页与最近收听">
  <img src="docs/screenshots/discover.jpg" width="23%" alt="发现与随心听">
  <img src="docs/screenshots/player.jpg" width="23%" alt="沉浸式播放器">
</p>
<p align="center">ArkUI 原生预览，使用虚构书目。<a href="docs/screens.md">查看深色、字幕、书架和大屏布局</a></p>

## 开始收听

1. 输入管理员提供的站点地址，例如 `https://books.example.org`。手动输入可以省略 `https://`，扫码需要完整的 HTTPS 地址。站点证书须受系统信任。
2. 登录已有账号。站点允许注册时也可以在应用内创建账号。书籍、封面、声音和访问权限来自所连接的站点，应用不附带书库。
3. 在首页点「继续收听」，或在「发现 → 找书」搜索书名、作者和演播者。轻点底部中央封面可续播，长按或上滑只展开播放器。
4. 换设备前先暂停，在「我的 → 进度同步」查看站点回执。若两端各有新进度，可选择本机位置、服务器位置或指定整书时间。

## 常用功能

- **播放器**　跨音轨续听、目录搜索与跳章、0.5 至 3 倍速、按专辑记忆倍速、片头片尾跳过。双击封面左右两侧可快退、快进，双击中间可暂停或继续。
- **睡前与复听**　按时间、章节或选集数量暂停，支持淡出和回到睡前位置。导入带时间的字幕可逐句跟读，拖动两个端点可复听选定片段。
- **音效**　可选清澈人声、音量均衡等 13 种本地音效和跳过静音。设备或音源不支持时会提示并尝试使用系统原声播放。
- **书架**　收藏专辑或单集，在书单里混排整本和选集，拖动手柄调整顺序。长按播放器封面写笔记，书签汇总支持查找、处理冲突和导出。
- **离线收听**　有权下载时从详情页、播放器或书单添加。默认只在 Wi-Fi 下下载。断网后可搜索有效副本、打开已缓存的书单。联网后按站点许可补传进度。
- **账号与足迹**　切换站点与账号，查看站内消息、历史、收听统计和日历。支持管理设备、反馈问题和导出个人记录，具体入口取决于站点能力。
- **外观**　采用与 [Android 0.0.32](https://github.com/hicocos/Audnext-App/releases/tag/0.0.32) 一致的页面布局、云朵标志、潮汐背景和底栏交互。可切换液态玻璃和经典主题、深浅色、降低透明度与减弱动效。宽屏可以并排显示书库和播放器。

## 兼容性

应用通过 HTTPS 同源会话连接站点。请让管理员开放相应的网页播放或下载权限。首版仅支持 HTTPS，不含局域网明文 HTTP 入口或独立 App 设备证书登录。与 [Audnext v0.2.3](https://github.com/hicocos/Audnext/releases/tag/v0.2.3) 的站点联调结果见[验证记录](docs/validation.md)。

鸿蒙端使用 AVSession 接入系统媒体中心。站点开放音频收藏且系统播放卡片显示爱心时，可从卡片收藏或取消收藏当前单集。锁屏展示和后台能力取决于系统及设备。外观的第五种主题色跟随系统强调色。

可在「关于 Audnext」手动检查更新。自动检查默认关闭，开启后在启动或回到前台时检查，每 6 小时最多一次。点「稍后」后，同一版本在 24 小时内不再弹窗。点「查看更新」将打开 GitHub 发行页。

## 开发

仓库根目录是 DevEco Studio 工程。界面使用 ArkTS 和 ArkUI，播放器使用 Media Kit、Audio Kit 与 C++ 原生音频处理。后台播放和本机同步队列独立于页面。人机验证按站点需要单独开启 ArkWeb 页面。

在已配置鸿蒙命令行工具、JDK 17、Node.js 和 Python 3 的环境中执行以下命令。

```sh
npm ci
npm test
./scripts/build.sh release
python3 scripts/verify_hap.py
```

[完整构建与签名](docs/build.md) · [测试及验证记录](docs/validation.md) · [站点协议](docs/protocol.md) · [真机验收清单](docs/device-checklist.md)

## 隐私和许可

[隐私说明](PRIVACY.md)介绍了站点通信、设备存储、系统权限和数据管理。请勿在公开反馈中附上真实账号、Cookie、书库内容或签名材料。

本项目采用 [AGPL-3.0](LICENSE)。品牌、美术资源和界面设计沿用 Audnext 安卓客户端，功能图标采用 [Kubai Icons](https://github.com/kubai087/kubai-icons)，随应用提供[图标许可说明](entry/src/main/resources/rawfile/kubai-icons.txt)。
