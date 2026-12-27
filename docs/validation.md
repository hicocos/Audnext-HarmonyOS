# 鸿蒙 0.0.2 验证记录

适用版本为 0.0.2，构建号 2，最低 API 12，目标 API 18。使用 Linux x64、HarmonyOS SDK 5.1.0.125 与 Hvigor 5.18.5。[构建指南](build.md)列出了工具版本和签名方法。[0.0.1 历史记录](https://github.com/hicocos/Audnext-HarmonyOS/blob/0.0.1/docs/validation.md)单独保留。

## 验证范围

| 环节 | 结果 | 范围 |
| --- | --- | --- |
| ArkTS 与原生模块 | Debug 与 Release 均构建成功 | ArkUI、Form Kit、AVSession 与本机音频库 |
| Code Linter | 1 条性能建议 | 发现页推荐卡使用 `LazyForEach`、邻页缓存和增量更新。建议的组件复用方案在 V2 状态管理下需要 API 18，本版兼容 API 12 |
| Release HAP | 成品检查通过 | 版本、权限、服务卡片、字节码、双架构音频库、SHA-256 及应用内更新校验 |
| 主机 | 184 项通过，后续按改动补查 | Node.js 22.24.0，核心逻辑、SQLite 和系统接口适配。含局域网授权、升级偏好、连播、预读、过期账号续期和更新校验 |
| 原生音频 | 6 组通过 | 输出音量窗口、13 种音效、六种采样率、静音跳过、音频格式与并发队列 |
| 原生解码与输出控制 | 5 组通过 | 主机模拟解码回调、文件描述符、回环音频、耳机断开与缓冲不足 |
| HTTPS 站点联调 | 11 组通过 | 本机隔离部署的 [Audnext v0.2.3](https://github.com/hicocos/Audnext/releases/tag/v0.2.3)，临时账号和合成音频 |
| HTTP 站点联调 | 2 组通过 | 真实同源 HTTP 请求、凭据轮换、条件封面、书签和音轨解码，网络切换使用适配器模拟 |
| ArkUI Previewer | 已生成[手机与平板图集](screens.md) | 原生页面与虚构书目，模拟折痕。含昼夜主题、手动 HTTP 确认、选集、笔记、足迹、字幕、定时和宽屏并排布局 |
| 真机 | 尚未执行 | 未连接设备，无正式签名材料。详见[真机验收清单](device-checklist.md) |

[安卓更新日志对照表](android-parity.md)列的是入口、实现和平台差异。该表没有把 95 条记录计为 95 项已通过的真机验证。多时区和内存检查命令供开发者按需复现，0.0.2 的结果只统计实际运行的项目。

在上述主机检查之后，新增折痕坐标和首次打开失败后保留播放位置的检查。针对这些改动及系统点播、单集收藏、书单、定时、字幕索引和设置迁移，单独执行了 11 项相关检查，均通过。其中 9 项与先前覆盖的场景重叠。

## 复跑主机和原生测试

在仓库根目录运行以下命令。推荐使用 Node.js 22.13 或以上版本，以便运行内置 SQLite 测试。Node.js 18 可以运行其余主机测试。

```sh
npm ci
npm test
npm run test:native
npm run test:driver
```

- `npm test` 使用 TypeScript 编译与应用共用的核心模块。控制器、数据库和系统播控测试读取生产 ArkTS 源码，替换依赖系统的接口。SQLite 用例验证升级、索引、事务回滚和分页。
- `test:native` 需要支持 C++17 的主机编译器。可用 `CXX` 指定路径。
- `test:driver` 还需要 SDK 头文件。设置 `DEVECO_SDK_HOME`，或直接将 `OHOS_NATIVE_HOME` 指向包含 `sysroot` 的 Native SDK 目录。

多时区复跑可使用以下命令。

```sh
for zone in Asia/Shanghai UTC America/New_York Europe/Berlin Asia/Kolkata
do
  TZ="$zone" npm test || exit 1
done
```

在支持这些检查器的 Linux 主机上，以下命令可复现解码控制的内存与线程检查。

```sh
mkdir -p .cache/tests
src=entry/src/main/cpp
sdk="${OHOS_NATIVE_HOME:-$DEVECO_SDK_HOME/default/openharmony/native}"
for checks in address,undefined thread
do
  c++ -std=c++17 -pthread -O1 -g -fno-omit-frame-pointer -no-pie -fsanitize="$checks" \
    -I"$src" -idirafter "$sdk/sysroot/usr/include" \
    "$src/Effects.cpp" "$src/Pcm.cpp" "$src/Decoder.cpp" tests/native/driver.cpp \
    -o ".cache/tests/driver-$checks" || exit 1
  ".cache/tests/driver-$checks" || exit 1
done
```

## 复跑站点联调

需要 Docker Engine、Docker Compose 插件、Git、curl、sha256sum 和包含 `libmp3lame` 的 FFmpeg。测试会下载服务端镜像，并在本机创建临时容器和卷。首次运行需预留镜像空间。

```sh
npm run test:station
npm run test:lan
```

也可用 `FFMPEG` 指定可执行文件，用 `AUDNEXT_SOURCE` 指向包含固定提交 `2454f1a33207932908b882de2e915dc67b21508d` 的 Audnext 服务端 Git 仓库。本次使用本地 Git 读取固定版本的配置。

[启动脚本](../tests/station/run.sh)使用随机项目名、空目录、独立卷和本机临时端口。只监听 `127.0.0.1`，校验两份配置文件的 SHA-256，并为测试 HTTPS 连接读取该临时站点的证书。测试要求站点处于未初始化状态，完成后移除本次创建的容器和卷。

联调使用客户端核心代码和实际的 ArkTS 回环媒体服务。Node.js 提供本机 TCP 套接字与系统接口适配，FFmpeg 解码两条合成噪声音轨及 HLS 分片。播放状态机由可控时钟驱动。以下数字用于复现接口行为，设备解码、音频输出与后台调度另行验收。

### HTTPS

1. 初始化、登录、扫描、并发凭据续期和封面加载后，核对收藏、笔记和混合书单。
2. 从第一轨跳到第二轨第 15 秒，提交两秒收听，核对新 HLS 会话从整书 77,024 毫秒处恢复。轨道时长取自服务端时间轴，可能包含 MP3 编码补齐的样本。
3. 人为延迟同步提交 350 毫秒，在同一专辑连续播放选集，验证没有产生额外冲突。
4. 丢弃一次成功的同步响应，重建同步器查询回执，确认没有重复提交。分别选择服务器 83 秒、本机 25 秒和指定 45 秒，核对最终位置。
5. 站点授权后下载并校验文件，在断网状态跨轨收听到 81 秒。恢复网络后确认站点进度，随后撤销许可并验证无法继续用旧授权播放，最后清理本机副本。
6. 使用合成图片验证头像授权、上传、读取与移除。
7. 提交临时反馈，读取收听统计和导出的账号记录。
8. 退出并重新登录，验证清理凭据及复用原设备编号。
9. 通过 ArkTS 的 Reader、Books、HarmonyTransport、SystemVault 和 HarmonyOutput 登录并播放，模拟耳机断开、应用销毁和重新启动。核对静音、暂停、原设备编号、73,500 毫秒续听位置和 1.25 倍速。RCP、Asset Store、AVPlayer 及窗口等系统接口由主机适配器提供。
10. 收藏正在播放的第二条音轨，重新启动后读取收藏，取消收藏并核对站点记录。
11. 丢弃站点已确认的收藏响应，验证应用重新读取结果并正确显示已收藏，未重复提交。另用模拟接口验证锁屏卡片切换音轨、过期按键和不支持收藏指令的设备。

### 局域网 HTTP

使用同一固定版站点的独立 HTTP 部署，Docker 仍只监听回环地址。主机适配器把测试私有地址映射至本地临时端口，模拟鸿蒙网络句柄、Wi-Fi 连接与网络丢失，业务请求由应用的 HTTP 实现发送。

1. 读取封面后按 ETag 核对 304，创建、编辑、重新读取和删除书签。核对 PATCH 和 DELETE 的请求语义。
2. 授权前确认没有发出请求。授权后登录并轮换凭据，核对同一次 Wi-Fi 的授权恢复、音频直放、网络丢失后暂停、手动撤销及登出。音频解码得到 720,620 字节。物理网络切换与套接字绑定需要鸿蒙真机验收。

## 原生界面与发行包

ArkUI Previewer 读取实际编译的页面，临时副本注入演示书库、虚构封面和播放状态。发行构建使用干净的源码副本。以下命令用于静态检查与发布包核对。

```sh
mkdir -p .cache
codelinter -f json -o .cache/lint.json entry/src/main/ets
./scripts/build.sh release
python3 scripts/verify_hap.py --stage dist
(cd dist && sha256sum --check SHA256SUMS)
```

[成品检查脚本](../scripts/verify_hap.py)校验 ZIP 文件、清单、版本、权限、原生库、资源清单和常见误打包标记。0.0.2 还会检查动态服务卡片的入口、尺寸、组件清单及独立字节码。

在主机上将当前版本的更新校验器的比较基准设为 0.0.1（构建号 1），实际的 0.0.2 HAP 通过了校验。应用内下载和文件校验从 0.0.2 开始提供，0.0.1 仍需打开发行页下载。

预览器无法替代真实设备上的安装、扫码、系统凭据存储、来电、耳机、音频焦点、长时间熄屏或不同品牌设备的实际渲染。没有使用生产站点、真实账号或个人音频完成这些测试。

[真机验收清单](device-checklist.md) · [返回首页](../README.md)
