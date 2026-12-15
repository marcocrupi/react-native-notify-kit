const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const assert = require('node:assert/strict');
const { pathToFileURL } = require('node:url');

const root = path.resolve(__dirname, '../../..');
const scratch = fs.mkdtempSync(path.join(os.tmpdir(), 'notifykit-release-filter-'));
// This helper runs in a child process. Isolate both fixture writes and the
// parser's git log from a caller's repository, index and Git configuration.
for (const key of Object.keys(process.env)) {
  if (key.startsWith('GIT_')) delete process.env[key];
}
process.env.GIT_CONFIG_GLOBAL = '/dev/null';
process.env.GIT_CONFIG_NOSYSTEM = '1';

function git(...args) {
  return execFileSync('git', args, {
    cwd: scratch,
    encoding: 'utf8',
  }).trim();
}
function write(name, content) {
  const file = path.join(scratch, name);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, content);
}

(async () => {
  try {
    // This disposable fixture is outside the product repository and has no remote.
    git('init', '-q', '-b', 'main');
    git('config', 'user.name', 'Release Test');
    git('config', 'user.email', 'release-test@example.invalid');
    git('config', 'commit.gpgsign', 'false');
    const generator = 'scripts/build-nse-podfile.cjs';
    const initial = [
      'android/.keep',
      'ios/.keep',
      'Package.swift',
      'build_ios_core.sh',
      'packages/react-native/.keep',
      'packages/cli/.keep',
      'scripts/prepack-cli.sh',
      'scripts/cli-artifacts.cjs',
      generator,
      'README.md',
    ];
    for (const name of initial) write(name, 'baseline');
    git('add', '--', ...initial);
    git('commit', '-q', '-m', 'chore: fixture baseline');
    const baseline = git('rev-parse', 'HEAD');
    git('rm', '-q', 'android/.keep');
    git('commit', '-q', '-m', 'fix: remove historical Android file');
    const generatorCases = [
      ['fix: repair generator', 'patch'],
      ['feat: extend generator', 'minor'],
      ['test: check generator', null],
      ['fix: revise generator\n\nBREAKING CHANGE: new Podfile contract', 'major'],
    ];
    for (const [name, message] of [
      ['README.md', 'docs: excluded'],
      ['scripts/test-ios-nse-pod-ownership.cjs', 'fix: unrelated tooling'],
      ['yarn.lock', 'feat: root lockfile'],
      ['build_ios_core.sh', 'fix: core staging'],
      ['packages/react-native/index.js', 'feat: product'],
      ['packages/cli/src/cli.ts', 'fix: CLI'],
      ['scripts/prepack-cli.sh', 'fix: prepack'],
      ['scripts/cli-artifacts.cjs', 'fix: staging'],
      // The Swift package manifest, its module maps and the core it builds are
      // resolved by SPM from release tags.
      ['Package.swift', 'fix: SPM manifest'],
      ['ios/NotifeeCoreSPM/module.modulemap', 'fix: SPM core module map'],
      ['packages/react-native/ios/RNNotifeeCoreSPM/module.modulemap', 'fix: SPM helper module map'],
      ['ios/NotifeeCore/NotifeeCore.m', 'fix: core'],
      ...generatorCases.map(([subject]) => [generator, subject]),
    ]) {
      write(name, message);
      git('add', '--', name);
      git('commit', '-q', '-m', message);
    }
    write(generator, 'mixed');
    write('README.md', 'mixed');
    git('add', '--', generator, 'README.md');
    git('commit', '-q', '-m', 'fix: mixed change');
    assert.equal(fs.existsSync(path.join(scratch, 'android')), false);
    const releaseDir = path.dirname(require.resolve('semantic-release'));
    const getCommits = (await import(pathToFileURL(path.join(releaseDir, 'lib/get-commits.js'))))
      .default;
    const config = JSON.parse(fs.readFileSync(path.join(root, '.releaserc'), 'utf8'));
    require(path.join(root, config.extends));
    const context = {
      cwd: scratch,
      env: {},
      lastRelease: { gitHead: baseline },
      nextRelease: { gitHead: 'HEAD', version: '2.0.0' },
      logger: { log() {} },
    };
    const commits = await getCommits(context);
    assert.deepEqual(
      commits.map(commit => commit.message),
      [
        'fix: mixed change',
        ...generatorCases.map(([message]) => message).reverse(),
        'fix: core',
        'fix: SPM helper module map',
        'fix: SPM core module map',
        'fix: SPM manifest',
        'fix: staging',
        'fix: prepack',
        'fix: CLI',
        'feat: product',
        'fix: core staging',
        'fix: remove historical Android file',
      ],
      'Actual release parser must retain product commits when historical paths do not exist',
    );

    // Eligibility is independent of the configured analyzer and notes preset.
    const options = name => config.plugins.find(plugin => plugin[0] === name)[1];
    const { analyzeCommits } = await import('@semantic-release/commit-analyzer');
    const { generateNotes } = await import('@semantic-release/release-notes-generator');
    for (const [message, bump] of generatorCases) {
      const commit = commits.find(item => item.message === message);
      const result = await analyzeCommits(options('@semantic-release/commit-analyzer'), {
        ...context,
        commits: [commit],
      });
      assert.equal(result, bump, message);
    }
    const notes = await generateNotes(options('@semantic-release/release-notes-generator'), {
      ...context,
      commits,
      options: { repositoryUrl: 'https://github.com/example/fixture.git' },
    });
    assert.match(notes, /repair generator/);
    assert.match(notes, /extend generator/);
    assert.match(notes, /new Podfile contract/);
    assert.doesNotMatch(notes, /check generator|unrelated tooling|root lockfile/);
  } finally {
    fs.rmSync(scratch, { recursive: true, force: true });
  }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
