# 鸿蒙端 0.0.2 界面预览

以下界面来自 HarmonyOS SDK 的 ArkUI Previewer。站点、账号、书目、示例封面、字幕、收听时长和播放状态均用于演示。预览时在独立工程副本提供示例数据，发行包中没有示例账号、音频或书库。不同设备的字体、模糊效果和系统安全区可能有差别。

## 连接站点

扫码和省略协议时使用 HTTPS。连接局域网 HTTP 站点需要手动输入私有 IP 和端口，阅读明文风险后确认。网络授权暂停时可从账号页重新确认。

| 登录 | 局域网 HTTP 风险提示 | 连接暂停后 |
| --- | --- | --- |
| ![海湾登录页](screenshots/login.jpg) | ![核对站点和风险](screenshots/http.jpg) | ![未加密标识及确认连接入口](screenshots/resume-http.jpg) |

## 找书和整理书架

| 首页 | 发现 | 找书 |
| --- | --- | --- |
| ![首页续听横幅](screenshots/home.jpg) | ![随心听](screenshots/discover.jpg) | ![找书排序和分页](screenshots/find.jpg) |

| 专辑 | 书架 | 书单选集 |
| --- | --- | --- |
| ![专辑详情](screenshots/detail.jpg) | ![书架在听](screenshots/shelf.jpg) | ![从书库挑选整本或单集](screenshots/collection.jpg) |

## 收听和记录

| 播放器 | 音效 | 睡眠定时 |
| --- | --- | --- |
| ![播放器与六个工具](screenshots/player.jpg) | ![清澈人声和快节奏](screenshots/play-sound.jpg) | ![按分钟定时与播完本章](screenshots/timer.jpg) |

| 字幕跟读 | 片段复听 | 导出笔记 |
| --- | --- | --- |
| ![字幕跟读](screenshots/captions.jpg) | ![复听起点与终点](screenshots/play-repeat.jpg) | ![选择要导出的笔记](screenshots/notes.jpg) |

| 收听足迹 | 消息中心 | 我的 |
| --- | --- | --- |
| ![近七天和近三十天](screenshots/journal.jpg) | ![站内消息和公告](screenshots/messages.jpg) | ![个人设置入口](screenshots/profile.jpg) |

## 外观与更新

液态玻璃默认使用波纹。在「我的 → 应用设置 → 外观」或登录页右上角可选择网格、点阵或波纹。降低透明度后停用背景，减弱动效会关掉触点折射。

| 点阵和外观设置 | 玻璃网格 | 深色波纹 |
| --- | --- | --- |
| ![点阵背景与预览](screenshots/settings.jpg) | ![网格首页](screenshots/grid.jpg) | ![波纹首页](screenshots/home-dark.jpg) |

| 深色播放器 | 离线更新日志 |
| --- | --- |
| <img src="screenshots/player-dark.jpg" width="324" alt="深色播放器"> | <img src="screenshots/changelog.jpg" width="324" alt="离线更新日志"> |

「关于 Audnext → 更新日志」可离线查看本客户端的历次版本。点版本标题可打开对应的 GitHub 发行页。

## 宽屏

![宽屏登录](screenshots/login-wide.jpg)

窗口足够宽时，播放器可以留在右侧。左侧可以浏览首页和找书。可在应用设置中关闭宽屏侧边播放器。

![首页与侧边播放器](screenshots/beside.jpg)

![找书与侧边播放器](screenshots/beside-list.jpg)

## 折叠屏布局

竖向半折时，左侧可滚动阅读简介，右侧可独立翻看目录、书签和相关作品。横向半折时，封面放在折痕上方，播放控件放在下方。窗口宽度不足或不能识别折痕时，按窗口大小排版。

下图由 ArkUI Previewer 使用模拟的单条折痕坐标生成。真机上的姿态识别、旋转和切换窗口仍需验收。

| 竖向半折的专辑页 | 横向半折的播放器 |
| --- | --- |
| <img src="screenshots/detail-fold.jpg" width="660" alt="折痕两侧的专辑和目录"> | <img src="screenshots/player-tabletop.jpg" width="350" alt="半折时分开封面和播控"> |

[安卓更新日志逐条对照](android-parity.md) · [返回首页](../README.md)
