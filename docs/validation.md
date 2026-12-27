# 0.0.1 验证记录

验证对象为本仓库的 `0.0.1` 版本。使用 Linux x64、HarmonyOS SDK 5.1.0.125 和 API 18 命令行工具。[构建指南](build.md)列出完整版本和准备步骤。

## 验证范围

| 环节 | 实际结果 | 范围 |
| --- | --- | --- |
| ArkTS / Hvigor | Debug 和 Release 均构建成功 | Stage 工程，Ark 字节码和两套原生音频库 |
| Code Linter | 0 条问题 | `entry/src/main/ets`。编译器的兼容性与未签名提示另见构建指南 |
| 主机测试 | 158 项通过，无跳过 | Node.js 22.24.0，含 SQLite、ArkTS 控制器、更新提醒及系统媒体会话的模拟接口 |
| 多时区 | 五组各 158 项通过 | 上海、UTC、纽约、柏林、加尔各答 |
| C++ 音频处理 | 5 组通过 | 13 种预设、六种采样率、立体声、PCM、静音跳过和 50 万帧并发队列 |
| C++ 解码与输出控制 | 5 组通过 | 对照 SDK 声明，模拟解码回调、耳机断开、缓冲不足和异常帧 |
| 内存和并发检查 | 通过 | 解码控制测试分别在 AddressSanitizer 与 UndefinedBehaviorSanitizer 联合配置、ThreadSanitizer 配置下运行 |
| Audnext 站点联调 | 11 组通过 | 本地隔离部署的 [v0.2.3](https://github.com/hicocos/Audnext/releases/tag/v0.2.3)，使用临时账号和合成音频 |
| ArkUI Previewer | 已渲染并交互检查 | 手机、窄屏、横屏、深色模式、宽屏侧栏，见[界面预览](screens.md) |
| Release HAP | 通过包内检查 | 未签名，版本 0.0.1、构建号 1、API 12 / 18，ARM64 与 x86_64 |
| 真机 | 待执行 | 设备列表为空，无正式签名材料。[七项真机验收清单](device-checklist.md)全部保留 |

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
```

也可用 `FFMPEG` 指定可执行文件，用 `AUDNEXT_SOURCE` 指向包含固定提交 `2454f1a33207932908b882de2e915dc67b21508d` 的 Audnext 服务端 Git 仓库。已分别核对从 GitHub 下载配置和从本地 Git 读取配置两条路径。

[启动脚本](../tests/station/run.sh)使用随机项目名、空目录、独立卷和本机临时端口。只监听 `127.0.0.1`，校验两份配置文件的 SHA-256，并为测试 HTTPS 连接读取该临时站点的证书。测试要求站点处于未初始化状态，完成后移除本次创建的容器和卷。

联调使用客户端核心代码和实际的 ArkTS 回环媒体服务。Node.js 提供本机 TCP 套接字与系统接口适配，FFmpeg 解码两条合成噪声音轨及 HLS 分片。播放状态机由可控时钟驱动。以下数字用于复现接口行为，设备解码、音频输出与后台调度另行验收。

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

## 原生界面与成品核对

使用新的 Git 克隆执行依赖安装、主机与原生测试、Debug 和 Release 构建、代码检查和发布包校验，完成后工作树无改动。

使用 ArkUI Previewer 渲染实际编译的界面。在临时预览副本注入虚构数据及模拟输出，检查点击、长按、上滑、拖动、换章、倍速、睡眠定时、区间复听、切换标签、书单排序、单集收藏、下载确认和新版提醒。还核对了 2,617 章目录的正序与倒序定位、明暗两套站点二维码，以及 270 × 600 vp 窄屏和 920 × 750 vp 宽屏布局。

```sh
mkdir -p .cache
codelinter -f json -o .cache/lint.json entry/src/main/ets
./scripts/build.sh release
python3 scripts/verify_hap.py --stage dist
(cd dist && sha256sum --check SHA256SUMS)
```

[成品检查脚本](../scripts/verify_hap.py)校验 ZIP 文件、清单、版本、权限、原生库、资源清单和常见误打包标记。反向测试使用改过的版本号、Debug 标记、额外权限、预览内容、错误架构、缺失图标许可、多余文件和附加数据块，八种样本均被拒绝。

预览器无法替代真实设备上的安装、扫码、系统凭据存储、来电、耳机、音频焦点、长时间熄屏或不同品牌设备的实际渲染。没有使用生产站点、真实账号或个人音频完成这些测试。

[真机验收清单](device-checklist.md) · [返回首页](../README.md)
