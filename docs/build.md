# 构建、签名和安装

## 选择安装方式

**0.0.3 的 HAP 未签名，无法直接安装到普通鸿蒙设备。** 推荐下载 [0.0.3 源码](https://github.com/hicocos/Audnext-HarmonyOS/archive/refs/tags/0.0.3.zip)，用 DevEco Studio 打开工程，为自己的设备配置调试签名后运行。

发布页的 `Audnext-HarmonyOS-0.0.3-unsigned.hap` 供核对构建产物或交给具备对应应用签名资格的开发者使用。校验文件只用于确认下载字节是否完整。设备仍会校验应用签名、包名和授权范围。

## 用 DevEco Studio 在手机上运行

1. 安装[华为 DevEco Studio 与 HarmonyOS SDK](https://developer.huawei.com/consumer/cn/download/)。选择支持 HarmonyOS 5.1.0 API 18 的版本，安装包含 Native 工具链的完整 SDK。设备需要 HarmonyOS NEXT 5.0.0 API 12 或更高版本。
2. 解压源码。打开包含 `AppScope`、`entry` 和 `build-profile.json5` 的仓库根目录，等待工程同步。音频库是工程里的本地 C++ 模块。
3. 在设备的开发者选项中打开调试，连接电脑并按系统提示授权。可用 `hdc list targets` 检查设备是否可见。
4. 在 **File → Project Structure → Project → Signing Configs** 选择默认产品，按 IDE 提示登录自己的开发者账号并配置自动调试签名。不同版本的菜单名称可能略有差异。手动签名时，证书、Profile、应用标识和设备须匹配。
5. 默认包名为 `com.audnext.reader`。若开发者账号没有此包名的签名资格，可在本地副本的 `AppScope/app.json5` 中换成自己可用的 `bundleName`，重新同步工程、配置签名并编译。修改包名后，系统会视为独立应用，数据不会自动迁移，原包名的发行校验也会拒绝这个副本。
6. 选择 `entry` 和目标设备，点击 **Run**。首次运行输入站点地址并登录。开始正式使用前请核对[真机验收清单](device-checklist.md)。

从 0.0.1 覆盖升级时，请沿用原包名、应用标识和签名。首次启动会保留原有播放、下载及自动检查偏好，随后各账号可独立设置播放方式。系统安装检查通过后才会沿用旧数据。

切换签名或包名可能无法覆盖安装。卸载前请确认待同步进度和笔记已提交，并保存所需导出文件。不要将 IDE 写入构建配置的签名路径、密码、密钥库、证书或 Profile 提交到公开仓库。

## 命令行构建

0.0.3 使用官方 Linux x64 Command Line Tools 构建。下列版本来自实际构建环境，未使用桌面 IDE 完成签名。

| 组件 | 验证版本 |
| --- | --- |
| HarmonyOS Command Line Tools | 5.1.0.840 |
| HarmonyOS SDK | 5.1.0.125，API 18 Release |
| 兼容 / 目标 API | 12 / 18 |
| 编译架构 | arm64-v8a、x86_64 |
| Hvigor / OHPM | 5.18.5 / 5.1.3 |
| Node.js / npm | 22.24.0 / 10.9.9 |
| JDK / Python | OpenJDK 17 / Python 3.13 |
| 主机 C++ 测试 | GCC 14.2，C++17 |

下面以 Bash 为例。先设置 `JAVA_HOME`、`PATH` 和 `HARMONY_TOOLS`，最后一个变量指向解压后直接包含 `bin` 和 `sdk` 的目录。

```sh
git clone --branch 0.0.3 --depth 1 https://github.com/hicocos/Audnext-HarmonyOS.git
cd Audnext-HarmonyOS
export DEVECO_SDK_HOME="$HARMONY_TOOLS/sdk"
export PATH="$HARMONY_TOOLS/bin:$DEVECO_SDK_HOME/default/openharmony/toolchains:$JAVA_HOME/bin:$PATH"

node --version
java -version
ohpm --version
hvigorw --version

./scripts/build.sh release
python3 scripts/verify_hap.py --stage dist
(cd dist && sha256sum --check SHA256SUMS)
```

`build.sh` 先执行 `ohpm install`，再运行 Hvigor 的 `assembleHap`。开发调试可单独运行 `./scripts/build.sh debug`。两个模式共用 `entry/build/default/outputs/default/entry-default-unsigned.hap`，后一次构建会替换上一次输出。工程没有预设的签名配置。制作公开包时使用干净的源码副本，以免复用调试构建的中间文件。

`verify_hap.py` 使用 Python 标准库核对 Release 模式、版本、权限、设备类型、Ark 字节码、原生库和资源清单，再将已核对的文件复制到 `dist/`。ZIP 时间戳及工具链差异可能改变哈希，请使用同一次发行提供的 `SHA256SUMS` 验证下载文件。

## 应用内更新

在「我的 → 关于 Audnext」手动检查。新装默认开启启动检查，已有设置会保留。同一版本点「稍后」后 24 小时内不再自动弹窗。离线时可以浏览内置更新日志。

若本仓库的正式版恰好有一个符合文件名、大小和 SHA-256 要求的未签名 HAP，应用会显示「下载更新」。下载后检查文件大小、摘要、包内清单、应用标识、发行模式、版本名及构建号，再允许另存到系统文件选择器指定的位置。缺少可确认的包时，请打开对应发行页查看。完整性检查无法代替设备签名。

## 检查下载的发行文件

把 HAP 和 `SHA256SUMS` 放入同一个目录，在该目录执行以下命令。

```sh
sha256sum --check SHA256SUMS
```

macOS 可使用 `shasum -a 256 -c SHA256SUMS`。Windows PowerShell 可使用 `Get-FileHash -Algorithm SHA256 .\Audnext-HarmonyOS-0.0.3-unsigned.hap` 与校验文件中的值逐字比对。

## 常见构建提示

- 首次构建时 Hvigor 5.18.5 可能提示 `entry` 的 `0.0.3` 不符合其 OHPM 模块版本检查。此项目发布 HAP，无需把入口模块单独发布到 OHPM。发行包内的应用版本由 `AppScope/app.json5` 定义并通过成品脚本复核。
- 缺少 `signingConfig` 时，构建结果是未签名 HAP。真实安装需按上文配置签名。
- 编译器可能提示部分设备缺少后台任务能力。应用在调用前检查系统能力，API 15 以上才订阅任务取消通知。
- 为兼容 API 12，头像编码在这个系统版本保留旧版 `packing` 接口，API 13 以上使用 `packToData`。当前工程未启用 ArkTS 混淆。
- 如提示缺少本地原生模块，请检查 SDK 的 `default/openharmony/native` 和项目内的 `entry/src/main/cpp/types/libaudnext`，再从仓库根目录运行构建脚本。

[测试命令与验证记录](validation.md) · [返回首页](../README.md)
