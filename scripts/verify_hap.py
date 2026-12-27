#!/usr/bin/env python3
"""Validate the unsigned Release output before staging it for GitHub."""

import argparse
import hashlib
import io
import json
from pathlib import Path
import re
import struct
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
DEFAULT = ROOT / "entry/build/default/outputs/default/entry-default-unsigned.hap"
ABIS = {"arm64-v8a": 183, "x86_64": 62}
PERMISSIONS = {"ohos.permission." + name for name in ("INTERNET", "GET_NETWORK_INFO", "KEEP_BACKGROUND_RUNNING")}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verify(data):
    project = json.loads((ROOT / "AppScope/app.json5").read_text(encoding="utf-8"))["app"]
    version = project["versionName"]
    require(re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version), "版本号不合法")
    with zipfile.ZipFile(io.BytesIO(data)) as hap:
        names = set(hap.namelist())
        require(len(names) == len(hap.infolist()), "包内有重名文件")
        # Hvigor writes the unsigned local entries directly before the ZIP
        # directory. Refuse to publish a signed package as an unsigned one.
        require(bool(names), "压缩包为空")
        last = max(hap.infolist(), key=lambda item: item.header_offset)
        name_size, extra_size = struct.unpack_from("<HH", data, last.header_offset + 26)
        end = last.header_offset + 30 + name_size + extra_size + last.compress_size
        if last.flag_bits & 8:
            end += 16 if data[end:end + 4] == b"PK\x07\x08" else 12
        require(end == hap.start_dir, "中央目录前存在签名块或附加数据，请使用未签名构建")
        require(hap.testzip() is None, "包内文件 CRC 校验失败")
        config = json.loads(hap.read("module.json"))
        app, module = config["app"], config["module"]
        require(app["buildMode"] == "release" and app.get("debug", False) is False, "需要 Release 构建")
        require(app["compileSdkType"] == "HarmonyOS", "目标系统错误")
        require(app["bundleName"] == "com.audnext.reader", "应用标识错误")
        for key in ("bundleName", "versionName", "versionCode"):
            require(app[key] == project[key], "应用信息不匹配 " + key)
        require(app["minAPIVersion"] % 1000 == 12 and app["targetAPIVersion"] % 1000 == 18, "API 版本不匹配")
        require(module["name"] == module["type"] == "entry", "入口模块错误")
        require(set(module["deviceTypes"]) == {"phone", "tablet"}, "设备类型不匹配")
        require(module["mainElement"] == "EntryAbility", "入口 Ability 错误")
        require(len(module["abilities"]) == 1 and module["abilities"][0]["name"] == "EntryAbility", "Ability 列表变化")
        require(module["abilities"][0]["backgroundModes"] == ["audioPlayback"], "后台模式不匹配")
        require({p["name"] for p in module["requestPermissions"]} == PERMISSIONS, "请核对权限变化")
        extensions = module.get("extensionAbilities", [])
        require(len(extensions) == 1, "扩展数量不匹配")
        service = extensions[0]
        require(service["name"] == "ReaderFormAbility" and service["type"] == "form"
                and service["srcEntry"] == "./ets/cards/ReaderFormAbility.ets"
                and service["exported"] is False, "服务卡片必须使用私有扩展")
        require([(item["name"], item["resource"]) for item in service["metadata"]] ==
                [("ohos.extension.form", "$profile:form_config")], "服务卡片配置错误")
        forms = json.loads(hap.read("resources/base/profile/form_config.json"))["forms"]
        require(len(forms) == 1 and forms[0]["name"] == "ReaderCard" and forms[0]["uiSyntax"] == "arkts"
                and forms[0]["src"] == "./ets/cards/ReaderCard.ets" and forms[0]["isDynamic"] is True
                and forms[0]["updateEnabled"] is False and forms[0]["defaultDimension"] == "2*4"
                and set(forms[0]["supportDimensions"]) == {"2*2", "2*4"}, "桌面服务卡片声明错误")
        components = json.loads(hap.read("ets/widget/component_collection.json"))
        require(list(components) == ["entry/src/main/ets/cards/ReaderCard.ets"]
                and {"Button", "Progress", "Image", "Text"} <= set(next(iter(components.values()))),
                "桌面服务卡片内容不匹配")
        require(hap.read("ets/widgets.abc").startswith(b"PANDA\0\0\0"), "缺少服务卡片字节码")
        summary = json.loads(hap.read("pack.info"))["summary"]
        require(summary["app"]["bundleName"] == app["bundleName"], "pack.info 应用标识不匹配")
        require(summary["app"]["version"] == {"name": version, "code": app["versionCode"]}, "pack.info 版本不匹配")
        expected = {"module.json", "resources.index", "ets/modules.abc", "pack.info",
                    "ets/widget/component_collection.json", "ets/widgets.abc", "resources/base/profile/form_config.json",
                    "resources/base/profile/main_pages.json", "resources/base/media/app_icon.png",
                    "resources/rawfile/kubai-icons.txt", "resources/rawfile/geetest.html"}
        media = ROOT / "entry/src/main/resources/base/media"
        expected.update("resources/base/media/" + f.name for f in media.iterdir() if f.suffix in (".svg", ".webp"))
        for abi, machine in ABIS.items():
            path = "libs/" + abi + "/libaudnext.so"
            expected.add(path)
            lib = hap.read(path)
            require(lib[:6] == b"\x7fELF\x02\x01" and struct.unpack_from("<HH", lib, 16) == (3, machine),
                    abi + " 原生库架构不匹配")
            for symbol in (b"napi_module_register", b"OH_AVSource_CreateWithURI",
                           b"OH_AudioCodec_CreateByMime", b"OH_AudioRenderer_Start"):
                require(symbol in lib, abi + " 缺少音频接口 " + symbol.decode())
            require(b".debug_info" not in lib, "原生库仍含调试信息")
        require(names == expected, "包内文件不符合清单 " + str(sorted(names ^ expected)))
        pages = json.loads(hap.read("resources/base/profile/main_pages.json"))
        require(pages["src"] == ["pages/Index"], "入口页面不匹配")
        abc = hap.read("ets/modules.abc")
        require(abc.startswith(b"PANDA\0\0\0"), "未找到有效的 Ark 字节码头")
        for name in ("entryability/EntryAbility", "pages/Index", "model/Reader", "core/Player",
                     "cards/ReaderFormAbility", "platform/Desktop", "core/Sync", "platform/HarmonyOutput", "platform/NativeAudio"):
            require(("/entry/ets/" + name + ";").encode() in abc, "缺少 ArkTS 模块 " + name)
        for path in sorted(names):
            content = hap.read(path)
            for marker in (b"-----BEGIN PRIVATE KEY-----", b"-----BEGIN RSA PRIVATE KEY-----",
                           b"-----BEGIN EC PRIVATE KEY-----", b"books.example", b"previewPage",
                           b"READER_STATE ", b"READER_BATCH ", b"mockapi", b"previewBooks",
                           b"testonly", b"/Users/", b"/tmp/", b"/root/", b"/opt/", str(ROOT).encode()):
                require(marker not in content, "请检查敏感信息或预览数据 " + path)
    return version


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("hap", nargs="?", type=Path, default=DEFAULT)
    parser.add_argument("--stage", type=Path, help="复制已核对的发行文件并生成 SHA256SUMS")
    args = parser.parse_args()
    try:
        data = args.hap.read_bytes()
        version = verify(data)
        name = "Audnext-HarmonyOS-" + version + "-unsigned.hap"
        line = hashlib.sha256(data).hexdigest() + "  " + name
        if args.stage:
            args.stage.mkdir(parents=True, exist_ok=True)
            (args.stage / name).write_bytes(data)
            (args.stage / "SHA256SUMS").write_bytes((line + "\n").encode())
        print("Release HAP 验证通过，API 12 至目标 API 18，ARM64 与 x86_64")
        print(line)
    except (ValueError, KeyError, zipfile.BadZipFile, OSError, struct.error) as error:
        print("HAP 验证失败，" + str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
