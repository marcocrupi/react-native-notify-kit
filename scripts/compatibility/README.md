# Published package compatibility screening

The [Environment Support matrix](../../docs/react-native/environment-support.mdx) and its [evidence record](../../docs/react-native/compatibility-evidence.mdx) document the historical 10.10.2 results.

## GitHub Actions

[Published package compatibility](../../.github/workflows/compatibility.yml) checks the stable npm `latest` tags for React Native and NotifyKit every Monday at 05:23 UTC. It resolves the official bare template for the same RN patch. It compares exact package versions, npm SHA-512 integrity values, tarball URLs, and a fingerprint of the workflow, build scripts and probe with [checkpoint.json](checkpoint.json).

- An exact match reports **SKIPPED** for both platforms. A changed input, missing or unreadable checkpoint, or **Force** requests builds. The initial checkpoint is `null`, so screening runs before maintainers approve a checkpoint.
- Use manual dispatch for latest stable or an exact bare RN version. Expo dispatch takes exact versions of Expo, RN, and the official blank TypeScript template. The selected RN must agree with the blank template, Expo's bundled RN and its embedded native template. Pinned and Expo runs always build. Prerelease versions are rejected.
- Android and iOS independently install isolated consumers using the same exact npm inputs passed by the resolve job. Each lane creates and checks its own npm locks, uses `npm ci`, and compares the NotifyKit TypeScript probe against an equivalent pristine install. Each lane checks autolinking and Codegen, performs a clean Expo prebuild when applicable, compiles Debug, and checks NotifyKit linkage in the APK or simulator app.
- A successful platform job reports **BUILD_VERIFIED**. A failed platform job reports **BUILD_FAILED** and its step log shows the failing gate or setup action. Unavailable results report **BLOCKED**. Either platform can complete independently. Uploaded diagnostics are optional. Use **Re-run all jobs** for a fresh evaluation of both platforms, or dispatch with **Force** to bypass the checkpoint. GitHub retains outputs from jobs outside a partial rerun. [GitHub rerun behavior](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/re-run-workflows-and-jobs)

### Approving the checkpoint

Review the Android and iOS results from a successful bare run with both package selectors set to `latest`. Copy the JSON from the **Resolve npm inputs** job summary into `checkpoint.json` in a maintainer-reviewed change. The workflow has read-only repository permissions. Native runner image updates under the same label are picked up when screening next runs.

### First hosted validation

Hosted CI is **NOT_RUN**. The iOS lane needs a runner with the `xcode-27` label and a compatible simulator SDK. Run **Force** for initial hosted validation. Use the job summary and any uploaded diagnostics to inspect the gates and binary linkage. The screening covers an arm64-v8a Debug APK and a generic Debug Simulator app. Runtime and Release qualification are outside this workflow.

| Input                          | Bare example         | Expo example |
| ------------------------------ | -------------------- | ------------ |
| Family                         | `bare`               | `expo`       |
| React Native                   | `0.88.1` or `latest` | `0.88.1`     |
| Expo                           | Leave empty          | `58.1.1`     |
| Expo blank TypeScript template | Leave empty          | `58.0.37`    |
| NotifyKit                      | `10.10.2`            | `10.10.2`    |

## Local screening

Use Python 3.12 or newer, the workflow's Node/npm, and the native build prerequisites for the selected lane. Android needs a compatible JDK, SDK, NDK and CMake. iOS needs Xcode with a simulator SDK, Ruby and Bundler.

```sh
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s scripts/compatibility -v

scratch=$(mktemp -d)
screen=scripts/compatibility/screen.py
export PYTHONDONTWRITEBYTECODE=1
python3 "$screen" resolve --family=bare --rn=0.88.1 --notifykit=10.10.2 \
  --output "$scratch/inputs.json"
python3 "$screen" lane android --inputs "$scratch/inputs.json" \
  --work "$scratch/android-work" --diagnostics "$scratch/android-diagnostics"
```

For Expo 58, add `--family=expo --rn=0.88.1 --expo=58.1.1 --template=58.0.37` to a new resolve command. Select `lane ios` with its own scratch paths for the iOS Simulator build. The work directory holds raw subprocess logs and the diagnostics directory holds gate details and lock evidence.
