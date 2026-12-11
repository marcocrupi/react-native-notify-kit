"""Resolve exact npm inputs and screen a fresh published NotifyKit consumer."""

import argparse
import base64
from collections import Counter
import hashlib
import http.client
import io
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import sys
import tarfile
import urllib.parse
import urllib.request

import native
from runner import (CANDIDATE, HERE, KIT, Blocked, Failed, Run, json_bytes,
                    read_json, require, sanitized, sha256, tar_bytes, write_json)

REGISTRY = "https://registry.npmjs.org/"
HISTORICAL_SHA = "8f7492ae6ce916fc59775f001f86ce3b24e61a6fdc887bf97b867b32c0473b76"
CHECKPOINT = HERE / "checkpoint.json"


def stable(value):
    require(isinstance(value, str) and re.fullmatch(r"(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)", value),
            "Expected an exact stable release version (major.minor.patch)", Blocked)
    return value


def public_npm_url(url):
    if not isinstance(url, str):
        return False
    try:
        parsed = urllib.parse.urlsplit(url)
    except ValueError:
        return False
    return (parsed.scheme == "https" and parsed.netloc == "registry.npmjs.org"
            and parsed.path.startswith("/") and not parsed.query and not parsed.fragment)


def valid_distribution(url, integrity):
    return (public_npm_url(url) and isinstance(integrity, str)
            and re.fullmatch(r"sha512-[A-Za-z0-9+/]{86}==", integrity))


def fetch(url):
    require(public_npm_url(url), "Unexpected npm registry URL", Blocked)
    try:
        with urllib.request.urlopen(url, timeout=30) as response:
            require(public_npm_url(response.geturl()), "Unexpected registry redirect", Blocked)
            data = response.read(64 * 1024 * 1024 + 1)
    except (OSError, http.client.HTTPException) as error:
        raise Blocked("Public npm registry request failed") from error
    require(len(data) <= 64 * 1024 * 1024, "Registry input exceeded download limit", Blocked)
    return data


def metadata(name, version):
    if version != "latest":
        stable(version)
    try:
        entry = json.loads(fetch(f"{REGISTRY}{urllib.parse.quote(name, safe='@')}/{version}"))
    except ValueError as error:
        raise Blocked(f"Registry returned malformed JSON for {name}") from error
    require(isinstance(entry, dict), f"Registry returned invalid metadata for {name}", Blocked)
    actual = stable(entry.get("version"))
    require(entry.get("name") == name and (version == "latest" or version == actual),
            f"Registry returned an unexpected package or version for {name}", Blocked)
    dist = entry.get("dist")
    require(isinstance(dist, dict) and valid_distribution(dist.get("tarball"), dist.get("integrity")),
            f"Registry metadata has no usable public tarball and SHA-512 SRI for {name}", Blocked)
    return {"name": name, "version": actual, "url": dist["tarball"], "integrity": dist["integrity"]}


def verify_tarball(data, entry):
    sri = "sha512-" + base64.b64encode(hashlib.sha512(data).digest()).decode()
    require(sri == entry["integrity"], "Registry tarball SHA-512 mismatch")
    digest = hashlib.sha256(data).hexdigest()
    if entry.get("name") == KIT and entry.get("version") == "10.10.2":
        require(digest == HISTORICAL_SHA, "NotifyKit 10.10.2 SHA-256 mismatch")
    return digest


def expo_template_accepts(version, selector):
    # Publisher templates use exact, tilde or caret Expo dependencies.
    match = re.fullmatch(r"([~^]?)([1-9]\d*\.\d+\.\d+)", selector or "")
    if not match or not version:
        return False
    pin, lower = match.groups()
    actual, minimum = (tuple(map(int, item.split("."))) for item in (version, lower))
    if pin == "~":
        return actual[:2] == minimum[:2] and actual >= minimum
    if pin == "^":
        return actual[0] == minimum[0] and actual >= minimum
    return actual == minimum


def verify_pairing(family, rn, app, mapping=None, embedded=None, expo=None):
    require(app.get("dependencies", {}).get("react-native") == rn,
            "Official consumer template does not match the pinned RN patch", Blocked)
    if family == "expo":
        require((mapping or {}).get("react-native") == rn and
                (embedded or {}).get("dependencies", {}).get("react-native") == rn,
                "Expo bundled RN or embedded native template does not match the pinned RN patch", Blocked)
        for template in (app, embedded):
            require(expo_template_accepts(expo, template["dependencies"].get("expo")),
                    "Expo template requires a different Expo release range", Blocked)


def check_archives(run, inputs):
    archives = {}
    for key, entry in inputs["packages"].items():
        data = fetch(entry["url"])
        digest = verify_tarball(data, entry)
        manifest = json.loads(tar_bytes(data, "package/package.json"))
        require((manifest.get("name"), manifest.get("version")) == (entry["name"], entry["version"]),
                f"Archive manifest mismatch for {key}")
        archives[key] = data
        details = {**entry, "sha256": digest}
        if key == "notifykit":
            details["fileManifest"] = manifest_evidence(package_files(data))
        run.data.setdefault("archives", {})[key] = details
    rn = inputs["packages"]["rn"]["version"]
    if inputs["family"] == "bare":
        verify_pairing("bare", rn, json.loads(tar_bytes(archives["template"], "package/template/package.json")))
    else:
        expo = archives["expo"]
        embedded = tar_bytes(expo, "package/template.tgz")
        verify_pairing("expo", rn, json.loads(tar_bytes(archives["template"], "package/package.json")),
                       json.loads(tar_bytes(expo, "package/bundledNativeModules.json")),
                       json.loads(tar_bytes(embedded, "package/package.json")),
                       inputs["packages"]["expo"]["version"])
        run.data["embeddedTemplateSha256"] = hashlib.sha256(embedded).hexdigest()
    return archives


def extract_template(data, destination):
    destination.mkdir()
    top = destination / "package"
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
        for member in archive:
            parts = PurePosixPath(member.name).parts
            require(parts and parts[0] == "package" and ".." not in parts
                    and (member.isfile() or member.isdir()), "Unexpected Expo template archive member")
        archive.extractall(destination, filter="data")
    return top


def checked_lock(path):
    lock = read_json(path)
    require(isinstance(lock, dict) and lock.get("lockfileVersion") == 3
            and isinstance(lock.get("packages"), dict) and "" in lock["packages"],
            "Expected an npm v3 consumer lock", Blocked)
    for name, entry in lock["packages"].items():
        if name:
            path_parts = PurePosixPath(name).parts
            require(path_parts and path_parts[0] == "node_modules" and ".." not in path_parts
                    and public_npm_url(entry.get("resolved", "")) and entry.get("integrity")
                    and not entry.get("link"), "Consumer lock includes a non-registry or unlocked input", Blocked)
    return lock


def equivalent_locks(candidate, control):
    pristine = {path: record for path, record in control["packages"].items() if path}
    require(pristine and not any(path.endswith(f"/{KIT}") for path in pristine),
            "Pristine control has no independent dependency graph", Blocked)
    # npm recomputes reachability flags when removing NotifyKit, even for identical dependencies.
    fields = ("version", "resolved", "integrity", "dependencies", "optionalDependencies", "peerDependencies")
    for path, record in pristine.items():
        actual = candidate["packages"].get(path)
        require(actual and all(actual.get(field) == record.get(field) for field in fields),
                "Pristine control dependency graph differs from the candidate's shared entries", Blocked)
    return len(pristine)


def require_locked_packages(lock, packages):
    for entry in packages:
        name = entry["name"]
        paths = [path for path in lock["packages"] if path.endswith(f"/node_modules/{name}")
                 or path == f"node_modules/{name}"]
        require(paths == [f"node_modules/{name}"], f"Expected exactly one locked copy of {name}")
        actual = lock["packages"][paths[0]]
        require((actual["version"], actual["resolved"], actual["integrity"]) ==
                (entry["version"], entry["url"], entry["integrity"]), f"Lock identity mismatch for {name}")


def npm(run, name, args, folder):
    try:
        return run.checked(name, ["npm", *args, "--no-audit", "--no-fund"], folder, timeout=300)
    except Blocked:
        log = run.raw / f"{name}.log"
        if name.startswith("candidate-") and log.is_file() and re.search(
                r"\bcode ERESOLVE\b", log.read_text(errors="replace")):
            raise Failed("NotifyKit consumer dependency resolution failed")
        raise


def scaffold(run, inputs, archives):
    family = inputs["family"]
    if family == "bare":
        content = archives["template"]
        manifest = json.loads(tar_bytes(content, "package/template/package.json"))
        cli = stable(manifest.get("devDependencies", {}).get("@react-native-community/cli"))
        boot = run.work / "bootstrap"
        boot.mkdir()
        write_json(boot / "package.json", {"name": "compatibility-bootstrap", "version": "1.0.0",
                                          "dependencies": {"@react-native-community/cli": cli}})
        npm(run, "bootstrap-lock", ["install", "--package-lock-only", "--ignore-scripts"], boot)
        bootstrap_lock = capture_lock(run, "bootstrap", boot)
        npm(run, "bootstrap-ci", ["ci", "--ignore-scripts"], boot)
        require(sha256(boot / "package-lock.json") == bootstrap_lock, "npm ci changed the bootstrap lock")
        template_path = run.work / "template.tgz"
        template_path.write_bytes(content)
        run.checked("init", [str(boot / "node_modules/.bin/rnc-cli"), "init", CANDIDATE,
                             "--template", f"file:{template_path}", "--skip-install",
                             "--skip-git-init", "--pm", "npm"], timeout=180)
        app = run.work / CANDIDATE
        require(read_json(app / "package.json")["dependencies"]["react-native"] ==
                inputs["packages"]["rn"]["version"], "CLI scaffold changed the selected RN", Blocked)
    else:
        app = extract_template(archives["template"], run.work / "template")
        config = read_json(app / "app.json")
        expo = config["expo"]
        expo.update(name=CANDIDATE, slug="notify-compatibility")
        expo.setdefault("ios", {})["bundleIdentifier"] = "org.example.notifycompatibility"
        expo.setdefault("android", {})["package"] = "org.example.notifycompatibility"
        write_json(app / "app.json", config)
        package = read_json(app / "package.json")
        package["dependencies"]["expo"] = inputs["packages"]["expo"]["version"]
        write_json(app / "package.json", package)
    control = run.work / "pristine"
    shutil.copytree(app, control)
    candidate = read_json(app / "package.json")
    require(KIT not in candidate["dependencies"], "Template already depends on NotifyKit", Blocked)
    candidate["dependencies"][KIT] = inputs["packages"]["notifykit"]["version"]
    write_json(app / "package.json", candidate)
    shutil.copyfile(HERE / "notifykit-probe.ts", app / "notifykit-probe.ts")
    run.data["scaffold"] = {"family": family, "templateSha256": run.data["archives"]["template"]["sha256"]}
    return app, control


def capture_lock(run, name, directory):
    path = directory / "package-lock.json"
    checked_lock(path)
    digest = sha256(path)
    dest = run.diagnostics / "locks" / f"{name}-package-lock.json"
    dest.parent.mkdir(exist_ok=True)
    shutil.copyfile(path, dest)
    return digest


def root_packages(inputs):
    return [entry for key, entry in inputs["packages"].items() if key != "template"]


def generate_locks(run, inputs, app, control):
    npm(run, "candidate-lock", ["install", "--package-lock-only", "--ignore-scripts"], app)
    digests = {"candidate": capture_lock(run, "candidate", app)}
    shutil.copyfile(app / "package-lock.json", control / "package-lock.json")
    npm(run, "pristine-lock", ["install", "--package-lock-only", "--ignore-scripts"], control)
    digests["pristine"] = capture_lock(run, "pristine", control)

    candidate, pristine = (checked_lock(folder / "package-lock.json") for folder in (app, control))
    require_locked_packages(candidate, root_packages(inputs))
    require_locked_packages(pristine, [entry for entry in root_packages(inputs) if entry["name"] != KIT])
    run.data["sharedLockEntries"] = equivalent_locks(candidate, pristine)
    return digests


def install(run, locks, app, control):
    for key, folder in (("candidate", app), ("pristine", control)):
        npm(run, f"{key}-ci", ["ci"], folder)
        require(sha256(folder / "package-lock.json") == locks[key], "npm ci changed the consumer lock")


def package_files(data):
    files = {}
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as tar:
        for member in tar:
            if member.isdir():
                continue
            parts = PurePosixPath(member.name).parts
            require(member.isfile() and len(parts) > 1 and parts[0] == "package" and ".." not in parts,
                    "Unexpected file in package archive")
            path = PurePosixPath(*parts[1:]).as_posix()
            require(path not in files, "Duplicate file in package archive")
            with tar.extractfile(member) as stream:
                files[path] = hashlib.file_digest(stream, "sha256").hexdigest()
    require(files, "Empty package archive")
    return files


def manifest_evidence(files):
    return {"count": len(files), "sha256": hashlib.sha256(json_bytes(files)).hexdigest()}


def installed_files(data, folder):
    folder = folder.resolve()
    installed = {}
    for path, digest in package_files(data).items():
        file = folder / path
        require(file.resolve().is_relative_to(folder) and file.is_file() and not file.is_symlink(),
                "Installed package file is missing or outside its package")
        installed[path] = sha256(file)
        require(installed[path] == digest, "Installed package file differs from its verified registry archive")
    return {"archiveSha256": hashlib.sha256(data).hexdigest(), "fileManifest": manifest_evidence(installed)}


def identity(run, inputs, archives, locks, app, control, label):
    for kind, folder in (("candidate", app), ("pristine", control)):
        require(sha256(folder / "package-lock.json") == locks[kind], "Consumer npm lock changed")
        packages = root_packages(inputs)
        if kind == "pristine":
            packages = [entry for entry in packages if entry["name"] != KIT]
        require_locked_packages(checked_lock(folder / "package-lock.json"), packages)
        for entry in packages:
            name = entry["name"]
            path = folder / "node_modules" / name
            output = run.checked(f"{label}-{kind}-{name}", ["npm", "ls", "--all", "--parseable", name],
                                 folder, timeout=90, error=Failed)
            matches = {Path(line).resolve() for line in output.read_text().splitlines() if line.strip()}
            require(matches == {path.resolve()}, f"Expected one installed copy of {name}")
            manifest = read_json(path / "package.json")
            require((manifest["name"], manifest["version"]) == (name, entry["version"]),
                    f"Installed manifest mismatch for {name}")
    run.data.setdefault("identity", {})[label] = installed_files(archives["notifykit"], app / "node_modules" / KIT)


def diagnostic_entries(code, log):
    if code == 0 and not log.strip():
        return Counter()
    require(code in (1, 2) and log.strip(), "TypeScript did not produce a usable diagnostic result", Blocked)
    chunks = re.split(r"(?m)^(?=\S[^\n]*\(\d+,\d+\): error TS\d+:)", log.strip())
    entries = [item.strip() for item in chunks if item.strip()]
    require(entries and all(re.match(r"^\S[^\n]*\(\d+,\d+\): error TS\d+:", entry)
                            and not re.search(r"(?m)^error TS\d+:", entry) for entry in entries),
            "TypeScript reported a configuration or compiler failure", Blocked)
    return Counter(entries)


def classify_types(candidate_exit, candidate_log, pristine_exit, pristine_log):
    candidate = diagnostic_entries(candidate_exit, candidate_log)
    pristine = diagnostic_entries(pristine_exit, pristine_log)
    added = candidate - pristine
    require(not added and not any(KIT in item or "notifykit-probe" in item for item in candidate),
            "Consumer TypeScript added diagnostics or reported an error in the public NotifyKit import")
    return {"status": "PASS_UPSTREAM" if candidate else "PASS",
            "candidateDiagnostics": sum(candidate.values()), "pristineDiagnostics": sum(pristine.values())}


def typecheck(run, app, control):
    results = []
    for key, folder in (("candidate", app), ("pristine", control)):
        tsc = folder / "node_modules/.bin/tsc"
        require(tsc.is_file() and (folder / "tsconfig.json").is_file(), "Missing template TypeScript tooling", Blocked)
        args = [str(tsc), "-p", "tsconfig.json", "--noEmit", "--pretty", "false"]
        if key == "candidate":
            files = run.checked("ts-files", [*args, "--listFilesOnly"], folder, timeout=90)
            listed = set(files.read_text().splitlines())
            entry = read_json(folder / "node_modules" / KIT / "package.json")["types"]
            require(str(folder / "notifykit-probe.ts") in listed and
                    str((folder / "node_modules" / KIT / entry).resolve()) in listed,
                    "TypeScript did not compile the public probe and published declarations")
        code, output = run.command(f"ts-{key}", args, folder, timeout=90)
        normal = output.read_text(errors="replace").replace(str(folder) + "/", "")
        results.extend([code, normal])
        (run.diagnostics / f"ts-{key}.txt").write_text(sanitized(normal, run.work))
    result = classify_types(*results)
    run.data["typescript"] = result
    return result["status"]


def tooling_fingerprint():
    files = [HERE / name for name in ("runner.py", "screen.py", "native.py",
                                      "notifykit-probe.ts", "android-settings.gradle")]
    files.append(HERE.parents[1] / ".github/workflows/compatibility.yml")
    return hashlib.sha256(json_bytes({path.name: sha256(path) for path in files})).hexdigest()


def package_names(family):
    names = {"rn": "react-native", "notifykit": KIT}
    if family == "bare":
        names["template"] = "@react-native-community/template"
    else:
        names.update(expo="expo", template="expo-template-blank-typescript")
    return names


def checkpoint_decision(inputs, checkpoint, *, force, latest):
    if force:
        return "SCREEN", "Screening forced"
    if not latest:
        return "SCREEN", "Pinned or Expo screening requested"
    try:
        approved = read_json(checkpoint)
    except FileNotFoundError:
        approved = None
    except (OSError, ValueError):
        return "SCREEN", "Could not read the maintainer checkpoint"
    if approved == inputs:
        return "SKIPPED", "Published inputs match the maintainer checkpoint"
    return "SCREEN", "Published inputs changed or no checkpoint is approved"


def resolve(args):
    if args.family == "bare":
        require(not (args.expo or args.template), "Bare screening takes only RN and NotifyKit versions", Blocked)
    else:
        stable(args.rn)
        stable(args.expo)
        stable(args.template)

    names = package_names(args.family)
    rn = metadata(names["rn"], args.rn)
    template = rn["version"] if args.family == "bare" else args.template
    packages = {"rn": rn, "notifykit": metadata(KIT, args.notifykit),
                "template": metadata(names["template"], template)}
    if args.family == "expo":
        packages["expo"] = metadata(names["expo"], args.expo)
    inputs = {"family": args.family, "tooling": tooling_fingerprint(), "packages": packages}
    latest = args.family == "bare" and args.rn == args.notifykit == "latest"
    decision, reason = checkpoint_decision(inputs, CHECKPOINT, force=args.force, latest=latest)
    if args.output:
        write_json(args.output, inputs)
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a") as out:
            out.write(f"decision={decision}\n")
            out.write("resolved=" + json.dumps(inputs, separators=(",", ":")) + "\n")
    # Keep a copy that maintainers can review and promote to the checkpoint.
    publish_summary(f"{decision} — {reason}\n\n```json\n{json_bytes(inputs).decode()}```")


def read_inputs(path):
    inputs = read_json(path)
    require(isinstance(inputs, dict) and inputs.get("family") in ("bare", "expo")
            and inputs.get("tooling") == tooling_fingerprint(), "Unexpected qualification inputs or tooling", Blocked)
    names = package_names(inputs["family"])
    packages = inputs.get("packages")
    require(isinstance(packages, dict) and packages.keys() == names.keys(), "Missing resolved npm packages", Blocked)
    for key, name in names.items():
        entry = packages[key]
        require(isinstance(entry, dict) and entry.get("name") == name
                and valid_distribution(entry.get("url"), entry.get("integrity")),
                f"Invalid resolved npm input for {name}", Blocked)
        stable(entry.get("version"))
    if inputs["family"] == "bare":
        require(packages["rn"]["version"] == packages["template"]["version"],
                "Resolved bare template does not match the RN patch", Blocked)
    return inputs


def screen_lane(run, inputs):
    run.data["inputs"] = inputs

    def inputs_gate():
        for tool in ("node", "npm"):
            native.tool_version(run, tool, [tool, "--version"])
        return check_archives(run, inputs)

    archives = run.gate("archives", inputs_gate)
    app, control = run.gate("scaffold", lambda: scaffold(run, inputs, archives))
    locks = run.gate("locks", lambda: generate_locks(run, inputs, app, control))
    run.gate("install", lambda: install(run, locks, app, control))
    run.gate("identity", lambda: identity(run, inputs, archives, locks, app, control, "pre"))
    run.gate("types", lambda: typecheck(run, app, control))
    if inputs["family"] == "expo":
        run.gate("clean_cng", lambda: native.cng(run, app, archives["expo"]))
    run.gate("autolink", lambda: native.autolink(run, app, inputs["family"]))
    build = native.android if run.name == "android" else native.ios
    compile_debug, verify = run.gate("prerequisites", lambda: build(run, app, inputs))
    output = run.gate("native_build", compile_debug)
    run.gate("binary", lambda: verify(output))
    run.gate("final_identity", lambda: identity(run, inputs, archives, locks, app, control, "post"))


def publish_summary(text):
    print(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
            summary.write(text + "\n")


def report(decision, resolution, android, ios):
    if resolution == "success" and decision == "SKIPPED" and android == ios == "skipped":
        statuses = ("SKIPPED", "SKIPPED")
    elif resolution == "success" and decision == "SCREEN":
        labels = {"success": "BUILD_VERIFIED", "failure": "BUILD_FAILED"}
        statuses = (labels.get(android, "BLOCKED"), labels.get(ios, "BLOCKED"))
    else:
        statuses = ("BLOCKED", "BLOCKED")
    publish_summary("\n".join((
        f"Metadata job: `{resolution or 'unavailable'}`",
        "",
        "| Platform | GitHub job | Build screening |",
        "| --- | --- | --- |",
        f"| Android | {android or 'unavailable'} | {statuses[0]} |",
        f"| iOS | {ios or 'unavailable'} | {statuses[1]} |",
    )))
    return int(any(status not in ("BUILD_VERIFIED", "SKIPPED") for status in statuses))


def lane(args):
    run = Run(args.work, args.diagnostics, args.platform)
    try:
        inputs = run.gate("inputs", lambda: read_inputs(args.inputs))
        screen_lane(run, inputs)
    except (Blocked, Failed) as error:
        reason = sanitized(str(error), run.work)
        run.data["reason"] = reason
        print(f"{args.platform}: {reason}", file=sys.stderr)
        return 1
    finally:
        write_json(run.diagnostics / f"{args.platform}.json", run.data)
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    request = commands.add_parser("resolve")
    request.add_argument("--family", choices=("bare", "expo"), default="bare")
    request.add_argument("--rn", default="latest")
    request.add_argument("--expo", default="")
    request.add_argument("--template", default="")
    request.add_argument("--notifykit", default="latest")
    request.add_argument("--force", action="store_true")
    request.add_argument("--output", type=Path)
    native_lane = commands.add_parser("lane")
    native_lane.add_argument("platform", choices=("android", "ios"))
    native_lane.add_argument("--inputs", type=Path, required=True)
    native_lane.add_argument("--work", type=Path, required=True)
    native_lane.add_argument("--diagnostics", type=Path, required=True)
    reporting = commands.add_parser("report")
    for arg in ("decision", "resolution", "android", "ios"):
        reporting.add_argument(arg)
    args = parser.parse_args()
    try:
        if args.action == "resolve":
            resolve(args)
            return 0
        if args.action == "lane":
            return lane(args)
        return report(args.decision, args.resolution, args.android, args.ios)
    except (Blocked, Failed, OSError) as error:
        print(f"{args.action}: {sanitized(str(error), Path.cwd())}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
