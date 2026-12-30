# 站点协议与实现

## 站点接入

鸿蒙客户端沿用安卓端的同源会话，默认使用 HTTPS。界面和播放器均为鸿蒙原生实现，`transport: "web"` 只指定站点的登录方式。服务端还支持独立 App 入口，播放时要求设备证书（mTLS）和 Bearer 令牌。两种登录方式的凭据、权限和媒体入口须分开处理。

### HTTPS 与私有 CA

省略协议时按 HTTPS 解析。二维码只接受完整的 HTTPS 站点地址。默认由系统验证服务器证书。用户可以选择管理员提供的 PEM 证书链或 DER 证书，客户端解析有效性、重新编码并限制在指定 HTTPS 源的 API 路径下使用。更换地址时清除当前输入的证书。不跳过主机名验证，不自动回退到 HTTP。这里的 CA 用于验证服务器，独立 App 入口使用的客户端身份凭据不适用。

### 局域网 HTTP

**HTTP 明文会话可能被同网人员读取或修改。优先配置 HTTPS。** 仅在熟悉并信任当前 Wi-Fi 或有线网络时，手动输入完整地址，例如 `http://192.168.1.20:8080`。允许 IPv4 私有地址 `10.0.0.0/8`、`172.16.0.0/12`、`192.168.0.0/16` 和 IPv6 本地唯一地址 `fc00::/7`。IPv6 字面量需要方括号。端口范围 1 至 65535，省略时使用 80。域名、公网、回环、链路本地地址、扫码和外部分享跳转不能触发 HTTP 登录。

客户端连接前会显示地址和风险，确认后才请求公开配置。服务端须支持同源 HTTP 会话并正确检查 Origin。隔离联调使用 [Audnext v0.2.3](https://github.com/hicocos/Audnext/releases/tag/v0.2.3) 的 HTTP 模式，`AB_HTTP_ONLY=1` 且 `AB_PUBLIC_ORIGIN` 为空。请勿为此将管理端口或明文服务暴露到公网。若现有站点使用 HTTPS，继续使用 HTTPS。

- [Lan.ts](../entry/src/main/ets/core/Lan.ts) 按规范化的源和当前网络保存许可。只有在获取到有效启动计数与 Wi-Fi 网络标识时，才能跨应用进程恢复同一次连接的许可。断开、换网、重启或手动暂停后需要重新确认。
- [LocalNetwork.ets](../entry/src/main/ets/platform/LocalNetwork.ets) 使用默认网络句柄绑定套接字。发出请求前复核网络、目标 IP 和端口。网络丢失或许可撤销会取消在途请求，暂停在线收听、下载和进度提交。有效本机下载可继续收听。
- [LocalHttp.ts](../entry/src/main/ets/core/LocalHttp.ts) 每次请求单独建立 HTTP/1.1 连接，限定请求头、API 路径、响应长度和分块格式。不解析域名，不接受代理跳转或自动降级。HTTP 使用站点提供的普通登录 Cookie，HTTPS 只使用带 `__Secure-` 前缀的安全 Cookie。两者不互传。
- 站点地址、用户和设备共同组成账户标识。即使主机与端口相同，切换 HTTP 与 HTTPS 也会进入不同的本机数据范围。迁移前应先同步并保存重要记录。

## 同源接口

下表的路径统一加 `/api/v1` 前缀。先核对 [OpenAPI](https://github.com/hicocos/Audnext/blob/main/api/openapi.json) 与目标站点的实际返回，再参考其他客户端。

| 操作 | 接口 | 关键行为 |
| --- | --- | --- |
| 在线状态 | `PUT /me/presence?client=harmonyos&state=…` | 仅在站点声明 `presence_state` 时发送。按前台、前台播放、后台播放或闲置更新。网络恢复后仅上报当前状态，状态不进入同步队列。 |
| 站点检查 | `GET /site` | 读取维护、人机验证、同源播放与下载策略。按站点规则处理 `GEETEST_REQUIRED` |
| 登录和身份 | `POST /auth/login`、`GET /me` | 同一站点、同一账号重登时复用未撤销的 `device_id`，避免重复占用设备名额 |
| 登录前积分续期 | `POST /auth/membership-points`、`POST /auth/renew-membership` | 会员到期后按需查询。天数和最高扣分需由用户确认，续期请求带幂等键并核对回执 |
| 续期和退出 | `POST /auth/refresh`、`POST /auth/logout` | 同一会话的并发请求共用一次凭据刷新。退出前保存未确认事件、关闭播放会话，退出后清除本地凭据 |
| 首页与书架 | `GET /me/library-home`、`GET /me/continue`、`GET /me/shelf` | 分别显示首页汇总、可续听的在听书目、个人收藏。旧站点缺少首页汇总时仍可加载后两项 |
| 单集收藏 | `GET /me/track-favorites/{item_id}`、`PUT` 或 `DELETE /me/track-favorites/{item_id}/{track_id}` | 站点声明 `track_favorites` 时，核对媒体版本和当前音轨。写入响应丢失时重新读取收藏状态 |
| 书单 | `GET /me/collections`、`PUT /me/collections/{id}` | 按站点能力区分整本和选集。保留源音轨标识并核对当前版本。连播换项前重读书单，离线按保存的条目匹配有效副本 |
| 书签 | `/items/{item_id}/bookmarks` | 根据操作发送 POST、PATCH 或 DELETE，保留未确认写入。修订冲突时提供本机与站点记录对照 |
| 专辑设置 | `/items/{item_id}/skip-settings` | 片头和片尾各 0 到 180 秒，提交时核对修订。离线重试沿用原请求和幂等键 |
| 书库与搜索 | `GET /items`、`GET /items/{item_id}` | 用 `q` 搜索有权查看的书目。按当前入口的详情检查书籍状态、媒体版本和 `permissions.play` |
| 播放 | `POST /playback/sessions` | 传当前设备、书目与真实解码能力。通常省略 `start_position`，让站点恢复已确认位置 |
| 进度 | `POST /sync/batches`、`GET /sync/batches/{batch_id}` | 按分支顺序提交。超时先查回执，确认可重传后复用原批次 ID 和正文 |

登录及写入携带精确同源的 `Origin`。业务请求只发送访问 Cookie，刷新用续期 Cookie、同源 `Origin` 和空正文。刷新成功后原子替换两枚凭据。仅允许同源 API 媒体资源，逐一检查重定向、HLS 清单和分片。禁止向其他源转发凭据或跳过证书校验。

## 播放与同步规则

1. **创建和续期。** 使用 `preference: "auto"`，优先直放，按服务端返回的资源切换。遇到 `preparing` 时按 `retry_after_seconds` 等待，用原 `target_id` 查询就绪状态。按 `active_until` 续期。创建、选择目标和续期分别使用新的 `Idempotency-Key`，同一请求重试沿用原键和原文。
2. **定位。** 始终使用整书毫秒 `book_ms`，以会话固定的媒体版本和时间轴计算 `track_ms = book_ms - offset_ms`。例如首轨 60 秒，整书第 75 秒为第二轨第 15 秒。章节可以跨轨，音轨边界不等于章节边界。
3. **连续播放。** 仅当站点声明 `session.track_selection=true` 且当前窗口完全缓冲后，才带 `if_target_id` 预取下一段。遇到 `409 PLAYBACK_TARGET_CHANGED` 丢弃旧结果。当前段剩余实际播放时间不超过 12 秒时，最多预读 256 KiB 直连数据，或读取经验证的 HLS 清单、初始化段与首个分片。只将匹配已选资源、会话客户端和媒体版本的内容交给解码器。预取不推进进度。旧站点选轨只传 `position`。
4. **记录与回执。** 先将真实收听区间和暂停、跳转、停止事件写入本地，拖动跳过的时间不计听时。关闭会话不会保存进度。确认 `durable=true` 并核对批次、分支、事件、序号和请求摘要后，再清理已确认事件。`applied` 表示已更新续播位置，`history_only` 只补历史。遇到 `conflict_pending` 时只暂停相关分支，让读者选择保留的位置。
5. **身份隔离与离线。** 按站点、账号和设备隔离缓存与待同步记录，进度另绑定书目、媒体版本和会话分支。仅在站点策略、书籍可用状态、版本与 `permissions.download` 均允许时提供新下载。校验文件长度、强 ETag 与 SHA-256，区分离线授权期限和同步期限。授权过期后仍允许清理本机副本。
6. **整本听完。** 自然播完后先确认最后的进度回执与同一媒体版本的结尾位置，再更新听完标记。单集连播的边界不触发整本听完。用户手动选择及站点较新状态优先。
7. **缓存。** 首页预览不恢复下载或播放权限。封面持久缓存只接收带可用 ETag 的同源缩略图，站点返回 `no-store` 时不写入持久缓存。下次使用需要授权请求返回匹配 ETag 的 304。非计费网络可预读首排封面。

## 鸿蒙系统接口

AVSession 接收上一章、下一章、定位、倍速、播放和暂停。按资源标识校验系统收藏命令。当前播放列表最多一次发布 50 项，换书时旧条目标识失效。桌面服务卡片仅传递应用生成的操作凭证与卡片标识，主应用校验后才执行命令。卡片不持有站点会话。

GitHub 版本检查和发行文件下载使用无站点凭据的 HTTPS 请求。只接受本仓库非草稿、非预发布的新版本和确定名称的 HAP。仅允许一次跳转到 GitHub 的发行文件域名。最大文件为 24 MiB，保存前校验大小、SHA-256、包名、发行模式及双清单版本。安装前仍须签名。

## 开发参考

| 资料 | 重点 |
| --- | --- |
| [Audnext 站点会话](https://github.com/hicocos/Audnext/blob/main/docs/develop/api.md) · [播放与进度](https://github.com/hicocos/Audnext/blob/main/docs/develop/playback.md) · [接口速查](https://github.com/hicocos/Audnext/blob/main/docs/develop/reference.md) | 核对入口、请求字段、错误码和旧站点兼容行为。示例中独立 App 入口的证书流程与本客户端的同源方案分开阅读 |
| [Android 源码](https://github.com/hicocos/Audnext-App/tree/main/mobile/src/main/java/com/audnext/reader) | 先看 `data/SiteSession.kt`、`data/AudnextApi.kt`，再看 `domain/Timeline.kt`、`playback/PlayerEngine.kt` 和 `sync/SyncEngine.kt` |
| [桌面端站点协议](https://github.com/hicocos/Audnext-Desktop/tree/main/crates/site/src) | 交叉核对 `session.rs`、`media.rs`、`sync.rs` 与 `download.rs` 的同源行为 |
| [网页媒体控制](https://github.com/hicocos/Audnext/blob/main/web/src/components/player/useMediaControls.ts) | 对照播放、暂停、快进、快退和切章的用户操作 |
| [HarmonyOS SDK](https://developer.huawei.com/consumer/cn/sdk/) | 以所选 SDK 版本的文档和真机行为核对 API、权限、媒体格式与后台任务限制 |

这是公开仓库。请将签名材料、私钥、凭据、个人数据、真实书库内容和本机开发说明保留在仓库外。示例使用虚构站点和合成数据。
