#!/usr/bin/env python3
"""Создаёт папки android/, windows/ и ios/ из шаблона Flutter и накладывает код Pereкид.

Запуск: python tool/setup_platforms.py android|windows|ios [ещё платформы]
"""
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def patch(path, pattern, replacement):
    text = path.read_text(encoding="utf-8")
    text, count = re.subn(pattern, lambda m: replacement(m), text, count=1)
    if count != 1:
        sys.exit(f"Шаблон Flutter изменился: в {path} не найдено {pattern!r}")
    path.write_text(text, encoding="utf-8")


def append(path, text):
    if not path.exists():
        sys.exit(f"Нет файла {path}: шаблон Flutter изменился")
    with path.open("a", encoding="utf-8") as file:
        file.write(text)


def setup_android(target):
    for image in target.glob("app/src/main/res/mipmap-*/ic_launcher.png"):
        image.unlink()
    append(target / "app" / "build.gradle.kts", """
android {
    defaultConfig {
        minSdk = 29
    }
    signingConfigs {
        create("perekid") {
            storeFile = rootProject.file("perekid-release.jks")
            storePassword = "perekid-sign"
            keyAlias = "perekid"
            keyPassword = "perekid-sign"
        }
    }
    buildTypes {
        getByName("release") {
            signingConfig = signingConfigs.getByName("perekid")
        }
    }
}

dependencies {
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
}
""")


def setup_windows(target):
    runner = target / "runner"
    append(runner / "CMakeLists.txt",
           '\ntarget_sources(${BINARY_NAME} PRIVATE "perekid_native.cpp")\n')

    window = runner / "flutter_window.cpp"
    patch(window, r'#include "flutter_window\.h"',
          lambda m: m[0] + '\n#include "perekid_native.h"')
    patch(window, r'SetChildContent\(flutter_controller_->view\(\)->GetNativeWindow\(\)\);',
          lambda m: m[0] + '\n  perekid::Register(flutter_controller_->engine(), GetHandle(),\n'
          '                    flutter_controller_->view()->GetNativeWindow());')

    main = runner / "main.cpp"
    patch(main, r'L"perekid"', lambda m: 'L"Pere\\u043A\\u0438\\u0434"')
    patch(main, r'Win32Window::Size size\(\d+, \d+\);',
          lambda m: 'Win32Window::Size size(1180, 780);')
    # Второй запуск открывает уже работающее окно.
    patch(main, r'wWinMain\([^)]*\)\s*\{', lambda m: m[0] + r'''
  ::CreateMutexW(nullptr, TRUE, L"PerekidSingleInstance");
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Pere\u043A\u0438\u0434");
    if (existing) {
      ::ShowWindow(existing, SW_RESTORE);
      ::SetForegroundWindow(existing);
    }
    return EXIT_SUCCESS;
  }''')


def setup_ios(target):
    runner = target / "Runner"
    # Делегат сцены объявлен в AppDelegate.swift.
    scene = runner / "SceneDelegate.swift"
    if scene.exists():
        scene.write_text("// См. PerekidSceneDelegate в AppDelegate.swift\n", encoding="utf-8")
    for image in (runner / "Assets.xcassets" / "AppIcon.appiconset").glob("*.png"):
        if image.name != "icon-1024.png":
            image.unlink()

    path = runner / "Info.plist"
    with path.open("rb") as file:
        info = plistlib.load(file)
    info.update({
        "CFBundleDisplayName": "Pereкид",
        "NSLocalNetworkUsageDescription":
            "Нужно, чтобы передавать файлы на ваши устройства в той же сети.",
        "NSCameraUsageDescription": "Нужно, чтобы сканировать QR-код.",
        "UIFileSharingEnabled": True,
        "LSSupportsOpeningDocumentsInPlace": True,
        "FlutterDeepLinkingEnabled": False,
        "CFBundleURLTypes": [{"CFBundleURLName": "app.perekid",
                              "CFBundleURLSchemes": ["perekid"]}],
        "UIApplicationSceneManifest": {
            "UIApplicationSupportsMultipleScenes": False,
            "UISceneConfigurations": {"UIWindowSceneSessionRoleApplication": [{
                "UISceneClassName": "UIWindowScene",
                "UISceneDelegateClassName": "$(PRODUCT_MODULE_NAME).PerekidSceneDelegate",
                "UISceneConfigurationName": "flutter",
                "UISceneStoryboardFile": "Main",
            }]},
        },
    })
    with path.open("wb") as file:
        plistlib.dump(info, file)

    project = target / "Runner.xcodeproj" / "project.pbxproj"
    text = project.read_text(encoding="utf-8")
    text, count = re.subn(r"IPHONEOS_DEPLOYMENT_TARGET = [\d.]+;",
                          "IPHONEOS_DEPLOYMENT_TARGET = 14.0;", text)
    if count == 0:
        sys.exit("Шаблон Flutter изменился: нет IPHONEOS_DEPLOYMENT_TARGET")
    project.write_text(text, encoding="utf-8")


def main():
    platforms = sys.argv[1:]
    if not platforms or any(p not in ("android", "windows", "ios") for p in platforms):
        sys.exit(__doc__)
    flutter = shutil.which("flutter")
    if flutter is None:
        sys.exit("Команда flutter не найдена в PATH")
    with tempfile.TemporaryDirectory() as temp:
        project = Path(temp) / "perekid"
        subprocess.run(
            [flutter, "create", "--platforms", ",".join(platforms), "--org", "app",
             "--project-name", "perekid", "--no-pub", str(project)],
            check=True)
        for name in platforms:
            target = ROOT / name
            shutil.rmtree(target, ignore_errors=True)
            shutil.copytree(project / name, target)
            shutil.copytree(ROOT / "platform_overlay" / name, target, dirs_exist_ok=True)
            {"android": setup_android, "windows": setup_windows,
             "ios": setup_ios}[name](target)
            print(f"Готово: {name}/")


if __name__ == "__main__":
    main()
