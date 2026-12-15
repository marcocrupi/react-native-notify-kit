import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';
import xcode from '../lib/xcode';
import * as xcodePatcher from '../lib/patchXcodeProject';
import { initNse } from '../commands/initNse';

const FIXTURE_DIR = path.join(__dirname, 'fixtures', 'sample-rn-app');

function copyFixture(): { root: string; cleanup: () => void } {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'nse-integration-'));
  fs.cpSync(FIXTURE_DIR, tmp, { recursive: true });
  return { root: tmp, cleanup: () => fs.rmSync(tmp, { recursive: true, force: true }) };
}

// Mock process.exit to prevent Jest from actually exiting
const mockExit = jest.spyOn(process, 'exit').mockImplementation((() => {
  // no-op — prevent real exit
}) as never);

afterEach(() => {
  mockExit.mockClear();
});

describe('initNse integration', () => {
  let ctx: ReturnType<typeof copyFixture>;

  beforeEach(() => {
    ctx = copyFixture();
  });

  afterEach(() => {
    ctx.cleanup();
  });

  it('resolves the core relative to the real iOS project through a directory alias', async () => {
    const installed = path.join(ctx.root, 'node_modules', 'react-native-notify-kit');
    fs.mkdirSync(installed, { recursive: true });
    fs.writeFileSync(path.join(installed, 'package.json'), '{}');
    const alias = path.join(ctx.root, 'linked-project');
    fs.symlinkSync(ctx.root, alias, 'dir');
    await initNse({ iosPath: path.join(alias, 'ios') });
    const podfile = fs.readFileSync(path.join(ctx.root, 'ios', 'Podfile'), 'utf8');
    expect(podfile).toContain(
      "pod 'RNNotifeeCore', :path => '../node_modules/react-native-notify-kit'",
    );
    expect(mockExit).not.toHaveBeenCalled();
  });

  it('creates all expected files in a fresh project', async () => {
    await initNse({
      iosPath: path.join(ctx.root, 'ios'),
      targetName: 'NotifyKitNSE',
      bundleSuffix: '.NotifyKitNSE',
      force: false,
      dryRun: false,
    });

    expect(
      fs.existsSync(path.join(ctx.root, 'ios', 'NotifyKitNSE', 'NotificationService.swift')),
    ).toBe(true);
    expect(fs.existsSync(path.join(ctx.root, 'ios', 'NotifyKitNSE', 'Info.plist'))).toBe(true);
    expect(
      fs.existsSync(path.join(ctx.root, 'ios', 'NotifyKitNSE', 'NotifyKitNSE.entitlements')),
    ).toBe(true);

    // Podfile patched
    const podfile = fs.readFileSync(path.join(ctx.root, 'ios', 'Podfile'), 'utf-8');
    expect(podfile).toContain("target 'NotifyKitNSE'");
    expect(podfile).toContain('NotifyKitNSE: avoid an Xcode build cycle');
    expect(podfile).toContain(
      "rnfb_info_plist_input_path = '$(BUILT_PRODUCTS_DIR)/$(INFOPLIST_PATH)'",
    );
    expect(podfile).toContain('script_phase[:input_files].delete(rnfb_info_plist_input_path)');

    // No backup files left
    expect(fs.existsSync(path.join(ctx.root, 'ios', 'Podfile.bak'))).toBe(false);
  });

  it('dry-run writes nothing', async () => {
    const podfileBefore = fs.readFileSync(path.join(ctx.root, 'ios', 'Podfile'), 'utf-8');

    await initNse({
      iosPath: path.join(ctx.root, 'ios'),
      targetName: 'NotifyKitNSE',
      bundleSuffix: '.NotifyKitNSE',
      force: false,
      dryRun: true,
    });

    expect(fs.existsSync(path.join(ctx.root, 'ios', 'NotifyKitNSE'))).toBe(false);
    const podfileAfter = fs.readFileSync(path.join(ctx.root, 'ios', 'Podfile'), 'utf-8');
    expect(podfileAfter).toBe(podfileBefore);
  });

  it('--force overwrites existing NSE', async () => {
    // First run
    await initNse({
      iosPath: path.join(ctx.root, 'ios'),
      targetName: 'NotifyKitNSE',
      bundleSuffix: '.NotifyKitNSE',
      force: false,
      dryRun: false,
    });

    // Second run with --force
    await initNse({
      iosPath: path.join(ctx.root, 'ios'),
      targetName: 'NotifyKitNSE',
      bundleSuffix: '.NotifyKitNSE',
      force: true,
      dryRun: false,
    });

    expect(
      fs.existsSync(path.join(ctx.root, 'ios', 'NotifyKitNSE', 'NotificationService.swift')),
    ).toBe(true);
  });

  it('refuses without --force when target directory exists (C2/F3)', async () => {
    fs.mkdirSync(path.join(ctx.root, 'ios', 'NotifyKitNSE'));

    await initNse({
      iosPath: path.join(ctx.root, 'ios'),
      targetName: 'NotifyKitNSE',
      bundleSuffix: '.NotifyKitNSE',
      force: false,
      dryRun: false,
    });

    expect(mockExit).toHaveBeenCalledWith(1);
  });

  it('C2: refuses when pbxproj has target but dir does not exist', async () => {
    // Manually add target to pbxproj
    const pbxprojPath = path.join(ctx.root, 'ios', 'MyApp.xcodeproj', 'project.pbxproj');
    const proj = xcode.project(pbxprojPath);
    proj.parseSync();
    proj.addTarget('NotifyKitNSE', 'app_extension', 'NotifyKitNSE');
    fs.writeFileSync(pbxprojPath, proj.writeSync());

    // Dir does NOT exist — but pbxproj has the target
    expect(fs.existsSync(path.join(ctx.root, 'ios', 'NotifyKitNSE'))).toBe(false);

    await initNse({
      iosPath: path.join(ctx.root, 'ios'),
      targetName: 'NotifyKitNSE',
      bundleSuffix: '.NotifyKitNSE',
      force: false,
      dryRun: false,
    });

    expect(mockExit).toHaveBeenCalledWith(1);
  });

  it('H2: dry-run output includes absolute path and bundle ID', async () => {
    const logs: string[] = [];
    const spy = jest.spyOn(console, 'log').mockImplementation((...args) => {
      logs.push(args.join(' '));
    });

    await initNse({
      iosPath: path.join(ctx.root, 'ios'),
      targetName: 'NotifyKitNSE',
      bundleSuffix: '.NotifyKitNSE',
      force: false,
      dryRun: true,
    });

    spy.mockRestore();
    const output = logs.join('\n');
    // Absolute path (starts with /)
    expect(output).toMatch(/iOS project:.*\//);
    // Bundle ID present
    expect(output).toContain('NSE bundle ID:');
    // Target name
    expect(output).toContain('NotifyKitNSE');
  });

  it('C2: rejects target name with special characters (injection prevention)', async () => {
    await initNse({
      iosPath: path.join(ctx.root, 'ios'),
      targetName: "Foo'; system('rm -rf /'); #",
      bundleSuffix: '.NotifyKitNSE',
      force: false,
      dryRun: false,
    });
    expect(mockExit).toHaveBeenCalledWith(1);
  });

  it('M2: rejects bundleSuffix with injection characters', async () => {
    await initNse({
      iosPath: path.join(ctx.root, 'ios'),
      targetName: 'NotifyKitNSE',
      bundleSuffix: '".evil"',
      force: false,
      dryRun: false,
    });
    expect(mockExit).toHaveBeenCalledWith(1);
  });

  it('M2: rejects bundleSuffix without leading dot', async () => {
    await initNse({
      iosPath: path.join(ctx.root, 'ios'),
      targetName: 'NotifyKitNSE',
      bundleSuffix: 'NoDot',
      force: false,
      dryRun: false,
    });
    expect(mockExit).toHaveBeenCalledWith(1);
  });
});

describe('issue95 CLI no partial writes', () => {
  for (const flag of [
    '$NotifeeExtension = false',
    'if ENV["NSE"]\n$NotifeeExtension = true\nend',
  ]) {
    for (const dryRun of [false, true]) {
      it(`preflights ${flag} before --force can overwrite custom NSE files; dryRun=${dryRun}`, async () => {
        const { root, cleanup } = copyFixture();
        try {
          const ios = path.join(root, 'ios');
          const target = path.join(ios, 'NotifyKitNSE');
          fs.mkdirSync(target);
          const sentinels = [
            'NotificationService.swift',
            'Info.plist',
            'NotifyKitNSE.entitlements',
          ];
          for (const file of sentinels)
            fs.writeFileSync(path.join(target, file), `CUSTOM ${file}\n`);
          const podfile = path.join(ios, 'Podfile');
          const beforePod = flag + '\n' + fs.readFileSync(podfile, 'utf8');
          fs.writeFileSync(podfile, beforePod);
          const pbx = path.join(ios, 'MyApp.xcodeproj/project.pbxproj');
          const beforePbx = fs.readFileSync(pbx, 'utf8');
          await initNse({
            iosPath: ios,
            targetName: 'NotifyKitNSE',
            bundleSuffix: '.NotifyKitNSE',
            force: true,
            dryRun,
          });
          expect(mockExit).toHaveBeenCalledWith(2);
          for (const file of sentinels)
            expect(fs.readFileSync(path.join(target, file), 'utf8')).toBe(`CUSTOM ${file}\n`);
          expect(fs.readFileSync(podfile, 'utf8')).toBe(beforePod);
          expect(fs.readFileSync(pbx, 'utf8')).toBe(beforePbx);
          expect(fs.readdirSync(ios).some(file => file.includes('.bak.'))).toBe(false);
        } finally {
          cleanup();
        }
      });
    }
  }
});

describe('CocoaPods preflight and rollback', () => {
  const options = { targetName: 'RichPush', bundleSuffix: '.media', force: false, dryRun: false };
  let ctx: ReturnType<typeof copyFixture>;
  let iosPath: string;
  beforeEach(() => {
    ctx = copyFixture();
    iosPath = path.join(ctx.root, 'ios');
  });
  afterEach(() => ctx.cleanup());

  function snapshot() {
    return fs
      .readdirSync(iosPath, { recursive: true, encoding: 'utf8' })
      .sort()
      .map(file => {
        const absolute = path.join(iosPath, file);
        return [file, fs.statSync(absolute).isFile() ? fs.readFileSync(absolute, 'hex') : 'dir'];
      });
  }

  it.each([
    [false, false],
    [true, false],
    [true, true],
  ])('refuses nested legacy targets before writes, force=%s dry=%s', async (force, dryRun) => {
    const dir = path.join(iosPath, 'RichPush');
    fs.mkdirSync(dir);
    for (const file of ['NotificationService.swift', 'Info.plist', 'RichPush.entitlements'])
      fs.writeFileSync(path.join(dir, file), 'personal');
    fs.writeFileSync(
      path.join(iosPath, 'Podfile'),
      `target 'NotifeeExample' do
  target "RichPush" do
    inherit! :search_paths
    pod 'RNNotifeeCore', :path => '../custom'
  end
end
`,
    );
    const before = snapshot();
    const log = jest.spyOn(console, 'error').mockImplementation(() => {});
    try {
      await initNse({ ...options, iosPath, force, dryRun });
      expect(mockExit).toHaveBeenCalledWith(2);
      expect(log.mock.calls.flat().join(' ')).toMatch(/manual/i);
      expect(log.mock.calls.flat().join(' ')).not.toContain('Use --force');
      expect(snapshot()).toEqual(before);
    } finally {
      log.mockRestore();
    }
  });

  it.each([
    'missing',
    'wrong host',
    'multiple hosts',
    'local expression',
    'no PBX app',
    'two PBX apps',
  ])('leaves the full project untouched with %s', async scenario => {
    const podfile = path.join(iosPath, 'Podfile');
    const original = fs.readFileSync(podfile, 'utf8');
    if (scenario === 'missing') fs.unlinkSync(podfile);
    if (scenario === 'wrong host')
      fs.writeFileSync(podfile, original.replace('NotifeeExample', 'Wrong'));
    if (scenario === 'multiple hosts') fs.appendFileSync(podfile, "target 'Second' do\nend\n");
    if (scenario === 'local expression')
      fs.writeFileSync(podfile, original.replace(':static', 'mode'));
    if (scenario.includes('PBX')) {
      const pbx = path.join(iosPath, 'MyApp.xcodeproj/project.pbxproj');
      const proj = xcode.project(pbx);
      proj.parseSync();
      if (scenario === 'two PBX apps') proj.addTarget('Other', 'application', 'Other');
      else proj.getFirstTarget().firstTarget.productType = '"com.apple.product-type.app-extension"';
      fs.writeFileSync(pbx, proj.writeSync());
    }
    const before = snapshot();
    await initNse({ ...options, iosPath, force: true });
    expect(mockExit).toHaveBeenCalled();
    expect(snapshot()).toEqual(before);
  });

  it('refuses --force on an orphaned Xcode extension', async () => {
    const pbx = path.join(iosPath, 'MyApp.xcodeproj/project.pbxproj');
    const project = xcode.project(pbx);
    project.parseSync();
    project.addTarget('RichPush', 'app_extension', 'RichPush');
    project.getFirstTarget().firstTarget.dependencies = [];
    fs.writeFileSync(pbx, project.writeSync());
    const before = snapshot();
    await initNse({ ...options, iosPath, force: true });
    expect(mockExit).toHaveBeenCalledWith(2);
    expect(snapshot()).toEqual(before);
  });

  it.each([
    'product collision',
    'secondary app',
    'missing dependencies',
    'wrong copy phase',
    'ambiguous copy',
  ])('refuses a project with %s before touching consumer files', async scenario => {
    const pbx = path.join(iosPath, 'MyApp.xcodeproj/project.pbxproj');
    const project = xcode.project(pbx);
    project.parseSync();
    const host = project.getFirstTarget().firstTarget;
    if (scenario === 'missing dependencies') delete host.dependencies;
    if (scenario === 'ambiguous copy') {
      project.addBuildPhase(
        [],
        'PBXCopyFilesBuildPhase',
        'Copy Files',
        project.getFirstTarget().uuid,
        'app_extension',
      );
    }
    if (scenario === 'secondary app') {
      const clip = project.addTarget('Clip', 'application', 'Clip')!;
      clip.pbxNativeTarget!.productType =
        '"com.apple.product-type.application.on-demand-install-capable"';
    }
    if (scenario === 'wrong copy phase') {
      xcodePatcher.patchXcodeProjectForNotifyKitNse(project, {
        targetName: options.targetName,
        bundleIdentifier: 'org.example.media',
      });
      const copy = (project as any).hash.project.objects.PBXCopyFilesBuildPhase;
      const phase = Object.keys(copy).find(key => !key.endsWith('_comment'))!;
      copy[phase].dstSubfolderSpec = 10;
    }
    if (scenario === 'product collision') {
      const configs = Object.values(project.pbxXCBuildConfigurationSection()) as Array<{
        buildSettings?: Record<string, string>;
      }>;
      const settings = configs.find(
        c => c.buildSettings?.PRODUCT_NAME === 'NotifeeExample',
      )!.buildSettings!;
      settings.PRODUCT_NAME = '"RichPush"';
      settings.IPHONEOS_DEPLOYMENT_TARGET = '17.0';
    }
    fs.writeFileSync(pbx, project.writeSync());
    const before = snapshot();
    await initNse({ ...options, iosPath, force: true });
    expect(mockExit).toHaveBeenCalled();
    expect(snapshot()).toEqual(before);
  });

  it.each([false, true])(
    'rolls back a PBX failure after the Podfile write, force=%s',
    async force => {
      if (force) {
        const dir = path.join(iosPath, 'RichPush');
        fs.mkdirSync(dir);
        fs.writeFileSync(path.join(dir, 'NotificationService.swift'), 'personal');
        fs.writeFileSync(path.join(dir, 'Info.plist'), 'custom');
        fs.writeFileSync(path.join(dir, 'Other'), 'keep');
      }
      const before = snapshot();
      const patch = jest.spyOn(xcodePatcher, 'patchXcodeProject').mockImplementationOnce(() => {
        expect(fs.readFileSync(path.join(iosPath, 'Podfile'), 'utf8')).toContain(
          "target 'RichPush'",
        );
        throw new Error('injected PBX failure');
      });
      try {
        await initNse({ ...options, iosPath, force });
        expect(patch).toHaveBeenCalled();
        expect(mockExit).toHaveBeenCalledWith(2);
        expect(snapshot()).toEqual(before);
      } finally {
        patch.mockRestore();
      }
    },
  );
});
