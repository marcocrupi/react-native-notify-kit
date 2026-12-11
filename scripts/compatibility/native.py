"""Generate and inspect native Debug consumers without launching a device."""

import json
from pathlib import Path
import plistlib
import re
from xml.parsers.expat import ExpatError
import zipfile

from runner import CANDIDATE, HERE, KIT, Blocked, Failed, read_json, require, sanitized, sha256, tar_bytes


def dependency_maps(app):
    fields = ("dependencies", "devDependencies", "peerDependencies", "optionalDependencies", "overrides")
    package = read_json(app / "package.json")
    return {key: package.get(key) for key in fields}


def cng(run, app, expo_archive):
    embedded = tar_bytes(expo_archive, "package/template.tgz")
    template = app / "node_modules/expo/template.tgz"
    require(template.is_file() and template.read_bytes() == embedded, "Installed Expo native template changed")
    lock = sha256(app / "package-lock.json")
    maps = dependency_maps(app)
    require(not (app / run.name).exists(), "CNG fixture already has a native directory")
    run.checked("prebuild", ["./node_modules/.bin/expo", "prebuild", "--clean", "--no-install",
                            "--platform", run.name, "--template", str(template)], app, timeout=180, error=Failed)
    require((app / run.name).is_dir() and maps == dependency_maps(app)
            and sha256(app / "package-lock.json") == lock, "CNG did not preserve the locked consumer inputs")


def inside(path, parent):
    child = Path(path).resolve()
    return child.is_relative_to(parent.resolve()) and child.exists()


def autolink(run, app, family):
    if family == "bare":
        args = ["./node_modules/.bin/react-native", "config"]
    else:
        args = ["./node_modules/.bin/expo-modules-autolinking", "react-native-config",
                "--platform", run.name, "--json"]
    output = run.checked("autolink", args, app, error=Failed).read_text()
    try:
        # CLI banner output can precede the JSON. The configuration is the final document.
        config = json.loads(output[output.index("{"):])
        package = app / "node_modules" / KIT
        target = config["dependencies"][KIT]
        prop = "sourceDir" if run.name == "android" else "podspecPath"
        require(Path(target["root"]).resolve() == package.resolve() and
                Path(config["reactNativePath"]).resolve() == (app / "node_modules/react-native").resolve() and
                inside(target["platforms"][run.name][prop], package), "Autolink points at the wrong package")
        run.data["autolinkTarget"] = str(Path(target["platforms"][run.name][prop]).resolve()
                                         .relative_to(package.resolve()))
    except (ValueError, KeyError, TypeError) as error:
        raise Failed("Autolink output has no usable registration for this platform") from error


def record_lock(run, path, name):
    if path.is_file():
        run.record_text(name, path)
        run.data.setdefault("nativeLocks", {})[name] = sha256(path)


def tool_version(run, name, args, folder=None):
    log = run.checked(name, args, folder)
    run.data.setdefault("toolchain", {})[name] = sanitized(log.read_text().strip(), run.work)


def native_command(run, name, args, folder, timeout):
    try:
        return run.checked(name, args, folder, timeout, error=Failed)
    except Failed:
        log = (run.raw / f"{name}.log").read_text(errors="replace")
        if (re.search(r"failed to (?:install|find) the following Android SDK|"
                      r"licenses have not been accepted|SDK location not found|"
                      r"failed to find target with hash|not enough disk space|No space left on device|"
                      r"unable to find a destination|iOS .* is not installed|"
                      r"Could not (?:GET|HEAD)|UnknownHostException|"
                      r"execution failed for JdkImageTransform", log, re.I)
                or ("fmt/format-inl.h" in log and "consteval" in log)):
            raise Blocked(f"{name} hit an unavailable or incompatible SDK, toolchain or dependency")
        raise


def gradle_module_versions(log, module):
    revisions = set()
    for line in log.splitlines():
        if re.search(rf":{re.escape(module)}(?=:| )", line):
            selected = line.split(" -> ")[-1].split(" (")[0].strip()
            revision = selected.rsplit(":", 1)[-1]
            if re.fullmatch(r"[0-9][\w.-]*", revision):
                revisions.add(revision)
    return revisions


def android_versions(log, rn):
    runtime_start = log.find("debugRuntimeClasspath -")
    tools_start = log.find("> Task :buildEnvironment")
    require(runtime_start >= 0 and tools_start >= 0,
            "Missing actual Android dependency or build-tool graph")
    graph = log[min(runtime_start, tools_start):]
    runtime = log[runtime_start:].split("\n> Task ", 1)[0]
    tools = log[tools_start:].split("\n> Task ", 1)[0]
    require(f"project :{KIT}" in runtime and " FAILED" not in graph,
            "Android Debug dependency graph omitted NotifyKit or has unresolved dependencies")
    require(gradle_module_versions(runtime, "react-android") == {rn}, "Android graph selected another RN")
    hermes = gradle_module_versions(runtime, "hermes-android") | gradle_module_versions(runtime, "hermes-engine")
    require(len(hermes) == 1, "Android graph has no unique Hermes version")
    require(re.search(r"(?m)^classpath(?:$| -)", tools), "Missing Gradle build-tool dependency graph")
    agp_lines = "\n".join(line for line in tools.splitlines() if "com.android.tools.build:gradle:" in line)
    agp = gradle_module_versions(agp_lines, "gradle")
    kotlin = gradle_module_versions(tools, "kotlin-gradle-plugin")
    require(len(agp) == 1 and len(kotlin) == 1, "Missing actual AGP or Kotlin plugin version")
    return graph, {"react-android": rn, "hermes": next(iter(hermes)),
                   "agp": next(iter(agp)), "kotlin": next(iter(kotlin))}


def android(run, app, inputs):
    home = run.env.get("ANDROID_HOME") or run.env.get("ANDROID_SDK_ROOT")
    require(home and Path(home).is_dir(), "Android SDK is unavailable", Blocked)
    android_home = Path(home)
    if run.env.get("ANDROID_HOME") and run.env.get("ANDROID_SDK_ROOT"):
        require(Path(run.env["ANDROID_HOME"]).resolve() == Path(run.env["ANDROID_SDK_ROOT"]).resolve(),
                "Android SDK variables disagree", Blocked)
    run.env.update(ANDROID_HOME=home, ANDROID_SDK_ROOT=home)
    root = app / "android"
    wrapper = root / "gradle/wrapper/gradle-wrapper.properties"
    require(wrapper.is_file() and (root / "gradlew").is_file(), "Official Android wrapper is missing", Blocked)
    record_lock(run, wrapper, "gradle-wrapper.properties")
    tool_version(run, "java", ["java", "-version"])
    tool_version(run, "gradle", ["./gradlew", "--version"], root)
    run.data["androidAbis"] = ["arm64-v8a"]

    def compile_debug():
        return native_command(run, "android-build", [
            "./gradlew", "--no-daemon", "--console=plain", "--max-workers=3",
            "-PreactNativeArchitectures=arm64-v8a", "-I", str(HERE / "android-settings.gradle"),
            ":app:assembleDebug", ":app:dependencies", "--configuration", "debugRuntimeClasspath",
            ":buildEnvironment"], root, timeout=1500)

    def verify(output):
        log = output.read_text(errors="replace")
        lines = set(re.findall(r"(?m)^NOTIFYKIT_ANDROID_SETTINGS (\{.*\})$", log))
        require(len(lines) == 1, "Missing or ambiguous effective Android settings")
        settings = json.loads(lines.pop())
        run.data["androidSettings"] = settings
        require(settings["hermes"] == "true" and settings["newArch"] in ("true", None),
                "Unexpected Android architecture or engine settings")
        graph, versions = android_versions(log, inputs["packages"]["rn"]["version"])
        run.data["androidDependencies"] = versions
        cmake_commands = set()
        for cache in (root / "app/.cxx").glob("Debug/*/arm64-v8a/CMakeCache.txt"):
            cmake_commands.update(re.findall(r"(?m)^CMAKE_COMMAND:INTERNAL=(.*)$", cache.read_text()))
        require(len(cmake_commands) == 1, "Cannot identify the CMake executable used by the build", Blocked)
        tool_version(run, "cmake", [cmake_commands.pop(), "--version"])
        run.record_text("android-dependencies.txt", write_graph(run, graph))
        verify_apk(run, app, root, android_home, settings)

    return compile_debug, verify


def write_graph(run, graph):
    exported = run.raw / "android-dependencies.log"
    # Keep resolved dependencies and root Gradle/AGP/Kotlin graph, excluding Gradle's footer.
    exported.write_text(graph.split("\nBUILD SUCCESSFUL", 1)[0])
    return exported


def verify_apk(run, app, root, sdk, settings):
    autolinking = root / "app/build/generated/autolinking"
    require(any(re.search(r"new (?:io\.invertase\.notifee\.)?NotifeePackage\(", file.read_text())
                for file in autolinking.rglob("PackageList.java")), "No generated Java package registration")
    require(any("NotifeeSpec" in file.read_text() for file in autolinking.rglob("*.cpp")),
            "No generated C++ registration")
    codegen = app / "node_modules" / KIT / "android/build/generated/source/codegen"
    generated = sorted(str(path.relative_to(codegen)) for path in codegen.rglob("*Notifee*") if path.is_file())
    require(generated, "No Android NotifyKit Codegen files")
    apk = root / "app/build/outputs/apk/debug/app-debug.apk"
    require(apk.is_file(), "No Debug APK")
    tools = sdk / "build-tools" / settings["buildTools"]
    require(all((tools / name).is_file() for name in ("dexdump", "aapt2")),
            "The build's Android SDK binary inspection tools are unavailable", Blocked)
    nm = list((sdk / "ndk" / settings["ndk"] / "toolchains/llvm/prebuilt").glob("*/bin/llvm-nm"))
    require(len(nm) == 1, "The selected NDK lacks its ELF symbol inspector", Blocked)
    required = {f"Lio/invertase/notifee/{name};" for name in
                ("NotifeePackage", "NotifeeApiModule", "NativeNotifeeModuleSpec")}
    descriptors = set()
    with zipfile.ZipFile(apk) as archive:
        members = archive.namelist()
        arm = "lib/arm64-v8a/"
        require(any(arm + name in members for name in ("libhermes.so", "libhermesvm.so")),
                "Missing Hermes in the Debug APK")
        cpp = [name for name in members if name.startswith(arm) and name.endswith(".so")
               and ("appmodules" in name or "NotifeeSpec" in name)]
        linked = []
        for member in cpp:
            elf = Path(archive.extract(member, run.raw))
            symbols = run.checked(f"elf-{elf.stem}", [str(nm[0]), "-D", "--defined-only", str(elf)])
            definitions = symbols.read_text(errors="replace")
            if "NotifeeSpec_ModuleProvider" in definitions and "NativeNotifeeModuleSpecJSI" in definitions:
                linked.append(member)
            elf.unlink()
        require(linked, "APK missing defined arm64 NotifyKit C++ spec symbols")
        for member in members:
            if re.fullmatch(r"classes\d*\.dex", member):
                dex = Path(archive.extract(member, run.raw))
                dump = run.checked(f"dex-{dex.stem}", [str(tools / "dexdump"), str(dex)], timeout=90)
                with dump.open(errors="replace") as stream:
                    for line in stream:
                        if "Class descriptor" in line:
                            descriptors.update(name for name in required if name in line)
                dex.unlink()
                dump.unlink()
    require(descriptors == required, "APK missing a NotifyKit DEX class definition")
    badging = run.checked("aapt2", [str(tools / "aapt2"), "dump", "badging", str(apk)])
    require(f"package: name='{settings['applicationId']}'" in badging.read_text(),
            "Debug APK package identity mismatch")
    run.data["binary"] = {"sha256": sha256(apk), "classes": sorted(descriptors),
                          "cpp": linked, "codegen": generated}
    run.record_text("android-apk.txt", badging)


def ios(run, app, inputs):
    root = app / "ios"
    require((root / "Podfile").is_file(), "Stock iOS Podfile is unavailable", Blocked)
    tool_version(run, "xcode", ["xcodebuild", "-version"])
    tool_version(run, "simulatorSDK", ["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"])
    tool_version(run, "ruby", ["ruby", "--version"])
    tool_version(run, "bundler", ["bundle", "--version"])
    run.env.update(BUNDLE_GEMFILE=str(app / "Gemfile"), COCOAPODS_DISABLE_STATS="true")
    if inputs["family"] == "expo" and not (app / "Gemfile").exists():
        (app / "Gemfile").write_text('source "https://rubygems.org"\ngem "cocoapods", "1.16.2"\n')
    require((app / "Gemfile").is_file(), "Official iOS fixture has no Gemfile", Blocked)
    try:
        run.checked("bundle-install", ["bundle", "install", "--jobs", "3"], app, timeout=300)
    finally:
        record_lock(run, app / "Gemfile.lock", "Gemfile.lock")
    tool_version(run, "cocoapods", ["bundle", "exec", "pod", "--version"], root)
    try:
        run.checked("pods", ["bundle", "exec", "pod", "install"], root, timeout=480)
    finally:
        record_lock(run, root / "Podfile.lock", "Podfile.lock")
    lock = root / "Podfile.lock"
    require(lock.is_file() and (root / "Pods/Manifest.lock").is_file()
            and lock.read_bytes() == (root / "Pods/Manifest.lock").read_bytes(),
            "CocoaPods lock and installed native dependencies disagree", Blocked)
    derived = run.work / "derived"
    workspace = root / (CANDIDATE + ".xcworkspace")
    require(workspace.is_dir(), "CocoaPods did not create the expected workspace", Blocked)

    def compile_debug():
        return native_command(run, "ios-build", ["xcodebuild", "-workspace", workspace.name,
                              "-scheme", CANDIDATE, "-configuration", "Debug", "-destination",
                              "generic/platform=iOS Simulator", "-derivedDataPath", str(derived),
                              "-jobs", "3", "build"], root, timeout=1500)

    def verify(output):
        version = inputs["packages"]["notifykit"]["version"]
        rn = inputs["packages"]["rn"]["version"]
        local = lock.read_text()
        expected = [rf"(?m)^  - RNNotifee \({re.escape(version)}\)",
                    r'(?m)^  RNNotifee:\n    :path: ["\x27]?\.\./node_modules/react-native-notify-kit["\x27]?$',
                    rf"(?m)^  - React-Core \({re.escape(rn)}\)", r"(?m)^  - hermes-engine \(([^)]+)\)"]
        matches = [re.search(pattern, local) for pattern in expected]
        require(all(matches), "CocoaPods lock omitted the exact NotifyKit/RN linkage or Hermes")
        run.data["iosDependencies"] = {"RNNotifee": version, "React-Core": rn, "hermes": matches[-1][1]}
        require(sha256(lock) == run.data["nativeLocks"]["Podfile.lock"] and
                sha256(lock) == sha256(root / "Pods/Manifest.lock"), "CocoaPods lock changed during the build")
        generated = sorted(str(p.relative_to(root)) for p in (root / "build").rglob("*NotifeeSpec*") if p.is_file())
        require(generated and "NotifeeSpec" in output.read_text(errors="replace"),
                "No generated and compiled iOS NotifyKit spec")
        verify_simulator_app(run, derived, generated)

    return compile_debug, verify


def verify_simulator_app(run, derived, generated):
    product = derived / "Build/Products/Debug-iphonesimulator" / f"{CANDIDATE}.app"
    plist = product / "Info.plist"
    require(plist.is_file(), "Missing Debug simulator product")
    try:
        info = plistlib.loads(plist.read_bytes())
    except (ValueError, ExpatError) as error:
        raise Failed("Malformed simulator Info.plist") from error
    require(isinstance(info, dict) and isinstance(info.get("CFBundleExecutable"), str)
            and info["CFBundleExecutable"], "Simulator Info.plist lacks the app executable")
    require(info.get("CFBundleSupportedPlatforms") == ["iPhoneSimulator"],
            "iOS app is not a simulator binary")
    require(any(p.name in ("hermes.framework", "hermesvm.framework") for p in (product / "Frameworks").glob("*")),
            "Hermes is missing from the simulator app")
    for item in (product / f"{CANDIDATE}.debug.dylib", product / info["CFBundleExecutable"]):
        if not item.is_file():
            continue
        nm = run.checked(f"symbols-{item.name}", ["xcrun", "nm", "-m", str(item)])
        defined = [line for line in nm.read_text().splitlines() if "(undefined)" not in line]
        symbols = [line.strip() for line in defined if "OBJC_CLASS_$_NotifeeApiModule" in line or
                   "NativeNotifeeModuleSpec" in line]
        if (any("OBJC_CLASS_$_NotifeeApiModule" in line for line in symbols)
                and any("NativeNotifeeModuleSpec" in line for line in symbols)):
            toolchain = run.checked("macho-platform", ["xcrun", "vtool", "-show-build", str(item)])
            require("IOSSIMULATOR" in toolchain.read_text(), "Mach-O does not target iOS Simulator")
            witnesses = [next(line for line in symbols if marker in line)
                         for marker in ("OBJC_CLASS_$_NotifeeApiModule", "NativeNotifeeModuleSpec")]
            run.data["binary"] = {"sha256": sha256(item), "file": item.name, "codegen": generated,
                                  "definedSymbols": witnesses}
            run.record_text("ios-macho.txt", toolchain)
            return
    raise Failed("Debug simulator app lacks defined NotifyKit implementation and Codegen symbols")
