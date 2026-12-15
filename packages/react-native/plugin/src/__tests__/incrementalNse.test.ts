/** @jest-environment node */
import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';
import xcode from 'xcode';

import { writeNotifyKitIosNseFiles } from '../ios/withNotifyKitIosNseFiles';
import { patchPodfileForNotifyKitNse } from '../shared/nse/patchPodfile';
import { patchXcodeProjectForNotifyKitNse } from '../shared/nse/patchXcodeProject';

const host = "target 'NotifeeExample' do\n  use_react_native!\nend\n";
const core = "  pod 'RNNotifeeCore', :path => '../node_modules/react-native-notify-kit'\n";
const extension = `target 'Service' do\n${core}end\n`;
const patch = (text: string) =>
  patchPodfileForNotifyKitNse(text, { targetName: 'Service', placement: 'topLevel' });
const options = {
  targetName: 'Service',
  parentTargetName: 'NotifeeExample',
  bundleIdentifier: 'com.fixture.service',
};
function project() {
  const proj = xcode.project(
    path.resolve(
      __dirname,
      '../../../../cli/src/__tests__/fixtures/sample-rn-app/ios/MyApp.xcodeproj/project.pbxproj',
    ),
  );
  proj.parseSync();
  return proj;
}

describe('incremental Expo prebuild', () => {
  it.each([
    host.replace('end', extension.replace(core, '  inherit! :search_paths\n' + core) + 'end'),
    host + extension + extension,
    host + 'if enabled\n' + extension + 'end\n',
    host + extension.replace("'Service'", "'PreviousService'"),
    host + extension.replace("target 'Service'", "target('Service')"),
    host + extension.replace(':path', ":configurations => ['Debug'], :path"),
    host + extension.replace(core, core + core),
    host + extension.replace(core, core + '  use_react_native!\n'),
    host + extension.replace(core, core + "  pod 'RNNotifee'\n"),
    host + extension.replace(core, '  inherit! :complete\n' + core),
    host + extension.replace(core, core + '  use_frameworks! if enabled\n'),
    host + 'post_install { |installer| custom(installer) }\n',
    host + "target 'Service' do\nend\n",
    host.replace('NotifeeExample', 'Service'),
    host + extension.replace(core, core + "  pod 'Firebase/Messaging'\n"),
  ])('refuses ambiguous or inherited ownership before rewriting %#', input => {
    expect(() => patch(input)).toThrow(/manual/i);
  });

  it.each([
    'use_frameworks! false',
    'use_frameworks!(:linkage => :static)',
    "if ENV['USE_FRAMEWORKS']\n    use_frameworks! :linkage => ENV['USE_FRAMEWORKS'].to_sym\n  end",
    'use_frameworks! :linkage =>\n    :static',
    'use_frameworks! :linkage => :static if custom_flag',
  ])('refuses unrecognized host framework directives before changing the NSE %#', directive => {
    const existing = extension.replace(core, '  use_frameworks! :linkage => :static\n' + core);
    for (const input of [directive + '\n' + host, host.replace('use_react_native!', directive)]) {
      expect(() => patch(input + existing)).toThrow(/linkage.*manual/i);
    }
  });

  it.each([
    'ReactCodegen',
    'ReactCommon/turbomodule/core',
    'ReactNativeDependencies',
    'ReactAppDependencyProvider',
    'RCTRequired',
    'NotifeeCore',
    'RNNotifeeCore/NotifeeCore',
  ])('refuses a second owner or direct RN pod %s in the extension', name => {
    const input = host + extension.replace(core, core + "  pod '" + name + "'\n");
    expect(() => patch(input)).toThrow(/dependencies.*manual/i);
  });

  it.each([
    '=begin\n  use_frameworks! :linkage => :dynamic\n=end\n',
    'example = <<~TEXT\n  use_frameworks! :linkage => :static\nTEXT\n',
  ])('does not use a linkage example from a comment or heredoc %#', prefix => {
    expect(() => patch(prefix + host + extension)).toThrow(/linkage.*manual/i);
  });

  it.each(['FirebaseMessaging', 'RNFBMessaging', 'RNNotifee', 'React-Core'])(
    'checks the actual argument of the second pod on one line for %s',
    name => {
      const extra = "  pod 'PromisesObjC'; pod '" + name + "'\n";
      expect(() => patch(host + extension.replace(core, extra + core))).toThrow(
        /dependencies.*manual/i,
      );
    },
  );

  it.each(["'Fire' + 'baseMessaging'", "'Fire' 'baseMessaging'"])(
    'does not treat a computed pod as a literal %s',
    expr => {
      expect(() => patch(host + extension.replace(core, '  pod ' + expr + '\n' + core))).toThrow(
        /dependencies.*manual/i,
      );
    },
  );

  it('preserves multiple extra literal pods with options on the same line', () => {
    const extra = "  pod 'PromisesObjC'; pod 'nanopb', '~> 3.0'\n";
    expect(patch(host + extension.replace(core, extra + core)).contents).toContain(extra + core);
  });

  it('refuses to repoint a consumer-owned core fork', () => {
    const fork = extension.replace('../node_modules/react-native-notify-kit', '../UserPod');
    expect(() => patch(host + fork)).toThrow(/manual/i);
  });

  it('refuses an ambiguous case-insensitive target collision', () => {
    const proj = project();
    const before = proj.writeSync();
    expect(() =>
      patchXcodeProjectForNotifyKitNse(proj, { ...options, targetName: 'notifeeexample' }),
    ).toThrow(/host/i);
    expect(proj.writeSync()).toBe(before);
  });

  it('leaves every configuration untouched if one bundle identifier conflicts', () => {
    const proj = project();
    patchXcodeProjectForNotifyKitNse(proj, options);
    const configs = Object.values(proj.pbxXCBuildConfigurationSection()) as Array<{
      buildSettings?: Record<string, string>;
    }>;
    const matches = configs.filter(c => c.buildSettings?.PRODUCT_NAME === '"Service"');
    matches[1].buildSettings!.PRODUCT_BUNDLE_IDENTIFIER = '"com.owner.service"';
    const before = proj.writeSync();
    expect(() =>
      patchXcodeProjectForNotifyKitNse(proj, { ...options, marketingVersion: '2.0.0' }),
    ).toThrow(/bundle identifier/);
    expect(proj.writeSync()).toBe(before);
  });

  it('does not add CocoaPods ownership to an existing SwiftPM extension', () => {
    const proj = project();
    const { targetUuid } = patchXcodeProjectForNotifyKitNse(proj, options);
    const nse = proj.pbxNativeTargetSection()[targetUuid!] as Record<string, unknown>;
    nse.packageProductDependencies = [{ value: 'package', comment: 'RNNotifeeCore' }];
    expect(() => patchXcodeProjectForNotifyKitNse(proj, options)).toThrow(/SwiftPM/);
  });

  it('rolls back earlier files on a real exclusive-create failure', () => {
    const ios = fs.mkdtempSync(path.join(os.tmpdir(), 'incremental-nse-'));
    try {
      const dir = path.join(ios, 'Service');
      fs.mkdirSync(dir);
      fs.symlinkSync('missing', path.join(dir, 'Service.entitlements'));
      expect(() => writeNotifyKitIosNseFiles(ios, 'Service')).toThrow();
      expect(fs.readdirSync(dir)).toEqual(['Service.entitlements']);
    } finally {
      fs.rmSync(ios, { force: true, recursive: true });
    }
  });

  it('matches the phone-only Expo host family on the first prebuild', () => {
    const proj = project();
    const settings = (
      Object.values(proj.pbxXCBuildConfigurationSection()) as Array<{
        buildSettings?: Record<string, string>;
      }>
    ).flatMap(c => (c.buildSettings ? [c.buildSettings] : []));
    for (const config of settings) config.TARGETED_DEVICE_FAMILY = '"1"';
    patchXcodeProjectForNotifyKitNse(proj, options);
    const configs = Object.values(proj.pbxXCBuildConfigurationSection()) as Array<{
      buildSettings?: Record<string, string>;
    }>;
    expect(
      configs
        .filter(c => c.buildSettings?.PRODUCT_NAME === '"Service"')
        .map(c => c.buildSettings?.TARGETED_DEVICE_FAMILY),
    ).toEqual(['"1"', '"1"']);
  });

  it('keeps additional pods, hook body and existing comments unchanged', () => {
    const extra = "  pod 'CustomAnalytics' # owner\n";
    const hook = 'post_install do |ctx|\n  custom(ctx)\nend\n';
    const initial = host + extension.replace(core, extra + core) + hook;
    const { contents } = patch(initial);
    expect(contents).toContain(extra + core);
    expect(contents).toContain('post_install do |ctx|\n  custom(ctx)');
    expect(patch(contents)).toEqual({ contents, didChange: false });
  });

  it('rejects a late conflict before adding a service or refreshing versions', () => {
    const ios = fs.mkdtempSync(path.join(os.tmpdir(), 'incremental-nse-'));
    try {
      writeNotifyKitIosNseFiles(ios, 'Service');
      const dir = path.join(ios, 'Service');
      const info = path.join(dir, 'Info.plist');
      const before = fs.readFileSync(info);
      const swift = path.join(dir, 'NotificationService.swift');
      fs.unlinkSync(swift);
      fs.writeFileSync(path.join(dir, 'Service.entitlements'), 'custom');
      expect(() =>
        writeNotifyKitIosNseFiles(ios, 'Service', {
          marketingVersion: '2',
          currentProjectVersion: '2',
        }),
      ).toThrow(/Refusing/);
      expect(fs.existsSync(swift)).toBe(false);
      expect(fs.readFileSync(info)).toEqual(before);
    } finally {
      fs.rmSync(ios, { force: true, recursive: true });
    }
  });

  it('never adopts the host as an extension', () => {
    const proj = project();
    const before = proj.writeSync();
    expect(() =>
      patchXcodeProjectForNotifyKitNse(proj, { ...options, targetName: 'NotifeeExample' }),
    ).toThrow(/host/i);
    expect(proj.writeSync()).toEqual(before);
  });

  it('preserves custom NSE settings on version refresh', () => {
    const proj = project();
    patchXcodeProjectForNotifyKitNse(proj, options);
    const configs = Object.values(proj.pbxXCBuildConfigurationSection()) as Array<{
      buildSettings?: Record<string, string>;
    }>;
    const settings = configs.find(
      c => c.buildSettings?.PRODUCT_NAME === '"Service"',
    )!.buildSettings!;
    settings.SWIFT_VERSION = '6.0';
    settings.IPHONEOS_DEPLOYMENT_TARGET = '17.0';
    settings.CODE_SIGN_ENTITLEMENTS = '"Service/Group.entitlements"';
    patchXcodeProjectForNotifyKitNse(proj, { ...options, marketingVersion: '2.0.0' });
    expect(settings).toMatchObject({
      SWIFT_VERSION: '6.0',
      IPHONEOS_DEPLOYMENT_TARGET: '17.0',
      CODE_SIGN_ENTITLEMENTS: '"Service/Group.entitlements"',
      MARKETING_VERSION: '2.0.0',
    });
  });

  it('adds just one dependency alongside an existing extension', () => {
    const proj = project();
    const widget = patchXcodeProjectForNotifyKitNse(proj, {
      ...options,
      targetName: 'Widget',
      bundleIdentifier: 'com.fixture.widget',
    });
    const { hostTargetUuid, targetUuid } = patchXcodeProjectForNotifyKitNse(proj, options);
    const objects = proj.hash.project.objects;
    const hostTarget = objects.PBXNativeTarget[hostTargetUuid!];
    expect(
      hostTarget.dependencies.map(
        (ref: { value: string }) => objects.PBXTargetDependency[ref.value].target,
      ),
    ).toEqual([widget.targetUuid, targetUuid]);
    const before = proj.writeSync();
    expect(patchXcodeProjectForNotifyKitNse(proj, options).didChange).toBe(false);
    expect(proj.writeSync()).toBe(before);
  });

  it.each(['frameworks', 'app_extension'])(
    'keeps an existing Copy Files phase for %s untouched',
    destination => {
      const proj = project();
      const hostId = proj.getFirstTarget().uuid;
      const existing = proj.addBuildPhase(
        [],
        'PBXCopyFilesBuildPhase',
        'Copy Files',
        hostId,
        destination,
      );
      const objects = proj.hash.project.objects;
      const phase = objects.PBXCopyFilesBuildPhase[existing.uuid];
      const before = JSON.stringify(phase);
      const { productUuid } = patchXcodeProjectForNotifyKitNse(proj, options);
      expect(JSON.stringify(phase)).toBe(before);
      const phases = objects.PBXNativeTarget[hostId].buildPhases
        .map(({ value }: { value: string }) => objects.PBXCopyFilesBuildPhase[value])
        .filter(Boolean);
      expect(phases).toHaveLength(2);
      expect(String(phases[1].dstSubfolderSpec)).toBe('13');
      expect(phases[1].files).toHaveLength(1);
      expect(objects.PBXBuildFile[phases[1].files[0].value].fileRef).toBe(productUuid);
      const first = proj.writeSync();
      expect(patchXcodeProjectForNotifyKitNse(proj, options).didChange).toBe(false);
      expect(proj.writeSync()).toBe(first);
    },
  );

  it('rejects an additional copy of the same product outside PlugIns', () => {
    const proj = project();
    const { hostTargetUuid } = patchXcodeProjectForNotifyKitNse(proj, options);
    const objects = proj.hash.project.objects;
    const extra = proj.addBuildPhase(
      [],
      'PBXCopyFilesBuildPhase',
      'Other',
      hostTargetUuid,
      'frameworks',
    );
    const original = objects.PBXNativeTarget[hostTargetUuid!].buildPhases
      .map(({ value }: { value: string }) => objects.PBXCopyFilesBuildPhase[value])
      .find((phase?: { files: unknown[] }) => phase?.files.length);
    objects.PBXCopyFilesBuildPhase[extra.uuid].files.push(original.files[0]);
    const before = proj.writeSync();
    expect(() => patchXcodeProjectForNotifyKitNse(proj, options)).toThrow(/embed/i);
    expect(proj.writeSync()).toBe(before);
  });

  it('leaves unrelated file references with the same product name alone', () => {
    const proj = project();
    const ref = {
      isa: 'PBXFileReference',
      name: '"Service.appex"',
      path: '"Archive/Service.appex"',
      lastKnownFileType: 'wrapper.app-extension',
    };
    proj.hash.project.objects.PBXFileReference.ARCHIVED = ref;
    patchXcodeProjectForNotifyKitNse(proj, options);
    expect(ref.lastKnownFileType).toBe('wrapper.app-extension');
  });

  it('refuses before node-xcode can embed into the wrong first target', () => {
    const proj = project();
    patchXcodeProjectForNotifyKitNse(proj, {
      ...options,
      targetName: 'Widget',
      bundleIdentifier: 'com.fixture.widget',
    });
    proj.getFirstProject().firstProject.targets.reverse();
    const before = proj.writeSync();
    expect(() => patchXcodeProjectForNotifyKitNse(proj, options)).toThrow(/host/i);
    expect(proj.writeSync()).toBe(before);
  });

  it('refuses a second extension with an existing bundle identifier', () => {
    const proj = project();
    patchXcodeProjectForNotifyKitNse(proj, { ...options, targetName: 'OldName' });
    const before = proj.writeSync();
    expect(() => patchXcodeProjectForNotifyKitNse(proj, options)).toThrow(/bundle identifier/);
    expect(proj.writeSync()).toBe(before);
  });

  it('refuses to refresh a symlink without creating missing siblings', () => {
    const ios = fs.mkdtempSync(path.join(os.tmpdir(), 'incremental-nse-'));
    try {
      writeNotifyKitIosNseFiles(ios, 'Service');
      const dir = path.join(ios, 'Service');
      const info = path.join(dir, 'Info.plist');
      const swift = path.join(dir, 'NotificationService.swift');
      const before = fs.readFileSync(info);
      fs.renameSync(info, path.join(dir, 'Shared.plist'));
      fs.symlinkSync('Shared.plist', info);
      fs.unlinkSync(swift);
      expect(() =>
        writeNotifyKitIosNseFiles(ios, 'Service', {
          marketingVersion: '2',
          currentProjectVersion: '2',
        }),
      ).toThrow(/link/i);
      expect(fs.existsSync(swift)).toBe(false);
      expect(fs.readlinkSync(info)).toBe('Shared.plist');
      expect(fs.readFileSync(info)).toEqual(before);
    } finally {
      fs.rmSync(ios, { force: true, recursive: true });
    }
  });

  it('requires the same host in the Podfile and Xcode before prebuilding', () => {
    const opts = { ...options, placement: 'topLevel' as const };
    expect(() => patchPodfileForNotifyKitNse(host, opts)).not.toThrow();
    expect(() =>
      patchPodfileForNotifyKitNse(host.replace('NotifeeExample', 'OldHost'), opts),
    ).toThrow(/host/i);
  });

  it('refuses an ambiguous dependency on an existing target', () => {
    const proj = project();
    const { hostTargetUuid } = patchXcodeProjectForNotifyKitNse(proj, options);
    const target = proj.pbxNativeTargetSection()[hostTargetUuid!] as { dependencies: unknown[] };
    target.dependencies.push(...target.dependencies);
    const before = proj.writeSync();
    expect(() => patchXcodeProjectForNotifyKitNse(proj, options)).toThrow(/dependency/i);
    expect(proj.writeSync()).toEqual(before);
  });
});
