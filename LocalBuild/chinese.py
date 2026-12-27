"""Finish the local Chinese resource table, including keys added since the packaged release."""
from pathlib import Path
import json
import plistlib
import subprocess
import sys

path = Path(sys.argv[1]) / "zh-Hans.lproj" / "Localizable.strings"
catalog = json.loads((Path(sys.argv[2]) / "Localizable.xcstrings").read_text())["strings"]
strings = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", str(path)]))
for key, item in catalog.items():
    value = item.get("localizations", {}).get("zh-Hans", {}).get("stringUnit", {}).get("value")
    if value:
        strings.setdefault(key, value)
strings.update({
    "Amazon Music": "Amazon Music", "Both Active": "摄像头和麦克风使用中",
    "Camera Only": "仅摄像头", "Edit": "编辑", "Hello, glass!": "你好，玻璃！",
    "Microphone Only": "仅麦克风", "Not Recording": "未录制", "Only app icon": "仅应用图标",
    "Only download icon": "仅下载图标", "PRO": "专业版", "Progress": "进度",
    "Recording Active": "录制中", "Welcome window": "欢迎窗口", "Compact": "紧凑",
    "stats_resource_active": "活跃", "Shell": "命令行", "HUDs": "屏幕提示",
    "sp_dc cookie": "sp_dc 登录信息", "%@ pt": "%@ 点", "%lld pt": "%lld 点",
    "Usage": "用量", "Accessibility": "辅助功能", "Permissions": "权限", "Tools": "工具",
    "Request Full Disk Access": "请求完全磁盘访问权限",
    "Open Full Disk Access Settings": "打开完全磁盘访问权限设置",
    "Open Developer Tools Settings": "打开开发者工具设置", "URL": "网址",
    "Notification": "通知", "Local Model": "本地模型", "Personal": "个人",
    "Match real notch height": "匹配实际刘海高度", "Match menubar height": "匹配菜单栏高度",
    "EAQI": "欧洲空气质量指数", "AQI": "空气质量指数", "U.S. AQI": "美国空气质量指数",
    "Celsius": "摄氏度", "Fahrenheit": "华氏度", "Open Meteo": "Open-Meteo",
    "Add to Shelf": "添加到文件投放", "Restart Shell": "重启命令行",
    "Shuffle": "随机播放", "Repeat": "循环播放", "Media Output": "音频输出",
    "Option as Meta": "将 ⌥ 键用作元键", "System Share Menu": "系统共享菜单",
})
replacements = {
    "DynamicNotch": "灵动岛", "Notch": "刘海", "Caps Lock": "大写锁定",
    "HUD/OSD": "屏幕提示", "HUD": "屏幕提示", "OSD": "屏幕指示器", "Finder": "访达",
    "AirDrop": "隔空投送", "GPU": "图形处理器", "CPU": "处理器", "Shell": "命令行",
    "Cmd+Shift+": "⌘⇧", "Shift+Option": "⇧⌥", "Ctrl+": "⌃", "Bug 修复": "问题修复",
    "Spotify Web": "Spotify 网页", "升级至 Pro": "升级到专业版",
    "API 密钥": "接口密钥", "API 配置": "接口配置", "Apple 备忘录": "备忘录",
}
for key, value in strings.items():
    for old, new in replacements.items():
        value = value.replace(old, new)
    strings[key] = value
missing = set(catalog) - set(strings) - {""}
if missing:
    raise RuntimeError(f"Missing Chinese entries: {sorted(missing)}")
path.write_bytes(plistlib.dumps(strings, fmt=plistlib.FMT_BINARY))
