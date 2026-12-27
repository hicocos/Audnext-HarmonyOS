# Audnext-HarmonyOS

[Audnext](https://github.com/hicocos/Audnext) 的原生鸿蒙听书客户端，面向 HarmonyOS NEXT 手机。首版目标是让读者连接自己的站点，沿用已有账号和书架，在手机上熄屏连听多集，回到电脑后从刚才停下的位置继续听。

> **当前状态 · 开发规划**
>
> 仓库目前只有这份开发说明，尚未创建 DevEco Studio 工程，没有可安装版本。下文列出计划和验收条件，所有真机场景均待验证。

现在需要收听的读者，可用手机浏览器打开已允许网页播放的站点。网页版已接入浏览器媒体控制，熄屏连播和锁屏按键的表现取决于浏览器与系统版本。

## 给接手开发的 AI 和维护者

**第一项任务是做一个能跨集、能续听的原生播放器。** 用一个测试账号、一本至少有两条音轨的书和一个简单的播放页，优先验证后台播放、受保护的音频请求和跨端进度。先把这条路径跑通，再扩展完整界面。

1. 开工前检查当前分支、工作树和已有改动。阅读下方的接口与参考实现，核对目标站点支持的能力。其他客户端和服务端是参考项目，鸿蒙端独立开发。
2. 用 ArkTS 和 ArkUI 建立 Stage 模型工程，记录实际使用的 DevEco Studio、HarmonyOS SDK、目标与最低 API 版本。从全新克隆的仓库验证构建和测试命令，再将工程入口与命令补到本文件。
3. 实现输入 HTTPS 站点、登录、选择书目、从上次位置起播、暂停和续听。将播放会话与进度队列放在页面之外，切换页面或锁屏时保持同一播放器。
4. 用可控的模拟响应测试跨轨定位、凭据续期和回执重试。再用授权测试站点和鸿蒙真机完成下方验收，记录设备、系统版本、提交、结果和待解决问题。
5. 每次交付同步更新本页的当前状态、已验证能力和下一步。区分单元测试、模拟器和真机结果。没有实际执行的场景保留为待验证。

## 开发路线

| 阶段 | 要交付的体验 | 完成标志 |
| --- | --- | --- |
| 播放验证 | 单站点登录、受保护的音频直放与 HLS 播放、熄屏跨集、暂停同步 | 真机能熄屏自动切到下一轨，另一端能从已确认位置续听 |
| 第一期 · 手机内测 | 自定义站点、人机验证、首页、发现、搜索、书架、专辑目录、章节跳转、倍速、睡眠定时、锁屏与蓝牙控制 | 读者从全新安装到找书、收听、退出和再次续听，均能独立完成 |
| 第二期 · 日常使用 | 授权下载、离线回传、字幕跟读、片段复听、按专辑跳过片头片尾、书单连播、单集收藏、书签笔记、多站点多账号、扫码登录 | 断网仍可收听有效副本，联网后正确补传，切换身份不会串用数据 |
| 第三期 · 鸿蒙体验 | 桌面服务卡片、平板与折叠屏布局、系统动效、手机与平板协同 | 根据设备能力验证各项体验，实况窗和跨设备接续先核实系统开放范围与准入要求 |

初步工期按一名熟悉鸿蒙的全职开发者、现有服务端可用且具备真机估算。从开工算起，播放验证约 3～7 天，内测版约 3～5 周，核心功能约 6～10 周，接近 Android 版体验约 2～4 个月。各阶段时间不累加，完成播放验证后重新评估，应用市场审核另计。

## 技术选择

采用独立的原生工程，保留现有 Android、网页和桌面客户端。Android APK 兼容环境和网页可以临时帮助部分读者，单纯封装网页仍需处理后台播放、系统播控和离线授权。首版直接接入鸿蒙系统能力，暂不引入跨平台框架。

| 模块 | 计划使用 | 实现重点 |
| --- | --- | --- |
| 工程与界面 | DevEco Studio、ArkTS、[ArkUI](https://developer.huawei.com/consumer/cn/arkui/) | 用原生组件实现导航、播放器和无障碍交互 |
| 播放 | Media Kit 的 [AVPlayer](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/using-avplayer-for-playback) | 验证直放、HLS、拖动定位、倍速、音频中断和解码失败恢复 |
| 系统播控 | [AVSession Kit](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/avsession-access-scene) | 同步封面、书名、章节和位置，让锁屏、媒体中心与耳机控制同一播放状态 |
| 后台播放 | Background Tasks Kit 的 [长时任务](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/continuous-task) | 播放时维护有效媒体会话和 `audioPlayback` 任务，处理中断、恢复和停止后的释放 |
| 本地数据 | RDB、HUKS | 用事务保存时间轴、同步队列和回执，用系统密钥保护持久化凭据 |
| 系统扩展 | Form Kit | 后续提供显示最近收听内容、可返回播放器的桌面卡片 |

复用现有站点接口、业务规则、设计和测试用例。Android 的 Compose、Media3、Room 需要用鸿蒙能力实现对应功能。桌面端 Rust 中与平台无关的时间轴和同步逻辑可单独评估，先验证工具链、依赖、许可和维护成本。

## 界面与交互

- 底部依次为「首页、发现、播放、书架、我的」，搜索放在页头。首页优先展示「接着听」。
- 轻点中央封面打开播放器，暂停时续播，播放中保持播放。上滑或长按只展开播放器，避免意外出声。
- 沿用云朵标志、封面取色、液态玻璃和沉浸式播放器。适配深色模式、系统字号、降低透明度与减弱动效，保证封面复杂时仍能看清文字和控制键。
- 首次安装不预置站点、账号、书目、音频或字幕。站点没有开放播放或账号无权访问时，显示具体原因。

## 站点接入

首版沿用 Android 和桌面端的 **HTTPS 同源会话**。界面和播放器均为鸿蒙原生实现，`transport: "web"` 只指定站点的登录方式。服务端还支持独立 App 入口，播放时要求设备证书（mTLS）和 Bearer 令牌。两种登录方式的凭据、权限和媒体入口须分开处理。

下表的路径统一加 `/api/v1` 前缀。先核对 [OpenAPI](https://github.com/hicocos/Audnext/blob/main/api/openapi.json) 与目标站点的实际返回，再参考其他客户端。

| 操作 | 接口 | 关键行为 |
| --- | --- | --- |
| 站点检查 | `GET /site` | 读取维护、人机验证、同源播放与下载策略。按站点规则处理 `GEETEST_REQUIRED` |
| 登录和身份 | `POST /auth/login`、`GET /me` | 同一站点、同一账号重登时复用未撤销的 `device_id`，避免重复占用设备名额 |
| 续期和退出 | `POST /auth/refresh`、`POST /auth/logout` | 同一会话的并发请求共用一次凭据刷新。退出前保存未确认事件、关闭播放会话，退出后清除本地凭据 |
| 首页与书架 | `GET /me/library-home`、`GET /me/continue`、`GET /me/shelf` | 分别显示首页汇总、可续听的在听书目、个人收藏。旧站点缺少首页汇总时仍可加载后两项 |
| 书库与搜索 | `GET /items`、`GET /items/{item_id}` | 用 `q` 搜索有权查看的书目。按当前入口的详情检查书籍状态、媒体版本和 `permissions.play` |
| 播放 | `POST /playback/sessions` | 传当前设备、书目与真实解码能力。通常省略 `start_position`，让站点恢复已确认位置 |
| 进度 | `POST /sync/batches`、`GET /sync/batches/{batch_id}` | 按分支顺序提交。超时先查回执，确认可重传后复用原批次 ID 和正文 |

登录及写入携带精确同源的 `Origin`。业务请求只发送访问 Cookie，刷新用续期 Cookie、同源 `Origin` 和空正文。刷新成功后原子替换两枚凭据。仅允许同源 API 媒体资源，逐一检查重定向、HLS 清单和分片。禁止向其他源转发凭据或跳过证书校验。

## 播放与同步规则

1. **创建和续期。** 使用 `preference: "auto"`，优先直放，按服务端返回的资源切换。遇到 `preparing` 时按 `retry_after_seconds` 等待，用原 `target_id` 查询就绪状态。按 `active_until` 续期。创建、选择目标和续期分别使用新的 `Idempotency-Key`，同一请求重试沿用原键和原文。
2. **定位。** 始终使用整书毫秒 `book_ms`，以会话固定的媒体版本和时间轴计算 `track_ms = book_ms - offset_ms`。例如首轨 60 秒，整书第 75 秒为第二轨第 15 秒。章节可以跨轨，音轨边界不等于章节边界。
3. **连续播放。** 仅当站点声明 `session.track_selection=true` 且当前窗口完全缓冲后，才带 `if_target_id` 预取下一段。遇到 `409 PLAYBACK_TARGET_CHANGED` 丢弃旧结果。预取不推进进度。旧站点选轨只传 `position`。
4. **记录与回执。** 先将真实收听区间和暂停、跳转、停止事件写入本地，拖动跳过的时间不计听时。关闭会话不会保存进度。确认 `durable=true` 并核对批次、分支、事件、序号和请求摘要后，再清理已确认事件。`applied` 表示已更新续播位置，`history_only` 只补历史。遇到 `conflict_pending` 时只暂停相关分支，让读者选择保留的位置。
5. **身份隔离与离线。** 按站点、账号和设备隔离缓存与待同步记录，进度另绑定书目、媒体版本和会话分支。仅在站点策略、书籍可用状态、版本与 `permissions.download` 均允许时提供新下载。校验文件长度、强 ETag 与 SHA-256，区分离线授权期限和同步期限。授权过期后仍允许清理本机副本。

## 真机验收清单

以下七项用于手机内测前的验收。使用专门的测试账号和有权使用的音频。每项记录实际结果，失败时保留脱敏后的复现步骤。

- [ ] **熄屏两小时**。自动跨越多集，锁屏能看到当前书名和章节，耳机可以暂停、继续和切集。解锁后页面与实际播放一致。
- [ ] **直放和 HLS**。分别验证起播、拖动、跨轨和结尾。检查受保护的清单与每个分片都能读取，凭据不会发往其他站点。
- [ ] **网络和续期**。播放中切换 Wi-Fi 与移动网络，短暂断网后恢复。分别触发登录凭据到期和播放会话续期，确认不会重头播放或重复计时。
- [ ] **中断和恢复**。来电时按系统音频焦点暂停，挂断后尊重用户原先的暂停状态。蓝牙断开不意外外放，睡眠定时到点停止并保存位置。
- [ ] **跨端续听**。手机在第二轨中途暂停，确认同步成功后，在网页或桌面端用同一账号打开同一本书。核对章节和位置，再反向验证一次。
- [ ] **断网与冲突**。模拟服务端已收批次但响应丢失，重启后查回执，不重复记录听时。两台设备分别推进进度时，能展示冲突并保留读者选择。
- [ ] **账号与权限**。切换账号后看不到上一账号的书架、缓存和进度。撤销播放权限后提示原因，未开放下载时隐藏新增下载入口。

## 开发参考

| 资料 | 重点 |
| --- | --- |
| [Audnext 站点会话](https://github.com/hicocos/Audnext/blob/main/docs/develop/api.md) · [播放与进度](https://github.com/hicocos/Audnext/blob/main/docs/develop/playback.md) · [接口速查](https://github.com/hicocos/Audnext/blob/main/docs/develop/reference.md) | 核对入口、请求字段、错误码和旧站点兼容行为。示例中独立 App 入口的证书流程与首版同源方案分开阅读 |
| [Android 源码](https://github.com/hicocos/Audnext-App/tree/main/mobile/src/main/java/com/audnext/reader) | 先看 `data/SiteSession.kt`、`data/AudnextApi.kt`，再看 `domain/Timeline.kt`、`playback/PlayerEngine.kt` 和 `sync/SyncEngine.kt` |
| [桌面端站点协议](https://github.com/hicocos/Audnext-Desktop/tree/main/crates/site/src) | 交叉核对 `session.rs`、`media.rs`、`sync.rs` 与 `download.rs` 的同源行为 |
| [网页媒体控制](https://github.com/hicocos/Audnext/blob/main/web/src/components/player/useMediaControls.ts) | 对照播放、暂停、快进、快退和切章的用户操作 |
| [HarmonyOS SDK](https://developer.huawei.com/consumer/cn/sdk/) | 以所选 SDK 版本的文档和真机行为核对 API、权限、媒体格式与后台任务限制 |

这是公开仓库。请将签名材料、私钥、凭据、个人数据、真实书库内容和本机开发说明保留在仓库外。示例使用虚构站点和合成数据。
