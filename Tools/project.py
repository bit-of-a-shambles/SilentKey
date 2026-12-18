#!/usr/bin/env python3
"""Regenerate the checked-in Xcode project, using only the standard library."""
import hashlib
import json
import os
import re
from pathlib import Path

os.chdir(Path(__file__).resolve().parents[1])
proj = Path("SilentKey.xcodeproj")
schemes = proj / "xcshareddata/xcschemes"
schemes.mkdir(parents=True, exist_ok=True)
objects = {}


def uid(name):
    return hashlib.sha256(name.encode()).hexdigest().upper()[:24]


def obj(key, kind, **fields):
    assert uid(key) not in objects, key
    objects[uid(key)] = dict(isa=kind, **fields)
    return uid(key)


def encode(value, indent=0):
    lead = "\t" * indent
    if isinstance(value, dict):
        return "{\n" + "".join(
            lead + "\t" + encode(key) + " = " + encode(val, indent + 1) + ";\n"
            for key, val in value.items()) + lead + "}"
    if isinstance(value, list):
        return "(" + "".join(encode(entry, indent) + ", " for entry in value) + ")"
    value = str(value)
    return value if re.fullmatch("[a-zA-Z0-9_]+", value) else json.dumps(value)


def configs(key, common):
    refs = []
    for config in ["Debug", "Release"]:
        settings = dict(common)
        if key == "project":
            if config == "Debug":
                settings.update(SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG $(inherited)",
                                DEBUG_INFORMATION_FORMAT="dwarf", SWIFT_OPTIMIZATION_LEVEL="-Onone",
                                GCC_OPTIMIZATION_LEVEL="0", ONLY_ACTIVE_ARCH="YES")
            else:
                settings.update(SWIFT_COMPILATION_MODE="wholemodule",
                                DEBUG_INFORMATION_FORMAT="dwarf-with-dsym", SWIFT_OPTIMIZATION_LEVEL="-O",
                                ENABLE_NS_ASSERTIONS="NO")
        refs.append(obj(key + config, "XCBuildConfiguration", buildSettings=settings, name=config))
    return obj(key + "configs", "XCConfigurationList", buildConfigurations=refs,
               defaultConfigurationIsVisible=0, defaultConfigurationName="Release")


def scheme(name, ref):
    item = (f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ref}" '
            f'BuildableName="SilentKey.app" BlueprintName="{name}" ReferencedContainer="container:SilentKey.xcodeproj"/>')
    (schemes / (name + ".xcscheme")).write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1620" version="1.7">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
    <BuildActionEntries>
      <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
        {item}
      </BuildActionEntry>
    </BuildActionEntries>
  </BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB"><Testables/></TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES">
    <BuildableProductRunnable runnableDebuggingMode="0">{item}</BuildableProductRunnable>
  </LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES">
    <BuildableProductRunnable runnableDebuggingMode="0">{item}</BuildableProductRunnable>
  </ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')


groups, products, targets, refs = [], [], [], {}
dylib = "Vendor/libonnxruntime.1.24.2.dylib"
framework = "Vendor/onnxruntime.xcframework"
llama = "Vendor/llama.xcframework"
resources = ["App/Assets.xcassets", "App/PrivacyInfo.xcprivacy",
             "Vendor/LICENSE.txt", "Vendor/ThirdPartyNotices.txt", "Vendor/llama-LICENSE.txt"]
types = {".swift": "sourcecode.swift", ".h": "sourcecode.c.h", ".c": "sourcecode.c.c",
         ".dylib": "compiled.mach-o.dylib", ".xcframework": "wrapper.xcframework",
         ".xcassets": "folder.assetcatalog", ".xcprivacy": "text.xml", ".txt": "text"}
for group in ["App", "Core", "Mac", "Vendor"]:
    paths = sorted(str(p) for p in Path(group).glob("*") if p.suffix in (".swift", ".h", ".c"))
    paths.extend(p for p in resources + [dylib, framework, llama] if p.startswith(group + "/"))
    for path in paths:
        p = Path(path)
        refs[path] = obj(path, "PBXFileReference", lastKnownFileType=types[p.suffix],
                         path=p.name, sourceTree="<group>")
    groups.append(obj(group + "group", "PBXGroup", children=[refs[p] for p in paths],
                      path=group, sourceTree="<group>"))

for platform in ["Mac", "iOS"]:
    mac = platform == "Mac"
    name = "SilentKey-" + platform
    product = obj(name + "app", "PBXFileReference", explicitFileType="wrapper.application",
                  includeInIndex=0, path="SilentKey.app", sourceTree="BUILT_PRODUCTS_DIR")
    products.append(product)
    sources = [p for p in refs if p.endswith((".swift", ".c")) and (mac or not p.startswith("Mac/"))]

    def phase(kind, paths, **opts):
        files = []
        for path in paths:
            flags = ["CodeSignOnCopy", "RemoveHeadersOnCopy"] if path == llama else ["CodeSignOnCopy"]
            attributes = {"settings": {"ATTRIBUTES": flags}} if kind == "CopyFiles" else {}
            # b6500's module map omits ggml-opt.h. Compile just the llama
            # bridge with textual headers, as the standalone test runner does.
            if kind == "Sources" and path == "Core/Context.c":
                attributes = {"settings": {"COMPILER_FLAGS": "-fno-modules"}}
            files.append(obj(name + kind + path, "PBXBuildFile", fileRef=refs[path], **attributes))
        return obj(name + kind, "PBX" + kind + "BuildPhase", buildActionMask=2147483647,
                   files=files, runOnlyForDeploymentPostprocessing=0, **opts)

    phases = [phase("Sources", sources), phase("Frameworks", [dylib if mac else framework, llama]),
              phase("Resources", resources)]
    settings = dict(
        PRODUCT_NAME="SilentKey", PRODUCT_BUNDLE_IDENTIFIER="org.silentkey.app." + platform.lower(),
        GENERATE_INFOPLIST_FILE="YES", INFOPLIST_KEY_CFBundleDisplayName="SilentKey",
        INFOPLIST_KEY_NSCameraUsageDescription="SilentKey uses the camera to read your lip movements on this device.",
        MARKETING_VERSION="0.2.0", CURRENT_PROJECT_VERSION="2", ASSETCATALOG_COMPILER_APPICON_NAME="AppIcon",
        HEADER_SEARCH_PATHS=["$(inherited)", "$(SRCROOT)/Vendor/include"],
        SWIFT_OBJC_BRIDGING_HEADER="Core/Reader.h", ENABLE_PREVIEWS="YES",
        OTHER_LDFLAGS=["$(inherited)", "-lc++", "-liconv", "-framework", "CoreML", "-framework", "Accelerate", "-framework", "Metal"])
    phases.append(phase("CopyFiles", [dylib, llama] if mac else [llama],
                        name="Embed Frameworks", dstPath="", dstSubfolderSpec=10))
    if mac:
        settings.update(SDKROOT="macosx", SUPPORTED_PLATFORMS="macosx", ARCHS="arm64",
                        MACOSX_DEPLOYMENT_TARGET="14.0", CODE_SIGN_IDENTITY="-",
                        ENABLE_APP_SANDBOX="NO", ENABLE_HARDENED_RUNTIME="NO",
                        LIBRARY_SEARCH_PATHS=["$(inherited)", "$(SRCROOT)/Vendor"],
                        LD_RUNPATH_SEARCH_PATHS=["$(inherited)", "@executable_path/../Frameworks"])
    else:
        settings.update(SDKROOT="iphoneos", SUPPORTED_PLATFORMS="iphoneos iphonesimulator",
                        IPHONEOS_DEPLOYMENT_TARGET="17.0", TARGETED_DEVICE_FAMILY="1",
                        SUPPORTS_MACCATALYST="NO", SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD="NO",
                        CODE_SIGN_STYLE="Automatic", INFOPLIST_KEY_UILaunchScreen_Generation="YES",
                        INFOPLIST_KEY_UIApplicationSceneManifest_Generation="YES",
                        INFOPLIST_KEY_UISupportedInterfaceOrientations="UIInterfaceOrientationPortrait",
                        LD_RUNPATH_SEARCH_PATHS=["$(inherited)", "@executable_path/Frameworks"])
    target = obj(name, "PBXNativeTarget", buildConfigurationList=configs(name, settings),
                 buildPhases=phases, buildRules=[], dependencies=[], name=name, productName="SilentKey",
                 productReference=product, productType="com.apple.product-type.application")
    targets.append(target)
    scheme(name, target)

product_group = obj("products", "PBXGroup", children=products, name="Products", sourceTree="<group>")
main = obj("main", "PBXGroup", children=groups + [product_group], sourceTree="<group>")
common = dict(SWIFT_VERSION="5.0", CLANG_ENABLE_MODULES="YES", CLANG_ENABLE_OBJC_ARC="YES",
              GCC_C_LANGUAGE_STANDARD="c11", ENABLE_USER_SCRIPT_SANDBOXING="YES",
              ALWAYS_SEARCH_USER_PATHS="NO", CLANG_CXX_LANGUAGE_STANDARD="c++17")
project = obj("project", "PBXProject", attributes={"LastSwiftUpdateCheck": "1620", "LastUpgradeCheck": "1620"},
              buildConfigurationList=configs("project", common), compatibilityVersion="Xcode 14.0",
              developmentRegion="en", hasScannedForEncodings=0, knownRegions=["en", "Base"],
              mainGroup=main, productRefGroup=product_group, projectDirPath="", projectRoot="", targets=targets)
body = encode(dict(archiveVersion=1, classes={}, objectVersion=56, objects=objects, rootObject=project))
(proj / "project.pbxproj").write_text("// !$*UTF8*$!\n" + body + "\n")
