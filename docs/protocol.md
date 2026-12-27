# 站点协议与实现

## 站点接入

鸿蒙客户端沿用 Android 和桌面端的 **HTTPS 同源会话**。界面和播放器均为鸿蒙原生实现，`transport: "web"` 只指定站点的登录方式。服务端还支持独立 App 入口，播放时要求设备证书（mTLS）和 Bearer 令牌。两种登录方式的凭据、权限和媒体入口须分开处理。

下表的路径统一加 `/api/v1` 前缀。先核对 [OpenAPI](https://github.com/hicocos/Audnext/blob/main/api/openapi.json) 与目标站点的实际返回，再参考其他客户端。

| 操作 | 接口 | 关键行为 |
| --- | --- | --- |
| 站点检查 | `GET /site` | 读取维护、人机验证、同源播放与下载策略。按站点规则处理 `GEETEST_REQUIRED` |
| 登录和身份 | `POST /auth/login`、`GET /me` | 同一站点、同一账号重登时复用未撤销的 `device_id`，避免重复占用设备名额 |
| 续期和退出 | `POST /auth/refresh`、`POST /auth/logout` | 同一会话的并发请求共用一次凭据刷新。退出前保存未确认事件、关闭播放会话，退出后清除本地凭据 |
| 首页与书架 | `GET /me/library-home`、`GET /me/continue`、`GET /me/shelf` | 分别显示首页汇总、可续听的在听书目、个人收藏。旧站点缺少首页汇总时仍可加载后两项 |
| 单集收藏 | `GET /me/track-favorites/{item_id}`、`PUT` 或 `DELETE /me/track-favorites/{item_id}/{track_id}` | 站点声明 `track_favorites` 时，核对媒体版本和当前音轨。写入响应丢失时重新读取收藏状态 |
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

## 开发参考

| 资料 | 重点 |
| --- | --- |
| [Audnext 站点会话](https://github.com/hicocos/Audnext/blob/main/docs/develop/api.md) · [播放与进度](https://github.com/hicocos/Audnext/blob/main/docs/develop/playback.md) · [接口速查](https://github.com/hicocos/Audnext/blob/main/docs/develop/reference.md) | 核对入口、请求字段、错误码和旧站点兼容行为。示例中独立 App 入口的证书流程与首版同源方案分开阅读 |
| [Android 源码](https://github.com/hicocos/Audnext-App/tree/main/mobile/src/main/java/com/audnext/reader) | 先看 `data/SiteSession.kt`、`data/AudnextApi.kt`，再看 `domain/Timeline.kt`、`playback/PlayerEngine.kt` 和 `sync/SyncEngine.kt` |
| [桌面端站点协议](https://github.com/hicocos/Audnext-Desktop/tree/main/crates/site/src) | 交叉核对 `session.rs`、`media.rs`、`sync.rs` 与 `download.rs` 的同源行为 |
| [网页媒体控制](https://github.com/hicocos/Audnext/blob/main/web/src/components/player/useMediaControls.ts) | 对照播放、暂停、快进、快退和切章的用户操作 |
| [HarmonyOS SDK](https://developer.huawei.com/consumer/cn/sdk/) | 以所选 SDK 版本的文档和真机行为核对 API、权限、媒体格式与后台任务限制 |

这是公开仓库。请将签名材料、私钥、凭据、个人数据、真实书库内容和本机开发说明保留在仓库外。示例使用虚构站点和合成数据。
