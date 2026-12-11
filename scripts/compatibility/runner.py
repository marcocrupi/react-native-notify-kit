"""Run compatibility gates and keep local logs and sanitized diagnostics."""

import hashlib
import io
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import tarfile
import zipfile


HERE = Path(__file__).resolve().parent
KIT = "react-native-notify-kit"
CANDIDATE = "NotifyCompatibility"


class Blocked(Exception):
    """The available inputs or tooling cannot establish a gate result."""


class Failed(Exception):
    """A gate ran and its requirements were violated."""


def require(condition, message, error=Failed):
    if not condition:
        raise error(message)


def tar_bytes(archive, member):
    with tarfile.open(fileobj=io.BytesIO(archive), mode="r:gz") as tar:
        try:
            stream = tar.extractfile(member)
        except KeyError as error:
            raise Failed("Published archive is missing a required entry") from error
        require(stream is not None, "Published archive entry is not a regular file")
        with stream:
            return stream.read()


def read_json(path):
    return json.loads(path.read_text())


def json_bytes(value):
    return (json.dumps(value, indent=2, sort_keys=True) + "\n").encode()


def write_json(path, value):
    path.write_bytes(json_bytes(value))


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def clean_env(root):
    allowed = ("PATH", "HOME", "TMPDIR", "JAVA_HOME", "ANDROID_HOME", "ANDROID_SDK_ROOT",
               "DEVELOPER_DIR", "LANG", "LC_ALL", "GEM_HOME", "GEM_PATH", "RBENV_VERSION")
    env = {name: os.environ[name] for name in allowed if name in os.environ}
    env.update(CI="1", NO_COLOR="1", EXPO_NO_TELEMETRY="1", EXPO_OFFLINE="1",
               GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_SYSTEM=os.devnull, GIT_TERMINAL_PROMPT="0",
               npm_config_registry="https://registry.npmjs.org/", npm_config_engine_strict="true",
               npm_config_userconfig=str(root / "empty-user.npmrc"),
               npm_config_globalconfig=str(root / "empty-global.npmrc"))
    return env


def sanitized(text, root):
    text = re.sub(r"\x1b\[[0-?]*[ -/]*[@-~]", "", text)
    for path in (str(root), os.environ.get("GITHUB_WORKSPACE"), str(Path.home())):
        if path and path != "/":
            text = text.replace(path, "<local>")
    text = re.sub(r"https?://[^\s'\"]+", "<url>", text)
    text = re.sub(r"(?<![\w])/(?:Applications|Library|Users|Volumes|home|opt|private|run|tmp|usr|var)/[^\s'\"]+",
                  "<local>", text)
    text = re.sub(r"\b(?:gh[pousr]_|github_pat_|npm_)[A-Za-z0-9_]{20,}\b", "<redacted>", text)
    text = re.sub(r"(?i)\b(?:authorization|token|password|secret|api[_-]?key)\b[^\n]*",
                  "<redacted>", text)
    return "".join(char for char in text if char.isprintable() or char in "\n\t")


class Run:
    def __init__(self, work, diagnostics, name):
        self.work = work.resolve()
        self.work.mkdir(parents=True, exist_ok=False)
        self.diagnostics = diagnostics.resolve()
        self.diagnostics.mkdir(parents=True, exist_ok=False)
        self.name = name
        self.env = clean_env(self.work)
        self.raw = self.work / "logs"
        self.raw.mkdir()
        self.data = {"platform": name, "gates": {}}

    def gate(self, name, operation):
        print(f"Running {name}", flush=True)
        try:
            result = operation()
        except (Blocked, Failed) as error:
            self.data["gates"][name] = "BLOCKED" if isinstance(error, Blocked) else "FAIL"
            raise type(error)(f"{name}: {error}") from error
        except (OSError, ValueError, KeyError, TypeError, AttributeError,
                tarfile.TarError, zipfile.BadZipFile) as error:
            self.data["gates"][name] = "BLOCKED"
            raise Blocked(f"{name}: could not read or interpret input/output ({error})") from error
        self.data["gates"][name] = "PASS_UPSTREAM" if result == "PASS_UPSTREAM" else "PASS"
        return result

    def command(self, name, args, cwd=None, timeout=120):
        # npm package names may contain a slash when used in a diagnostic label.
        output = self.raw / (name.replace("/", "-") + ".log")
        try:
            with output.open("wb") as stream:
                proc = subprocess.Popen(args, cwd=cwd or self.work, env=self.env,
                                        stdout=stream, stderr=subprocess.STDOUT, start_new_session=True)
                try:
                    code = proc.wait(timeout)
                except subprocess.TimeoutExpired as error:
                    os.killpg(proc.pid, signal.SIGKILL)
                    proc.wait()
                    raise Blocked(f"{name} timed out") from error
        except FileNotFoundError as error:
            raise Blocked(f"Missing tool or working directory for {name}") from error
        return code, output

    def checked(self, name, args, cwd=None, timeout=120, error=Blocked):
        code, output = self.command(name, args, cwd, timeout)
        if code:
            tail = output.read_text(errors="replace").splitlines()[-24:]
            detail = sanitized("\n".join(line[:360] for line in tail), self.work)
            (self.diagnostics / f"{output.stem}-failure.txt").write_text(detail + "\n")
            raise error(f"{name} exited {code}")
        return output

    def record_text(self, name, path):
        data = sanitized(path.read_text(errors="replace"), self.work)
        (self.diagnostics / name).write_text(data)
