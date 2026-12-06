import base64
import copy
from contextlib import redirect_stderr, redirect_stdout
import hashlib
import io
import json
import os
from pathlib import Path
import sys
import tarfile
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from native import android_versions, verify_simulator_app
from runner import Run, write_json

from screen import (Blocked, Failed, check_archives, checkpoint_decision, classify_types,
                    equivalent_locks, installed_files, lane, metadata, read_inputs, report, resolve, stable,
                    verify_pairing, verify_tarball)


class ScreeningTest(unittest.TestCase):
    def test_stable_rejects_tags_prereleases_and_shell_input(self):
        for value in ("latest", "0.88.1-rc.1", "0.89.0-nightly", "0.88.1+build", "0.88.1\n"):
            with self.subTest(value=value), self.assertRaises(Blocked):
                stable(value)
        self.assertEqual(stable("0.88.1"), "0.88.1")

    def test_bare_template_patch_mismatch(self):
        with self.assertRaises(Blocked):
            verify_pairing("bare", "0.88.1", {"dependencies": {"react-native": "0.88.0"}})

    def test_expo_requires_agreement_from_all_three_sources(self):
        app = {"dependencies": {"react-native": "0.88.1", "expo": "~58.1.1"}}
        mapping = {"react-native": "0.88.1"}
        verify_pairing("expo", "0.88.1", app, mapping, app, "58.1.1")
        for blank, bundled, native in (({}, mapping, app), (app, {}, app), (app, mapping, {})):
            with self.assertRaises(Blocked):
                verify_pairing("expo", "0.88.1", blank, bundled, native, "58.1.1")
        with self.assertRaises(Blocked):
            verify_pairing("expo", "0.88.1", app, mapping, app, "58.2.0")

    def test_registry_integrity_mismatch(self):
        with self.assertRaises(Failed):
            verify_tarball(b"other bytes", {"integrity": "sha512-wrong"})

    def test_published_and_installed_manifest_bind_paths_and_bytes(self):
        names = {"rn": "react-native", "notifykit": "react-native-notify-kit",
                 "template": "@react-native-community/template"}
        archives, packages = {}, {}
        kit_files = {"package.json": json.dumps({"name": names["notifykit"], "version": "1.2.3"}).encode(),
                     "index.js": b"export {};\n"}
        for key, name in names.items():
            stream = io.BytesIO()
            files = {"package.json": json.dumps({"name": name, "version": "1.2.3"}).encode()}
            if key == "template":
                files["template/package.json"] = b'{"dependencies":{"react-native":"1.2.3"}}'
            elif key == "notifykit":
                files = kit_files
            with tarfile.open(fileobj=stream, mode="w:gz") as archive:
                for path, data in files.items():
                    member = tarfile.TarInfo(f"package/{path}")
                    member.size = len(data)
                    archive.addfile(member, io.BytesIO(data))
            url = f"https://registry.npmjs.org/{name}/-/1.2.3.tgz"
            archives[url] = stream.getvalue()
            integrity = base64.b64encode(hashlib.sha512(archives[url]).digest()).decode()
            packages[key] = {"name": name, "version": "1.2.3", "url": url, "integrity": "sha512-" + integrity}

        run = SimpleNamespace(data={})
        with patch("screen.fetch", side_effect=archives.__getitem__):
            data = check_archives(run, {"family": "bare", "packages": packages})["notifykit"]
        expected = run.data["archives"]["notifykit"]
        self.assertEqual(expected["fileManifest"]["count"], len(kit_files))
        with TemporaryDirectory() as temp:
            folder = Path(temp)
            for path, contents in kit_files.items():
                (folder / path).write_bytes(contents)
            self.assertEqual(installed_files(data, folder),
                             {"archiveSha256": expected["sha256"], "fileManifest": expected["fileManifest"]})
            (folder / "index.js").write_bytes(b"export {changed};\n")
            with self.assertRaises(Failed):
                installed_files(data, folder)
            (folder / "index.js").write_bytes(kit_files["index.js"])
            (folder / "index.js").rename(folder / "same-bytes.js")
            with self.assertRaises(Failed):
                installed_files(data, folder)

    def test_upstream_errors_require_matching_control(self):
        upstream = "node_modules/react-native/types.d.ts(10,4): error TS2345: Bad type\n  Detail.\n"
        self.assertEqual(classify_types(2, upstream, 2, upstream)["status"], "PASS_UPSTREAM")
        with self.assertRaises(Failed):
            classify_types(2, upstream * 2, 2, upstream)
        with self.assertRaises(Failed):
            classify_types(2, upstream + "notifykit-probe.ts(1,1): error TS2307: Missing\n", 2, upstream)
        with self.assertRaises(Blocked):
            classify_types(2, upstream, 127, "")
        with self.assertRaises(Blocked):
            classify_types(2, "error TS5058: Bad config", 2, "error TS5058: Bad config")
        with self.assertRaises(Blocked):
            classify_types(0, upstream, 2, upstream)

    def test_shared_locks_must_match_by_path_and_integrity(self):
        rn = {"version": "0.88.1", "resolved": "https://registry.npmjs.org/react-native/-/a.tgz",
              "integrity": "sha512-a"}
        control = {"packages": {"": {}, "node_modules/react-native": rn}}
        candidate = copy.deepcopy(control)
        candidate["packages"]["node_modules/react-native-notify-kit"] = {}
        candidate["packages"]["node_modules/react-native"]["devOptional"] = True
        self.assertEqual(equivalent_locks(candidate, control), 1)
        candidate["packages"]["node_modules/react-native"]["integrity"] = "sha512-b"
        with self.assertRaises(Blocked):
            equivalent_locks(candidate, control)
        del candidate["packages"]["node_modules/react-native"]
        with self.assertRaises(Blocked):
            equivalent_locks(candidate, control)

    def test_gradle_graph_reports_selected_tool_versions(self):
        runtime = r"""> Task :app:dependencies

debugRuntimeClasspath - Runtime
+--- project :react-native-notify-kit
+--- com.facebook.react:react-android:0.88.1
\--- com.facebook.hermes:hermes-android:260318099.0.5
"""
        tools = r"""> Task :buildEnvironment

classpath
+--- com.android.tools.build:gradle:9.2.1
\--- org.jetbrains.kotlin:kotlin-gradle-plugin:2.2.0 -> 2.2.10 (*)
"""
        for order, log in (("runtime first", runtime + tools), ("build tools first", tools + runtime)):
            with self.subTest(order=order):
                graph, versions = android_versions(log, "0.88.1")
                self.assertEqual(versions, {"react-android": "0.88.1", "hermes": "260318099.0.5",
                                            "agp": "9.2.1", "kotlin": "2.2.10"})
                self.assertIn("debugRuntimeClasspath - Runtime", graph)
                self.assertIn(tools, graph)
                with self.assertRaises(Failed):
                    android_versions(log, "0.88.2")
        with self.assertRaises(Failed):
            android_versions(runtime, "0.88.1")


class WorkflowTest(unittest.TestCase):
    def setUp(self):
        scratch = TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.checkpoint = self.root / "checkpoint.json"
        self.packages = {
            key: {"name": name, "version": version,
                  "url": f"https://registry.npmjs.org/{name}/-/{version}.tgz",
                  "integrity": "sha512-" + "A" * 86 + "=="}
            for key, name, version in (
                ("rn", "react-native", "0.88.1"),
                ("notifykit", "react-native-notify-kit", "10.10.2"),
                ("template", "@react-native-community/template", "0.88.1"),
            )
        }
        self.inputs = {"family": "bare", "tooling": "3" * 64, "packages": self.packages}

    def decision(self, *, force=False, latest=True):
        return checkpoint_decision(self.inputs, self.checkpoint, force=force, latest=latest)[0]

    def test_resolver_emits_exact_inputs_and_screens_when_forced(self):
        write_json(self.checkpoint, self.inputs)
        self.assertEqual(self.decision(), "SKIPPED")
        args = SimpleNamespace(family="bare", rn="latest", notifykit="latest", expo="", template="",
                               force=True, output=self.root / "inputs.json")
        job_output = self.root / "github-output"
        registry = {entry["name"]: entry for entry in self.packages.values()}
        with (patch("screen.CHECKPOINT", self.checkpoint), patch("screen.tooling_fingerprint", return_value="3" * 64),
              patch("screen.metadata", side_effect=lambda name, version: registry[name]) as lookup,
              patch.dict(os.environ, {"GITHUB_OUTPUT": str(job_output), "GITHUB_STEP_SUMMARY": ""}),
              redirect_stdout(io.StringIO())):
            resolve(args)
            self.assertEqual(read_inputs(args.output), self.inputs)
        outputs = dict(line.split("=", 1) for line in job_output.read_text().splitlines())
        self.assertEqual(outputs["decision"], "SCREEN")
        self.assertEqual(json.loads(outputs["resolved"]), self.inputs)
        self.assertEqual([call.args for call in lookup.call_args_list],
                         [("react-native", "latest"), ("react-native-notify-kit", "latest"),
                          ("@react-native-community/template", "0.88.1")])

    def test_changed_versions_integrity_template_or_tooling_trigger_builds(self):
        for package, field, value in (
            ("rn", "version", "0.88.2"),
            ("notifykit", "version", "10.10.3"),
            ("notifykit", "integrity", "sha512-" + "B" * 86 + "=="),
            ("template", "integrity", "sha512-" + "B" * 86 + "=="),
            (None, "tooling", "4" * 64),
        ):
            with self.subTest(package=package, field=field):
                previous = copy.deepcopy(self.inputs)
                target = previous["packages"][package] if package else previous
                target[field] = value
                write_json(self.checkpoint, previous)
                self.assertEqual(self.decision(), "SCREEN")

    def test_missing_unapproved_or_malformed_checkpoint_triggers_builds(self):
        self.assertEqual(self.decision(), "SCREEN")
        self.checkpoint.write_text("null\n")
        self.assertEqual(self.decision(), "SCREEN")
        self.checkpoint.write_text("{bad json")
        self.assertEqual(self.decision(), "SCREEN")

    def test_manual_force_and_pinned_bypass_matching_checkpoint(self):
        write_json(self.checkpoint, self.inputs)
        self.assertEqual(self.decision(force=True), "SCREEN")
        self.assertEqual(self.decision(latest=False), "SCREEN")

    def test_registry_malformed_metadata_blocks_resolution(self):
        for data in (b"{", b"[]", b'{"name":"react-native","version":"0.88.1","dist":[]}'):
            with self.subTest(data=data), patch("screen.fetch", return_value=data), self.assertRaises(Blocked):
                metadata("react-native", "latest")

    def test_report_uses_independent_github_job_results(self):
        cases = (
            (("SKIPPED", "success", "skipped", "skipped"), ("SKIPPED", "SKIPPED"), 0),
            (("SCREEN", "success", "success", "success"), ("BUILD_VERIFIED", "BUILD_VERIFIED"), 0),
            (("SCREEN", "success", "failure", "success"), ("BUILD_FAILED", "BUILD_VERIFIED"), 1),
            (("SCREEN", "success", "success", "failure"), ("BUILD_VERIFIED", "BUILD_FAILED"), 1),
            (("SCREEN", "success", "success", "cancelled"), ("BUILD_VERIFIED", "BLOCKED"), 1),
            (("SCREEN", "success", "skipped", "failure"), ("BLOCKED", "BUILD_FAILED"), 1),
            (("SCREEN", "failure", "skipped", "skipped"), ("BLOCKED", "BLOCKED"), 1),
            (("", "success", "skipped", "skipped"), ("BLOCKED", "BLOCKED"), 1),
            (("SKIPPED", "success", "failure", "skipped"), ("BLOCKED", "BLOCKED"), 1),
        )
        for results, statuses, code in cases:
            with self.subTest(results=results), patch("screen.publish_summary") as summary:
                self.assertEqual(report(*results), code)
                rows = summary.call_args.args[0].splitlines()[-2:]
                self.assertEqual([row.split("|")[3].strip() for row in rows], list(statuses))

    def test_failed_or_blocked_final_gate_fails_the_lane(self):
        path = self.root / "inputs.json"
        write_json(path, self.inputs)
        for error, status in ((Failed("Missing binary symbol"), "FAIL"),
                              (Blocked("SDK unavailable"), "BLOCKED"),
                              (ValueError("Invalid binary data"), "BLOCKED")):
            with self.subTest(status=status, error=error), redirect_stderr(io.StringIO()), redirect_stdout(io.StringIO()):
                scratch = self.root / type(error).__name__
                args = SimpleNamespace(work=scratch / "work", diagnostics=scratch / "diag",
                                       platform="android", inputs=path)
                def reject_binary():
                    raise error

                def screen_binary(run, inputs):
                    run.gate("native_build", lambda: None)
                    run.gate("binary", reject_binary)

                with (patch("screen.tooling_fingerprint", return_value="3" * 64),
                      patch("screen.screen_lane", side_effect=screen_binary)):
                    self.assertEqual(lane(args), 1)
                result = json.loads((args.diagnostics / "android.json").read_text())
                self.assertEqual(result["gates"]["binary"], status)
                self.assertIn("binary:", result["reason"])

    def test_malformed_ios_plist_fails_the_binary_gate_cleanly(self):
        run = Run(self.root / "work", self.root / "diag", "ios")
        product = run.work / "Build/Products/Debug-iphonesimulator/NotifyCompatibility.app"
        product.mkdir(parents=True)
        for data in (b"unrecognized plist format", b'<?xml version="1.0"?><plist><dict>'):
            with self.subTest(data=data):
                (product / "Info.plist").write_bytes(data)
                with redirect_stdout(io.StringIO()), self.assertRaisesRegex(Failed, "simulator Info.plist"):
                    run.gate("binary", lambda: verify_simulator_app(run, run.work, []))
                self.assertEqual(run.data["gates"]["binary"], "FAIL")

    def test_command_exit_writes_diagnostic_and_fails_gate(self):
        run = Run(self.root / "work", self.root / "diag", "android")

        def command():
            run.checked("compile", [sys.executable, "-c", "print('compile error'); raise SystemExit(7)"],
                        error=Failed)

        with redirect_stdout(io.StringIO()), self.assertRaisesRegex(Failed, "compile exited 7"):
            run.gate("native_build", command)
        self.assertEqual(run.data["gates"]["native_build"], "FAIL")
        self.assertEqual((run.diagnostics / "compile-failure.txt").read_text(), "compile error\n")

if __name__ == "__main__":
    unittest.main()
