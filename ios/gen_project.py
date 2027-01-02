#!/usr/bin/env python3
"""Generates ios/Malgeul.xcodeproj (app + share extension + watch app + live activity widget + UI tests, synchronized folders)."""
import os

ROOT = os.path.dirname(os.path.abspath(__file__))
I = lambda n: f"1A00000000000000000000{n:02X}"

APP_ID = "kr.b-612.malgeul"
DEPLOY = "18.0"
MAC_DEPLOY = "26.0"


def _current_version() -> str:
    """ios_bump.sh가 pbxproj에서 올린 버전을 유지 (다시 생성해도 되돌아가지 않게)"""
    import re
    try:
        m = re.search(r"MARKETING_VERSION = ([0-9.]+);", open(os.path.join(ROOT, "Malgeul.xcodeproj", "project.pbxproj")).read())
        if m:
            return m.group(1)
    except OSError:
        pass
    return "1.0.0"


VERSION = _current_version()
MAC_EXCLUDE = ["Core/LiveRecording.swift", "Core/MalgeulAppShortcutsProvider.swift", "Core/RecordingSelfTest.swift",
               "Core/WatchLink.swift", "Views/LivePreviewView.swift",
               # 하루 기록은 아이폰 전용
               "DayLog/DayJobQueue.swift", "DayLog/DayLogPolicy.swift", "DayLog/DayLogSettingsView.swift", "DayLog/DayLogStore.swift",
               "DayLog/DayLogView.swift", "DayLog/DayRecorder.swift", "DayLog/DaySensors.swift",
               "DayLog/DayTranscript.swift", "DayLog/DayChunkDetailView.swift",
               "DayLog/DaySummary.swift", "DayLog/DaySummarizer.swift", "DayLog/DaySummaryView.swift",
               "DayLog/DayASR.swift", "DayLog/DayASRLogic.swift"]
MAC_EXCLUDE_LINES = "".join(f"\t\t\t\t{f},\n" for f in MAC_EXCLUDE)

common_target = lambda extra: "\n".join(f"\t\t\t\t{k} = {v};" for k, v in extra.items())


def target_settings(kind: str) -> dict:
    if kind == "app":
        return {
            "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
            "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
            "CODE_SIGN_ENTITLEMENTS": "Config/Malgeul.entitlements",
            "CODE_SIGN_STYLE": "Automatic",
            "CURRENT_PROJECT_VERSION": "1",
            "DEVELOPMENT_TEAM": '""',
            "ENABLE_PREVIEWS": "YES",
            "GENERATE_INFOPLIST_FILE": "YES",
            "INFOPLIST_FILE": "Config/Info.plist",
            "INFOPLIST_KEY_CFBundleDisplayName": '"말글"',
            "INFOPLIST_KEY_UIApplicationSceneManifest_Generation": "YES",
            "INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents": "YES",
            "INFOPLIST_KEY_UILaunchScreen_Generation": "YES",
            "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone": '"UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"',
            "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad": '"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"',
            "INFOPLIST_KEY_LSApplicationCategoryType": '"public.app-category.productivity"',
            "INFOPLIST_KEY_NSMicrophoneUsageDescription": '"회의를 녹음해 말글에 올릴 때 마이크를 사용해요."',
            "LD_RUNPATH_SEARCH_PATHS": '(\n\t\t\t\t\t"$(inherited)",\n\t\t\t\t\t"@executable_path/Frameworks",\n\t\t\t\t)',
            "MARKETING_VERSION": VERSION,
            # 하루 요약의 기기 안 모델(iOS 26+) — iOS 18에서도 앱이 뜨도록 약하게 연결
            "OTHER_LDFLAGS": '(\n\t\t\t\t\t"$(inherited)",\n\t\t\t\t\t"-weak_framework",\n\t\t\t\t\tFoundationModels,\n\t\t\t\t)',
            "PRODUCT_BUNDLE_IDENTIFIER": f'"{APP_ID}"',
            "PRODUCT_NAME": '"$(TARGET_NAME)"',
            "SUPPORTED_PLATFORMS": '"iphoneos iphonesimulator"',
            "SUPPORTS_MACCATALYST": "NO",
            "SWIFT_EMIT_LOC_STRINGS": "YES",
            "SWIFT_VERSION": "5.0",
            "TARGETED_DEVICE_FAMILY": '"1,2"',
        }
    return {
        "CODE_SIGN_ENTITLEMENTS": "Config/Share.entitlements",
        "CODE_SIGN_STYLE": "Automatic",
        "CURRENT_PROJECT_VERSION": "1",
        "DEVELOPMENT_TEAM": '""',
        "GENERATE_INFOPLIST_FILE": "YES",
        "INFOPLIST_FILE": '"Config/Share-Info.plist"',
        "INFOPLIST_KEY_CFBundleDisplayName": '"말글"',
        "LD_RUNPATH_SEARCH_PATHS": '(\n\t\t\t\t\t"$(inherited)",\n\t\t\t\t\t"@executable_path/Frameworks",\n\t\t\t\t\t"@executable_path/../../Frameworks",\n\t\t\t\t)',
        "MARKETING_VERSION": VERSION,
        "PRODUCT_BUNDLE_IDENTIFIER": f'"{APP_ID}.share"',
        "PRODUCT_NAME": '"$(TARGET_NAME)"',
        "SKIP_INSTALL": "YES",
        "SUPPORTED_PLATFORMS": '"iphoneos iphonesimulator"',
        "SWIFT_EMIT_LOC_STRINGS": "YES",
        "SWIFT_VERSION": "5.0",
        "TARGETED_DEVICE_FAMILY": '"1,2"',
    }


def mac_settings() -> dict:
    return {
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "CODE_SIGN_ENTITLEMENTS": "Config/Mac.entitlements",
        "CODE_SIGN_STYLE": "Automatic",
        "COMBINE_HIDPI_IMAGES": "YES",
        "CURRENT_PROJECT_VERSION": "1",
        "DEVELOPMENT_TEAM": '""',
        "ENABLE_HARDENED_RUNTIME": "YES",
        "ENABLE_PREVIEWS": "YES",
        "GENERATE_INFOPLIST_FILE": "YES",
        "INFOPLIST_FILE": '"Config/Mac-Info.plist"',
        "INFOPLIST_KEY_CFBundleDisplayName": '"말글"',
        "INFOPLIST_KEY_LSApplicationCategoryType": '"public.app-category.productivity"',
        "INFOPLIST_KEY_NSMicrophoneUsageDescription": '"회의를 녹음해 말글에 올릴 때 마이크를 사용해요."',
        "INFOPLIST_KEY_NSSpeechRecognitionUsageDescription": '"녹음을 이 Mac에서 받아쓸 때 음성 인식을 사용해요."',
        "LD_RUNPATH_SEARCH_PATHS": '(\n\t\t\t\t\t"$(inherited)",\n\t\t\t\t\t"@executable_path/../Frameworks",\n\t\t\t\t)',
        "MACOSX_DEPLOYMENT_TARGET": MAC_DEPLOY,
        "MARKETING_VERSION": VERSION,
        "PRODUCT_BUNDLE_IDENTIFIER": f'"{APP_ID}"',
        "EXECUTABLE_NAME": "Malgeul",
        "PRODUCT_MODULE_NAME": "MalgeulMac",
        "PRODUCT_NAME": '"말글"',
        "SDKROOT": "macosx",
        "SUPPORTED_PLATFORMS": "macosx",
        "SWIFT_EMIT_LOC_STRINGS": "YES",
        "SWIFT_VERSION": "5.0",
    }


def watch_settings() -> dict:
    return {
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "CODE_SIGN_STYLE": "Automatic",
        "CURRENT_PROJECT_VERSION": "1",
        "DEVELOPMENT_TEAM": '""',
        "ENABLE_PREVIEWS": "YES",
        "GENERATE_INFOPLIST_FILE": "YES",
        "INFOPLIST_FILE": '"Config/Watch-Info.plist"',
        "INFOPLIST_KEY_CFBundleDisplayName": '"말글"',
        "INFOPLIST_KEY_NSMicrophoneUsageDescription": '"워치로 회의를 녹음해 아이폰 말글로 보낼 때 마이크를 사용해요."',
        "INFOPLIST_KEY_NSLocationWhenInUseUsageDescription": '"녹음한 장소를 녹음 기록에 함께 남기려고 위치를 사용해요."',
        "INFOPLIST_KEY_UISupportedInterfaceOrientations": '"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown"',
        "INFOPLIST_KEY_WKCompanionAppBundleIdentifier": f'"{APP_ID}"',
        "LD_RUNPATH_SEARCH_PATHS": '(\n\t\t\t\t\t"$(inherited)",\n\t\t\t\t\t"@executable_path/Frameworks",\n\t\t\t\t)',
        "MARKETING_VERSION": VERSION,
        "PRODUCT_BUNDLE_IDENTIFIER": f'"{APP_ID}.watchkitapp"',
        "PRODUCT_NAME": '"$(TARGET_NAME)"',
        "SDKROOT": "watchos",
        "SKIP_INSTALL": "YES",
        "SUPPORTED_PLATFORMS": '"watchos watchsimulator"',
        "SWIFT_EMIT_LOC_STRINGS": "YES",
        "SWIFT_VERSION": "5.0",
        "TARGETED_DEVICE_FAMILY": "4",
        "WATCHOS_DEPLOYMENT_TARGET": "10.0",
    }


def widget_settings() -> dict:
    return {
        "CODE_SIGN_STYLE": "Automatic",
        "CURRENT_PROJECT_VERSION": "1",
        "DEVELOPMENT_TEAM": '""',
        "GENERATE_INFOPLIST_FILE": "YES",
        "INFOPLIST_FILE": '"Config/Widget-Info.plist"',
        "INFOPLIST_KEY_CFBundleDisplayName": '"말글"',
        "LD_RUNPATH_SEARCH_PATHS": '(\n\t\t\t\t\t"$(inherited)",\n\t\t\t\t\t"@executable_path/Frameworks",\n\t\t\t\t\t"@executable_path/../../Frameworks",\n\t\t\t\t)',
        "MARKETING_VERSION": VERSION,
        "PRODUCT_BUNDLE_IDENTIFIER": f'"{APP_ID}.widget"',
        "PRODUCT_NAME": '"$(TARGET_NAME)"',
        "SKIP_INSTALL": "YES",
        "SUPPORTED_PLATFORMS": '"iphoneos iphonesimulator"',
        "SWIFT_EMIT_LOC_STRINGS": "YES",
        "SWIFT_VERSION": "5.0",
        "TARGETED_DEVICE_FAMILY": '"1,2"',
    }


def uitest_settings() -> dict:
    return {
        "CODE_SIGN_STYLE": "Automatic",
        "CURRENT_PROJECT_VERSION": "1",
        "DEVELOPMENT_TEAM": '""',
        "GENERATE_INFOPLIST_FILE": "YES",
        "INFOPLIST_FILE": '"Config/UITest-Info.plist"',
        "INFOPLIST_KEY_CFBundleDisplayName": '"MalgeulUITests"',
        "LD_RUNPATH_SEARCH_PATHS": '(\n\t\t\t\t\t"$(inherited)",\n\t\t\t\t\t"@executable_path/Frameworks",\n\t\t\t\t)',
        "MARKETING_VERSION": VERSION,
        "PRODUCT_BUNDLE_IDENTIFIER": f'"{APP_ID}.ui-test"',
        "PRODUCT_NAME": '"$(TARGET_NAME)"',
        "SUPPORTED_PLATFORMS": '"iphoneos iphonesimulator"',
        "SWIFT_EMIT_LOC_STRINGS": "YES",
        "SWIFT_VERSION": "5.0",
        "TARGETED_DEVICE_FAMILY": '"1,2"',
        "TEST_TARGET_NAME": '"Malgeul"',
    }


def project_settings(debug: bool) -> dict:
    s = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS": "YES",
        "CLANG_ANALYZER_NONNULL": "YES",
        "CLANG_CXX_LANGUAGE_STANDARD": '"gnu++20"',
        "CLANG_ENABLE_MODULES": "YES",
        "CLANG_ENABLE_OBJC_ARC": "YES",
        "CLANG_ENABLE_OBJC_WEAK": "YES",
        "COPY_PHASE_STRIP": "NO",
        "ENABLE_STRICT_OBJC_MSGSEND": "YES",
        "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
        "GCC_C_LANGUAGE_STANDARD": "gnu17",
        "GCC_NO_COMMON_BLOCKS": "YES",
        "IPHONEOS_DEPLOYMENT_TARGET": DEPLOY,
        "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
        "MTL_FAST_MATH": "YES",
        "SDKROOT": "iphoneos",
    }
    if debug:
        s.update({
            "DEBUG_INFORMATION_FORMAT": "dwarf",
            "ENABLE_TESTABILITY": "YES",
            "GCC_DYNAMIC_NO_PIC": "NO",
            "GCC_OPTIMIZATION_LEVEL": "0",
            "GCC_PREPROCESSOR_DEFINITIONS": '(\n\t\t\t\t\t"DEBUG=1",\n\t\t\t\t\t"$(inherited)",\n\t\t\t\t)',
            "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
            "ONLY_ACTIVE_ARCH": "YES",
            "SWIFT_ACTIVE_COMPILATION_CONDITIONS": '"DEBUG $(inherited)"',
            "SWIFT_OPTIMIZATION_LEVEL": '"-Onone"',
        })
    else:
        s.update({
            "DEBUG_INFORMATION_FORMAT": '"dwarf-with-dsym"',
            "ENABLE_NS_ASSERTIONS": "NO",
            "MTL_ENABLE_DEBUG_INFO": "NO",
            "SWIFT_COMPILATION_MODE": "wholemodule",
            "VALIDATE_PRODUCT": "YES",
        })
    return s


def config(id_, name, settings):
    body = common_target(settings)
    return f"""\t\t{id_} /* {name} */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
{body}
\t\t\t}};
\t\t\tname = {name};
\t\t}};"""


def phase(id_, isa, name, files=""):
    return f"""\t\t{id_} /* {name} */ = {{
\t\t\tisa = {isa};
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{files}\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};"""


pbx = f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{
\t}};
\tobjectVersion = 77;
\tobjects = {{

/* Begin PBXBuildFile section */
\t\t{I(0x30)} /* MalgeulShare.appex in Embed Foundation Extensions */ = {{isa = PBXBuildFile; fileRef = {I(0x20)} /* MalgeulShare.appex */; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};
\t\t{I(0x69)} /* MalgeulWatch.app in Embed Watch Content */ = {{isa = PBXBuildFile; fileRef = {I(0x60)} /* MalgeulWatch.app */; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};
\t\t{I(0x79)} /* MalgeulWidget.appex in Embed Foundation Extensions */ = {{isa = PBXBuildFile; fileRef = {I(0x70)} /* MalgeulWidget.appex */; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};
\t\t{I(0x51)} /* FluidAudio in Frameworks */ = {{isa = PBXBuildFile; productRef = {I(0x52)} /* FluidAudio */; }};
\t\t{I(0xA0)} /* FluidAudio in Frameworks (Mac) */ = {{isa = PBXBuildFile; productRef = {I(0xA1)} /* FluidAudio */; }};
\t\t{I(0xB1)} /* TinyASR in Frameworks */ = {{isa = PBXBuildFile; productRef = {I(0xB2)} /* TinyASR */; }};
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
\t\t{I(0x01)} /* Malgeul.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = Malgeul.app; sourceTree = BUILT_PRODUCTS_DIR; }};
\t\t{I(0x20)} /* MalgeulShare.appex */ = {{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = MalgeulShare.appex; sourceTree = BUILT_PRODUCTS_DIR; }};
\t\t{I(0x60)} /* MalgeulWatch.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = MalgeulWatch.app; sourceTree = BUILT_PRODUCTS_DIR; }};
\t\t{I(0x70)} /* MalgeulWidget.appex */ = {{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = MalgeulWidget.appex; sourceTree = BUILT_PRODUCTS_DIR; }};
\t\t{I(0x80)} /* MalgeulUITests.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = MalgeulUITests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};
\t\t{I(0x7D)} /* Widget-Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = "Widget-Info.plist"; sourceTree = "<group>"; }};
\t\t{I(0x6D)} /* Watch-Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = "Watch-Info.plist"; sourceTree = "<group>"; }};
\t\t{I(0x0B)} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = "<group>"; }};
\t\t{I(0x0C)} /* Share-Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = "Share-Info.plist"; sourceTree = "<group>"; }};
\t\t{I(0x0D)} /* Malgeul.entitlements */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.entitlements; path = Malgeul.entitlements; sourceTree = "<group>"; }};
\t\t{I(0x0E)} /* Share.entitlements */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.entitlements; path = Share.entitlements; sourceTree = "<group>"; }};
\t\t{I(0x8F)} /* UITest-Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = "UITest-Info.plist"; sourceTree = "<group>"; }};
\t\t{I(0xA2)} /* 말글.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = "말글.app"; sourceTree = BUILT_PRODUCTS_DIR; }};
\t\t{I(0xA4)} /* Mac-Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = "Mac-Info.plist"; sourceTree = "<group>"; }};
\t\t{I(0xA5)} /* Mac.entitlements */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.entitlements; path = Mac.entitlements; sourceTree = "<group>"; }};
/* End PBXFileReference section */

/* Begin PBXFileSystemSynchronizedBuildFileExceptionSet section */
\t\t{I(0xA6)} /* Exceptions for "Malgeul" folder in "MalgeulMac" target */ = {{
\t\t\tisa = PBXFileSystemSynchronizedBuildFileExceptionSet;
\t\t\tmembershipExceptions = (
{MAC_EXCLUDE_LINES}\t\t\t);
\t\t\ttarget = {I(0xAA)} /* MalgeulMac */;
\t\t}};
/* End PBXFileSystemSynchronizedBuildFileExceptionSet section */

/* Begin PBXFileSystemSynchronizedRootGroup section */
\t\t{I(0x02)} /* Malgeul */ = {{isa = PBXFileSystemSynchronizedRootGroup; exceptions = ({I(0xA6)} /* Exceptions for "Malgeul" folder in "MalgeulMac" target */, ); path = Malgeul; sourceTree = "<group>"; }};
\t\t{I(0xA3)} /* MalgeulMac */ = {{isa = PBXFileSystemSynchronizedRootGroup; path = MalgeulMac; sourceTree = "<group>"; }};
\t\t{I(0x21)} /* MalgeulShare */ = {{isa = PBXFileSystemSynchronizedRootGroup; path = MalgeulShare; sourceTree = "<group>"; }};
\t\t{I(0x61)} /* MalgeulWatch */ = {{isa = PBXFileSystemSynchronizedRootGroup; path = MalgeulWatch; sourceTree = "<group>"; }};
\t\t{I(0x40)} /* Shared */ = {{isa = PBXFileSystemSynchronizedRootGroup; path = Shared; sourceTree = "<group>"; }};
\t\t{I(0x71)} /* MalgeulWidget */ = {{isa = PBXFileSystemSynchronizedRootGroup; path = MalgeulWidget; sourceTree = "<group>"; }};
\t\t{I(0x7E)} /* LiveActivity */ = {{isa = PBXFileSystemSynchronizedRootGroup; path = LiveActivity; sourceTree = "<group>"; }};
\t\t{I(0x81)} /* MalgeulUITests */ = {{isa = PBXFileSystemSynchronizedRootGroup; path = MalgeulUITests; sourceTree = "<group>"; }};
/* End PBXFileSystemSynchronizedRootGroup section */

/* Begin PBXCopyFilesBuildPhase section */
\t\t{I(0x31)} /* Embed Foundation Extensions */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = "";
\t\t\tdstSubfolderSpec = 13;
\t\t\tfiles = (
\t\t\t\t{I(0x30)} /* MalgeulShare.appex in Embed Foundation Extensions */,
\t\t\t\t{I(0x79)} /* MalgeulWidget.appex in Embed Foundation Extensions */,
\t\t\t);
\t\t\tname = "Embed Foundation Extensions";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{I(0x6A)} /* Embed Watch Content */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = "$(CONTENTS_FOLDER_PATH)/Watch";
\t\t\tdstSubfolderSpec = 16;
\t\t\tfiles = (
\t\t\t\t{I(0x69)} /* MalgeulWatch.app in Embed Watch Content */,
\t\t\t);
\t\t\tname = "Embed Watch Content";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXCopyFilesBuildPhase section */

/* Begin PBXContainerItemProxy section */
\t\t{I(0x32)} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {I(0x09)} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {I(0x25)};
\t\t\tremoteInfo = MalgeulShare;
\t\t}};
\t\t{I(0x6B)} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {I(0x09)} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {I(0x65)};
\t\t\tremoteInfo = MalgeulWatch;
\t\t}};
\t\t{I(0x7B)} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {I(0x09)} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {I(0x75)};
\t\t\tremoteInfo = MalgeulWidget;
\t\t}};
\t\t{I(0x82)} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {I(0x09)} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {I(0x06)};
\t\t\tremoteInfo = Malgeul;
\t\t}};
/* End PBXContainerItemProxy section */

/* Begin PBXTargetDependency section */
\t\t{I(0x33)} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {I(0x25)} /* MalgeulShare */;
\t\t\ttargetProxy = {I(0x32)} /* PBXContainerItemProxy */;
\t\t}};
\t\t{I(0x6C)} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {I(0x65)} /* MalgeulWatch */;
\t\t\ttargetProxy = {I(0x6B)} /* PBXContainerItemProxy */;
\t\t}};
\t\t{I(0x7C)} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {I(0x75)} /* MalgeulWidget */;
\t\t\ttargetProxy = {I(0x7B)} /* PBXContainerItemProxy */;
\t\t}};
\t\t{I(0x83)} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {I(0x06)} /* Malgeul */;
\t\t\ttargetProxy = {I(0x82)} /* PBXContainerItemProxy */;
\t\t}};
/* End PBXTargetDependency section */

/* Begin PBXFrameworksBuildPhase section */
{phase(I(0x03), "PBXFrameworksBuildPhase", "Frameworks", f"\t\t\t\t{I(0x51)} /* FluidAudio in Frameworks */,\n\t\t\t\t{I(0xB1)} /* TinyASR in Frameworks */,\n")}
{phase(I(0xA8), "PBXFrameworksBuildPhase", "Frameworks", f"\t\t\t\t{I(0xA0)} /* FluidAudio in Frameworks (Mac) */,\n")}
{phase(I(0x23), "PBXFrameworksBuildPhase", "Frameworks")}
{phase(I(0x63), "PBXFrameworksBuildPhase", "Frameworks")}
{phase(I(0x73), "PBXFrameworksBuildPhase", "Frameworks")}
{phase(I(0x84), "PBXFrameworksBuildPhase", "Frameworks")}
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
\t\t{I(0x04)} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{I(0x02)} /* Malgeul */,
\t\t\t\t{I(0x21)} /* MalgeulShare */,
\t\t\t\t{I(0x61)} /* MalgeulWatch */,
\t\t\t\t{I(0x40)} /* Shared */,
\t\t\t\t{I(0x71)} /* MalgeulWidget */,
\t\t\t\t{I(0x7E)} /* LiveActivity */,
\t\t\t\t{I(0x81)} /* MalgeulUITests */,
\t\t\t\t{I(0xA3)} /* MalgeulMac */,
\t\t\t\t{I(0x0A)} /* Config */,
\t\t\t\t{I(0x05)} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{I(0x0A)} /* Config */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{I(0x0B)} /* Info.plist */,
\t\t\t\t{I(0x0C)} /* Share-Info.plist */,
\t\t\t\t{I(0x0D)} /* Malgeul.entitlements */,
\t\t\t\t{I(0x0E)} /* Share.entitlements */,
\t\t\t\t{I(0x6D)} /* Watch-Info.plist */,
\t\t\t\t{I(0x7D)} /* Widget-Info.plist */,
\t\t\t\t{I(0x8F)} /* UITest-Info.plist */,
\t\t\t\t{I(0xA4)} /* Mac-Info.plist */,
\t\t\t\t{I(0xA5)} /* Mac.entitlements */,
\t\t\t);
\t\t\tpath = Config;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{I(0x05)} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{I(0x01)} /* Malgeul.app */,
\t\t\t\t{I(0x20)} /* MalgeulShare.appex */,
\t\t\t\t{I(0x60)} /* MalgeulWatch.app */,
\t\t\t\t{I(0x70)} /* MalgeulWidget.appex */,
\t\t\t\t{I(0x80)} /* MalgeulUITests.xctest */,
\t\t\t\t{I(0xA2)} /* 말글.app */,
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
\t\t{I(0xAA)} /* MalgeulMac */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {I(0xAB)} /* Build configuration list for PBXNativeTarget "MalgeulMac" */;
\t\t\tbuildPhases = (
\t\t\t\t{I(0xA7)} /* Sources */,
\t\t\t\t{I(0xA8)} /* Frameworks */,
\t\t\t\t{I(0xA9)} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tfileSystemSynchronizedGroups = (
\t\t\t\t{I(0x02)} /* Malgeul */,
\t\t\t\t{I(0x40)} /* Shared */,
\t\t\t\t{I(0xA3)} /* MalgeulMac */,
\t\t\t);
\t\t\tname = MalgeulMac;
\t\t\tpackageProductDependencies = (
\t\t\t\t{I(0xA1)} /* FluidAudio */,
\t\t\t);
\t\t\tproductName = MalgeulMac;
\t\t\tproductReference = {I(0xA2)} /* 말글.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
\t\t{I(0x06)} /* Malgeul */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {I(0x10)} /* Build configuration list for PBXNativeTarget "Malgeul" */;
\t\t\tbuildPhases = (
\t\t\t\t{I(0x07)} /* Sources */,
\t\t\t\t{I(0x03)} /* Frameworks */,
\t\t\t\t{I(0x08)} /* Resources */,
\t\t\t\t{I(0x31)} /* Embed Foundation Extensions */,
\t\t\t\t{I(0x6A)} /* Embed Watch Content */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t\t{I(0x33)} /* PBXTargetDependency */,
\t\t\t\t{I(0x6C)} /* PBXTargetDependency */,
\t\t\t\t{I(0x7C)} /* PBXTargetDependency */,
\t\t\t);
\t\t\tfileSystemSynchronizedGroups = (
\t\t\t\t{I(0x02)} /* Malgeul */,
\t\t\t\t{I(0x40)} /* Shared */,
\t\t\t\t{I(0x7E)} /* LiveActivity */,
\t\t\t);
\t\t\tname = Malgeul;
\t\t\tpackageProductDependencies = (
\t\t\t\t{I(0x52)} /* FluidAudio */,
\t\t\t\t{I(0xB2)} /* TinyASR */,
\t\t\t);
\t\t\tproductName = Malgeul;
\t\t\tproductReference = {I(0x01)} /* Malgeul.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
\t\t{I(0x25)} /* MalgeulShare */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {I(0x28)} /* Build configuration list for PBXNativeTarget "MalgeulShare" */;
\t\t\tbuildPhases = (
\t\t\t\t{I(0x22)} /* Sources */,
\t\t\t\t{I(0x23)} /* Frameworks */,
\t\t\t\t{I(0x24)} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tfileSystemSynchronizedGroups = (
\t\t\t\t{I(0x21)} /* MalgeulShare */,
\t\t\t\t{I(0x40)} /* Shared */,
\t\t\t);
\t\t\tname = MalgeulShare;
\t\t\tpackageProductDependencies = (
\t\t\t);
\t\t\tproductName = MalgeulShare;
\t\t\tproductReference = {I(0x20)} /* MalgeulShare.appex */;
\t\t\tproductType = "com.apple.product-type.app-extension";
\t\t}};
\t\t{I(0x65)} /* MalgeulWatch */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {I(0x68)} /* Build configuration list for PBXNativeTarget "MalgeulWatch" */;
\t\t\tbuildPhases = (
\t\t\t\t{I(0x62)} /* Sources */,
\t\t\t\t{I(0x63)} /* Frameworks */,
\t\t\t\t{I(0x64)} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tfileSystemSynchronizedGroups = (
\t\t\t\t{I(0x61)} /* MalgeulWatch */,
\t\t\t);
\t\t\tname = MalgeulWatch;
\t\t\tpackageProductDependencies = (
\t\t\t);
\t\t\tproductName = MalgeulWatch;
\t\t\tproductReference = {I(0x60)} /* MalgeulWatch.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
\t\t{I(0x75)} /* MalgeulWidget */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {I(0x78)} /* Build configuration list for PBXNativeTarget "MalgeulWidget" */;
\t\t\tbuildPhases = (
\t\t\t\t{I(0x72)} /* Sources */,
\t\t\t\t{I(0x73)} /* Frameworks */,
\t\t\t\t{I(0x74)} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tfileSystemSynchronizedGroups = (
\t\t\t\t{I(0x71)} /* MalgeulWidget */,
\t\t\t\t{I(0x7E)} /* LiveActivity */,
\t\t\t);
\t\t\tname = MalgeulWidget;
\t\t\tpackageProductDependencies = (
\t\t\t);
\t\t\tproductName = MalgeulWidget;
\t\t\tproductReference = {I(0x70)} /* MalgeulWidget.appex */;
\t\t\tproductType = "com.apple.product-type.app-extension";
\t\t}};
\t\t{I(0x85)} /* MalgeulUITests */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {I(0x88)} /* Build configuration list for PBXNativeTarget "MalgeulUITests" */;
\t\t\tbuildPhases = (
\t\t\t\t{I(0x86)} /* Sources */,
\t\t\t\t{I(0x84)} /* Frameworks */,
\t\t\t\t{I(0x87)} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t\t{I(0x83)} /* PBXTargetDependency */,
\t\t\t);
\t\t\tfileSystemSynchronizedGroups = (
\t\t\t\t{I(0x81)} /* MalgeulUITests */,
\t\t\t);
\t\t\tname = MalgeulUITests;
\t\t\tpackageProductDependencies = (
\t\t\t);
\t\t\tproductName = MalgeulUITests;
\t\t\tproductReference = {I(0x80)} /* MalgeulUITests.xctest */;
\t\t\tproductType = "com.apple.product-type.bundle.ui-testing";
\t\t}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{I(0x09)} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1600;
\t\t\t\tLastUpgradeCheck = 1600;
\t\t\t\tTargetAttributes = {{
\t\t\t\t\t{I(0x06)} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;
\t\t\t\t\t}};
\t\t\t\t\t{I(0x25)} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;
\t\t\t\t\t}};
\t\t\t\t\t{I(0x65)} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;
\t\t\t\t\t}};
\t\t\t\t\t{I(0x75)} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;
\t\t\t\t\t}};
\t\t\t\t\t{I(0x85)} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;
\t\t\t\t\t}};
\t\t\t\t}};
\t\t\t}};
\t\t\tbuildConfigurationList = {I(0x11)} /* Build configuration list for PBXProject "Malgeul" */;
\t\t\tdevelopmentRegion = ko;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\tko,
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {I(0x04)};
\t\t\tminimizedProjectReferenceProxies = 1;
\t\t\tpackageReferences = (
\t\t\t\t{I(0x50)} /* XCRemoteSwiftPackageReference "FluidAudio" */,
\t\t\t\t{I(0xB0)} /* XCLocalSwiftPackageReference "Packages/TinyASR" */,
\t\t\t);
\t\t\tpreferredProjectObjectVersion = 77;
\t\t\tproductRefGroup = {I(0x05)} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{I(0x06)} /* Malgeul */,
\t\t\t\t{I(0xAA)} /* MalgeulMac */,
\t\t\t\t{I(0x25)} /* MalgeulShare */,
\t\t\t\t{I(0x65)} /* MalgeulWatch */,
\t\t\t\t{I(0x75)} /* MalgeulWidget */,
\t\t\t\t{I(0x85)} /* MalgeulUITests */,
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
{phase(I(0x08), "PBXResourcesBuildPhase", "Resources")}
{phase(I(0xA9), "PBXResourcesBuildPhase", "Resources")}
{phase(I(0x24), "PBXResourcesBuildPhase", "Resources")}
{phase(I(0x64), "PBXResourcesBuildPhase", "Resources")}
{phase(I(0x74), "PBXResourcesBuildPhase", "Resources")}
{phase(I(0x87), "PBXResourcesBuildPhase", "Resources")}
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
{phase(I(0x07), "PBXSourcesBuildPhase", "Sources")}
{phase(I(0xA7), "PBXSourcesBuildPhase", "Sources")}
{phase(I(0x22), "PBXSourcesBuildPhase", "Sources")}
{phase(I(0x62), "PBXSourcesBuildPhase", "Sources")}
{phase(I(0x72), "PBXSourcesBuildPhase", "Sources")}
{phase(I(0x86), "PBXSourcesBuildPhase", "Sources")}
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
{config(I(0x12), "Debug", project_settings(True))}
{config(I(0x13), "Release", project_settings(False))}
{config(I(0x14), "Debug", target_settings("app"))}
{config(I(0x15), "Release", target_settings("app"))}
{config(I(0xAC), "Debug", mac_settings())}
{config(I(0xAD), "Release", mac_settings())}
{config(I(0x26), "Debug", target_settings("share"))}
{config(I(0x27), "Release", target_settings("share"))}
{config(I(0x66), "Debug", watch_settings())}
{config(I(0x67), "Release", watch_settings())}
{config(I(0x76), "Debug", widget_settings())}
{config(I(0x77), "Release", widget_settings())}
{config(I(0x89), "Debug", uitest_settings())}
{config(I(0x8A), "Release", uitest_settings())}
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
\t\t{I(0x11)} /* Build configuration list for PBXProject "Malgeul" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{I(0x12)} /* Debug */,
\t\t\t\t{I(0x13)} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{I(0x10)} /* Build configuration list for PBXNativeTarget "Malgeul" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{I(0x14)} /* Debug */,
\t\t\t\t{I(0x15)} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{I(0x28)} /* Build configuration list for PBXNativeTarget "MalgeulShare" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{I(0x26)} /* Debug */,
\t\t\t\t{I(0x27)} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{I(0x68)} /* Build configuration list for PBXNativeTarget "MalgeulWatch" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{I(0x66)} /* Debug */,
\t\t\t\t{I(0x67)} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{I(0x78)} /* Build configuration list for PBXNativeTarget "MalgeulWidget" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{I(0x76)} /* Debug */,
\t\t\t\t{I(0x77)} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{I(0x88)} /* Build configuration list for PBXNativeTarget "MalgeulUITests" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{I(0x89)} /* Debug */,
\t\t\t\t{I(0x8A)} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{I(0xAB)} /* Build configuration list for PBXNativeTarget "MalgeulMac" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{I(0xAC)} /* Debug */,
\t\t\t\t{I(0xAD)} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
/* End XCConfigurationList section */

/* Begin XCRemoteSwiftPackageReference section */
\t\t{I(0x50)} /* XCRemoteSwiftPackageReference "FluidAudio" */ = {{
\t\t\tisa = XCRemoteSwiftPackageReference;
\t\t\trepositoryURL = "https://github.com/shin2012/FluidAudio.git";
\t\t\trequirement = {{
\t\t\t\tkind = revision;
\t\t\t\trevision = 455f57ccb797826372f84936d6b58f4b337976b8;
\t\t\t}};
\t\t}};
/* End XCRemoteSwiftPackageReference section */

/* Begin XCLocalSwiftPackageReference section */
\t\t{I(0xB0)} /* XCLocalSwiftPackageReference "Packages/TinyASR" */ = {{
\t\t\tisa = XCLocalSwiftPackageReference;
\t\t\trelativePath = Packages/TinyASR;
\t\t}};
/* End XCLocalSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
\t\t{I(0x52)} /* FluidAudio */ = {{
\t\t\tisa = XCSwiftPackageProductDependency;
\t\t\tpackage = {I(0x50)} /* XCRemoteSwiftPackageReference "FluidAudio" */;
\t\t\tproductName = FluidAudio;
\t\t}};
\t\t{I(0xA1)} /* FluidAudio */ = {{
\t\t\tisa = XCSwiftPackageProductDependency;
\t\t\tpackage = {I(0x50)} /* XCRemoteSwiftPackageReference "FluidAudio" */;
\t\t\tproductName = FluidAudio;
\t\t}};
\t\t{I(0xB2)} /* TinyASR */ = {{
\t\t\tisa = XCSwiftPackageProductDependency;
\t\t\tpackage = {I(0xB0)} /* XCLocalSwiftPackageReference "Packages/TinyASR" */;
\t\t\tproductName = TinyASR;
\t\t}};
/* End XCSwiftPackageProductDependency section */
\t}};
\trootObject = {I(0x09)} /* Project object */;
}}
"""

scheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{I(0x06)}" BuildableName = "Malgeul.app" BlueprintName = "Malgeul" ReferencedContainer = "container:Malgeul.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
   </TestAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{I(0x06)}" BuildableName = "Malgeul.app" BlueprintName = "Malgeul" ReferencedContainer = "container:Malgeul.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES">
   </ProfileAction>
   <AnalyzeAction buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""

scheme_uitest = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "NO" buildForProfiling = "NO" buildForArchiving = "NO" buildForAnalyzing = "YES">
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{I(0x85)}" BuildableName = "MalgeulUITests.xctest" BlueprintName = "MalgeulUITests" ReferencedContainer = "container:Malgeul.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{I(0x06)}" BuildableName = "Malgeul.app" BlueprintName = "Malgeul" ReferencedContainer = "container:Malgeul.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
         <TestableReference skipped = "NO" parallelizable = "YES">
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{I(0x85)}" BuildableName = "MalgeulUITests.xctest" BlueprintName = "MalgeulUITests" ReferencedContainer = "container:Malgeul.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>
      <MacroExpansion>
         <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{I(0x06)}" BuildableName = "Malgeul.app" BlueprintName = "Malgeul" ReferencedContainer = "container:Malgeul.xcodeproj">
         </BuildableReference>
      </MacroExpansion>
   </TestAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{I(0x06)}" BuildableName = "Malgeul.app" BlueprintName = "Malgeul" ReferencedContainer = "container:Malgeul.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolDirectoryChoice = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES">
   </ProfileAction>
   <AnalyzeAction buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""

scheme_mac = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{I(0xAA)}" BuildableName = "말글.app" BlueprintName = "MalgeulMac" ReferencedContainer = "container:Malgeul.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{I(0xAA)}" BuildableName = "말글.app" BlueprintName = "MalgeulMac" ReferencedContainer = "container:Malgeul.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""

proj = os.path.join(ROOT, "Malgeul.xcodeproj")
os.makedirs(os.path.join(proj, "xcshareddata", "xcschemes"), exist_ok=True)
open(os.path.join(proj, "project.pbxproj"), "w").write(pbx)
open(os.path.join(proj, "xcshareddata", "xcschemes", "Malgeul.xcscheme"), "w").write(scheme)
open(os.path.join(proj, "xcshareddata", "xcschemes", "MalgeulUITests.xcscheme"), "w").write(scheme_uitest)
open(os.path.join(proj, "xcshareddata", "xcschemes", "MalgeulMac.xcscheme"), "w").write(scheme_mac)
print("ok")
