#!/usr/bin/env python3
"""Static signing-compatibility checks for WristAI (no build, no network).

Verifies:
  1. every target's PRODUCT_BUNDLE_IDENTIFIER matches its Info.plist CFBundleIdentifier
  2. bundle ids use one fixed prefix and the watch id is a child of the iOS id
  3. WKAppBundleIdentifier / WKCompanionAppBundleIdentifier point at each other
  4. the sideload spec contains no complication target and embeds no extra bundle
  5. the entitlements file requests nothing a free Personal Team cannot sign
"""
from __future__ import annotations

import json
import plistlib
import struct
import pathlib
import sys

import yaml

ROOT = pathlib.Path(__file__).resolve().parent.parent
PREFIX = "com.skywalkeriron.wristai"
failures: list[str] = []
checks = 0


def check(condition: bool, message: str) -> None:
    global checks
    checks += 1
    if not condition:
        failures.append(message)


def load_spec(name: str) -> dict:
    return yaml.safe_load((ROOT / name).read_text(encoding="utf-8"))


def target_id(spec: dict, target: str) -> tuple[str, str]:
    t = spec["targets"][target]
    plist_id = t["info"]["properties"]["CFBundleIdentifier"]
    setting_id = t["settings"]["base"]["PRODUCT_BUNDLE_IDENTIFIER"]
    return plist_id, setting_id


def plist_value(path: str, key: str):
    data = plistlib.loads((ROOT / path).read_bytes())
    return data.get(key)


def check_spec(spec_name: str, targets: list[str], expect_complication: bool) -> None:
    spec = load_spec(spec_name)
    for target in targets:
        plist_id, setting_id = target_id(spec, target)
        check(plist_id == setting_id, f"{spec_name}/{target}: Info.plist id {plist_id} != PRODUCT_BUNDLE_IDENTIFIER {setting_id}")
        check(plist_id.startswith(PREFIX), f"{spec_name}/{target}: {plist_id} 不在统一前缀 {PREFIX} 下")

    ios_id, _ = target_id(spec, "WristAI")
    watch_id, _ = target_id(spec, "WristAIWatch")
    check(ios_id == PREFIX, f"{spec_name}: 主 App ID 应为 {PREFIX}，实际 {ios_id}")
    check(watch_id == f"{PREFIX}.watch", f"{spec_name}: Watch ID 应为 {PREFIX}.watch，实际 {watch_id}")
    check(watch_id.startswith(ios_id + "."), f"{spec_name}: Watch ID 必须是主 App ID 的子标识符（Apple 要求）")

    check(
        spec["targets"]["WristAI"]["info"]["properties"]["WKAppBundleIdentifier"] == watch_id,
        f"{spec_name}: 主 App 的 WKAppBundleIdentifier 未指向 {watch_id}",
    )
    check(
        spec["targets"]["WristAIWatch"]["info"]["properties"]["WKCompanionAppBundleIdentifier"] == ios_id,
        f"{spec_name}: Watch 的 WKCompanionAppBundleIdentifier 未指向 {ios_id}",
    )
    check(
        spec["targets"]["WristAIWatch"]["info"]["properties"].get("WKApplication") is True,
        f"{spec_name}: Watch 缺少 WKApplication=true",
    )

    if expect_complication:
        comp_id, comp_setting = target_id(spec, "WristAIWatchComplication")
        check(comp_id == comp_setting, f"{spec_name}: 表盘扩展 plist/setting ID 不一致")
        check(comp_id == f"{PREFIX}.watch.complications", f"{spec_name}: 表盘扩展 ID 应为 {PREFIX}.watch.complications")
        deps = spec["targets"]["WristAIWatch"].get("dependencies") or []
        check(any(d.get("target") == "WristAIWatchComplication" for d in deps),
              f"{spec_name}: Watch target 没有嵌入表盘扩展")
    else:
        check("WristAIWatchComplication" not in spec["targets"], f"{spec_name}: 侧载工程不应包含表盘扩展 target")
        check(not (spec["targets"]["WristAIWatch"].get("dependencies") or []),
              f"{spec_name}: 侧载工程的 Watch target 不应有任何嵌入依赖")
        check("WatchWidgets" not in (ROOT / spec_name).read_text(encoding="utf-8"),
              f"{spec_name}: 侧载工程不应引用 WatchWidgets 源码")
        for target in spec["targets"].values():
            for source in target.get("sources", []):
                check(source["path"] != "WatchWidgets", f"{spec_name}: 侧载工程仍包含 WatchWidgets 源目录")


def main() -> int:
    # ---- specs -----------------------------------------------------------
    check_spec("project.yml", ["WristAI", "WristAIWatch", "WristAIWatchComplication"], expect_complication=True)
    check_spec("project-sideload.yml", ["WristAI", "WristAIWatch"], expect_complication=False)

    # ---- checked-in plists match the specs -------------------------------
    check(plist_value("iOS/Info.plist", "CFBundleIdentifier") == PREFIX,
          "iOS/Info.plist 的 CFBundleIdentifier 与统一前缀不一致")
    check(plist_value("iOS/Info.plist", "WKAppBundleIdentifier") == f"{PREFIX}.watch",
          "iOS/Info.plist 的 WKAppBundleIdentifier 未指向 watch App")
    check(plist_value("WatchOS/Info.plist", "CFBundleIdentifier") == f"{PREFIX}.watch",
          "WatchOS/Info.plist 的 CFBundleIdentifier 不是 .watch")
    check(plist_value("WatchOS/Info.plist", "WKCompanionAppBundleIdentifier") == PREFIX,
          "WatchOS/Info.plist 的 WKCompanionAppBundleIdentifier 未指向主 App")
    check(plist_value("WatchOS/Info.plist", "WKApplication") is True,
          "WatchOS/Info.plist 缺少 WKApplication=true")
    check(plist_value("WatchWidgets/Info.plist", "CFBundleIdentifier") == f"{PREFIX}.watch.complications",
          "WatchWidgets/Info.plist 的 CFBundleIdentifier 不是 .watch.complications")
    check(plist_value("Tests/Info.plist", "CFBundleIdentifier") == f"{PREFIX}.tests",
          "Tests/Info.plist 的 CFBundleIdentifier 不是 .tests")

    # ---- free Personal Team entitlement compatibility ---------------------
    ents = plistlib.loads((ROOT / "iOS/WristAI.entitlements").read_bytes())
    check(not ents, f"entitlements 里存在需要付费账号的能力：{sorted(ents)}")
    risky = {
        "com.apple.developer.icloud-services", "com.apple.developer.associated-domains",
        "com.apple.developer.applesignin", "aps-environment", "com.apple.developer.healthkit",
        "com.apple.security.application-groups", "com.apple.developer.push-to-talk",
    }
    for plist in ("iOS/Info.plist", "WatchOS/Info.plist"):
        data = plistlib.loads((ROOT / plist).read_bytes())
        present = risky & set(data)
        check(not present, f"{plist} 含免费团队不支持的能力键：{sorted(present)}")
        check("UIBackgroundModes" not in data, f"{plist} 声明了 UIBackgroundModes（免费团队受限）")

    # ---- codemagic workflows ---------------------------------------------
    cm = yaml.safe_load((ROOT / "codemagic.yaml").read_text(encoding="utf-8"))["workflows"]
    for wf in ("validate", "ipa-unsigned", "ipa-sideload", "release", "watch-build"):
        check(wf in cm, f"codemagic.yaml 缺少工作流 {wf}")
    sideload = cm["ipa-sideload"]
    script = "\n".join(step["script"] for step in sideload["scripts"])
    check("project-sideload.yml" in script, "ipa-sideload 没有使用侧载 spec")
    check("WristAISideload.xcodeproj" in script, "ipa-sideload 没有使用侧载工程")
    check("Complication" in script, "ipa-sideload 缺少“不得包含表盘扩展”的断言")
    check(sideload["artifacts"], "ipa-sideload 没有产物路径")

    # ---- app icons: every slot exists at the right pixel size -------------
    for catalog in ("iOS/Resources/Assets.xcassets/AppIcon.appiconset",
                    "WatchOS/Resources/Assets.xcassets/AppIcon.appiconset"):
        folder = ROOT / catalog
        data = json.loads((folder / "Contents.json").read_text(encoding="utf-8"))
        check(bool(data["images"]), f"{catalog}: Contents.json 没有槽位")
        has_marketing = any(i["idiom"].endswith("marketing") and i["size"] == "1024x1024"
                            for i in data["images"])
        check(has_marketing, f"{catalog}: 缺少 1024x1024 marketing 槽位")
        for entry in data["images"]:
            file = folder / entry["filename"]
            check(file.exists(), f"{catalog}: 缺少文件 {entry['filename']}")
            if not file.exists():
                continue
            width, height = struct.unpack(">II", file.read_bytes()[16:24])
            pt = float(entry["size"].split("x")[0])
            scale = int(entry["scale"].rstrip("x"))
            expected = int(round(pt * scale))
            check(width == height == expected,
                  f"{catalog}: {entry['filename']} 是 {width}x{height}，槽位 {entry['size']}@{entry['scale']} 要求 {expected}px")

    # ---- ATS: plain http must actually be reachable ----------------------
    for plist in ("iOS/Info.plist", "WatchOS/Info.plist"):
        ats = plistlib.loads((ROOT / plist).read_bytes()).get("NSAppTransportSecurity", {})
        check(ats.get("NSAllowsArbitraryLoads") is True,
              f"{plist}: 未开启 NSAllowsArbitraryLoads，http:// 自建端点会被 ATS 拦掉")
    for spec_name in ("project.yml", "project-sideload.yml"):
        spec_text = (ROOT / spec_name).read_text(encoding="utf-8")
        check(spec_text.count("NSAllowsArbitraryLoads: true") == 2,
              f"{spec_name}: 两个 target 都要开启 NSAllowsArbitraryLoads")

    print(f"检查项：{checks}")
    if failures:
        print("❌ 失败：")
        for f in failures:
            print("  -", f)
        return 1
    print("✅ 全部通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
