import * as fs from 'fs';
import * as path from 'path';

import type { NormalizedIosNotificationServiceExtensionOptions } from '../options';
import {
  DEFAULT_NSE_CURRENT_PROJECT_VERSION,
  DEFAULT_NSE_MARKETING_VERSION,
  renderNotificationServiceSwift,
  renderNseEntitlementsPlist,
  renderNseInfoPlist,
} from '../shared/nse/initNseCore';
import { patchPodfileForNotifyKitNse } from '../shared/nse/patchPodfile';
import { inspectNseProject, type XcodeProject } from '../shared/nse/patchXcodeProject';
import { resolveNotifyKitPackagePathFromIos } from './withNotifyKitIosNsePodfile';
import {
  resolveNotifyKitIosNseBundleIdentifier,
  type ExpoConfigLike,
} from './withNotifyKitIosNseAppExtension';

type DangerousModConfig<TConfig extends ExpoConfigLike> = TConfig & {
  modRequest: {
    platformProjectRoot: string;
    projectName?: string;
    [key: string]: unknown;
  };
};

type WithDangerousMod = <TConfig extends ExpoConfigLike>(
  config: TConfig,
  action: [
    'ios',
    (
      config: DangerousModConfig<TConfig>,
    ) => DangerousModConfig<TConfig> | Promise<DangerousModConfig<TConfig>>,
  ],
) => TConfig;

declare const require: {
  (id: string): unknown;
  resolve(id: string, options?: { paths?: string[] }): string;
};

declare const process: {
  cwd(): string;
};

const MARKETING_VERSION_MARKER = '__NOTIFYKIT_NSE_MARKETING_VERSION__';
const CURRENT_PROJECT_VERSION_MARKER = '__NOTIFYKIT_NSE_CURRENT_PROJECT_VERSION__';

interface NotifyKitNseVersionOptions {
  marketingVersion: string;
  currentProjectVersion: string;
}

export function withNotifyKitIosNseFiles<TConfig extends ExpoConfigLike>(
  config: TConfig,
  nseOptions: NormalizedIosNotificationServiceExtensionOptions,
): TConfig {
  if (!nseOptions.enabled) {
    return config;
  }

  const { withDangerousMod, IOSConfig } = requireExpoConfigPlugins();

  return withDangerousMod(config, [
    'ios',
    modConfig => {
      // Expo runs dangerous mods before its Podfile and Xcode mods. Check the
      // existing native project first so refusal leaves no new service behind.
      const { platformProjectRoot, projectRoot, projectName } = modConfig.modRequest;
      const podfile = path.join(platformProjectRoot, 'Podfile');
      if (typeof projectRoot === 'string') {
        const bundleIdentifier = resolveNotifyKitIosNseBundleIdentifier(config, nseOptions);
        const project = IOSConfig.XcodeUtils.getPbxproj(projectRoot);
        inspectNseProject(project, nseOptions.targetName, projectName, bundleIdentifier);
        patchPodfileForNotifyKitNse(fs.readFileSync(podfile, 'utf8'), {
          targetName: nseOptions.targetName,
          parentTargetName: projectName,
          placement: 'topLevel',
          packagePathFromIos: resolveNotifyKitPackagePathFromIos(projectRoot, platformProjectRoot),
        });
      }
      writeNotifyKitIosNseFiles(
        modConfig.modRequest.platformProjectRoot,
        nseOptions.targetName,
        resolveNseVersionOptions(modConfig),
      );
      return modConfig;
    },
  ]);
}

export function writeNotifyKitIosNseFiles(
  platformProjectRoot: string,
  targetName: string,
  versionOptions: NotifyKitNseVersionOptions = {
    marketingVersion: DEFAULT_NSE_MARKETING_VERSION,
    currentProjectVersion: DEFAULT_NSE_CURRENT_PROJECT_VERSION,
  },
): void {
  const targetDir = path.join(platformProjectRoot, targetName);
  const pending: Array<{ file: string; contents: string; previous?: string }> = [];
  function plan(file: string, contents: string, reconcile?: (current: string) => string | null) {
    if (!fs.existsSync(file)) {
      pending.push({ file, contents });
      return;
    }
    const previous = fs.readFileSync(file, 'utf8');
    if (previous === contents) return;
    const updated = reconcile?.(previous);
    if (updated == null)
      throw new Error(
        `[react-native-notify-kit] Refusing to overwrite existing ${file}. ` +
          'Delete it or make it match the generated NotifyKit NSE template.',
      );
    if (updated !== previous) pending.push({ file, contents: updated, previous });
  }

  plan(path.join(targetDir, 'NotificationService.swift'), renderNotificationServiceSwift());
  plan(
    path.join(targetDir, 'Info.plist'),
    renderNseInfoPlist({ targetName, ...versionOptions }),
    contents => reconcileGeneratedNseInfoPlist(contents, targetName, versionOptions),
  );
  plan(path.join(targetDir, `${targetName}.entitlements`), renderNseEntitlementsPlist());
  if (!pending.length) return;
  if (
    fs.lstatSync(targetDir, { throwIfNoEntry: false })?.isSymbolicLink() ||
    pending.some(
      ({ file, previous }) => previous !== undefined && fs.lstatSync(file).isSymbolicLink(),
    )
  ) {
    throw new Error('Refusing to update a linked NSE path. Review the symlink manually.');
  }
  const created = fs.mkdirSync(targetDir, { recursive: true });
  // Write replacements next to the destination and rename only after a
  // complete write. Undo earlier creations if a subsequent write fails.
  const written: string[] = [];
  try {
    for (const entry of pending.sort(
      (a, b) => Number(a.previous !== undefined) - Number(b.previous !== undefined),
    )) {
      if (entry.previous === undefined) {
        const fd = fs.openSync(entry.file, 'wx');
        written.push(entry.file);
        try {
          fs.writeFileSync(fd, entry.contents);
        } finally {
          fs.closeSync(fd);
        }
      } else {
        // Only Info.plist can be refreshed, and it is always committed last.
        const dir = fs.mkdtempSync(path.join(targetDir, '.notifykit-'));
        const tmp = path.join(dir, 'Info.plist');
        try {
          fs.writeFileSync(tmp, entry.contents, { mode: fs.statSync(entry.file).mode });
          fs.renameSync(tmp, entry.file);
        } finally {
          fs.rmSync(dir, { recursive: true, force: true });
        }
      }
    }
  } catch (error) {
    for (const file of written) fs.unlinkSync(file);
    if (created) fs.rmdirSync(targetDir);
    throw error;
  }
}

function resolveNseVersionOptions(config: ExpoConfigLike): NotifyKitNseVersionOptions {
  return {
    marketingVersion: optionalString(config.version) ?? DEFAULT_NSE_MARKETING_VERSION,
    currentProjectVersion:
      optionalString(config.ios?.buildNumber) ?? DEFAULT_NSE_CURRENT_PROJECT_VERSION,
  };
}

function optionalString(value: unknown): string | undefined {
  return typeof value === 'string' ? value : undefined;
}

// React Native's post_install (NewArchitectureHelper.set_RCTNewArchEnabled_in_info_plist)
// appends this exact top-level entry to every target Info.plist, including the NSE.
// Recognize only its canonical serialization immediately before the root </dict>, and
// carry it over unchanged; NotifyKit never creates, removes or edits it.
const RN_NEW_ARCH_ENABLED_ENTRY_PATTERN =
  '(\\t<key>RCTNewArchEnabled</key>\\n\\t<(?:true|false)/>\\n)?';
const ROOT_DICT_END = '</dict>\n</plist>\n';

// Returns the contents to keep for a NotifyKit-generated Info.plist (refreshed version
// fields plus any preserved tooling entry), or null when the file has consumer changes.
function reconcileGeneratedNseInfoPlist(
  contents: string,
  targetName: string,
  versionOptions: NotifyKitNseVersionOptions,
): string | null {
  const toolingEntry = matchGeneratedNseInfoPlist(contents, targetName);
  if (toolingEntry === null) {
    return null;
  }

  const generated = renderNseInfoPlist({ targetName, ...versionOptions });
  if (!generated.endsWith(ROOT_DICT_END)) {
    return null;
  }

  return generated.slice(0, -ROOT_DICT_END.length) + toolingEntry + ROOT_DICT_END;
}

// Returns the exact optional tooling entry ('' when absent), or null when the contents
// are not the generated template.
function matchGeneratedNseInfoPlist(contents: string, targetName: string): string | null {
  const templateWithMarkers = renderNseInfoPlist({
    targetName,
    marketingVersion: MARKETING_VERSION_MARKER,
    currentProjectVersion: CURRENT_PROJECT_VERSION_MARKER,
  });
  if (!templateWithMarkers.endsWith(ROOT_DICT_END)) {
    return null;
  }

  const escapedTemplateBody = escapeRegExp(templateWithMarkers.slice(0, -ROOT_DICT_END.length))
    .replace(MARKETING_VERSION_MARKER, '[^<]*')
    .replace(CURRENT_PROJECT_VERSION_MARKER, '[^<]*');
  const match = new RegExp(
    `^${escapedTemplateBody}${RN_NEW_ARCH_ENABLED_ENTRY_PATTERN}${escapeRegExp(ROOT_DICT_END)}$`,
  ).exec(contents);

  return match ? (match[1] ?? '') : null;
}

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function requireExpoConfigPlugins(): {
  withDangerousMod: WithDangerousMod;
  IOSConfig: { XcodeUtils: { getPbxproj: (root: string) => XcodeProject } };
} {
  try {
    return require('expo/config-plugins') as ReturnType<typeof requireExpoConfigPlugins>;
  } catch (error) {
    try {
      const expoConfigPluginsPath = require.resolve('expo/config-plugins', {
        paths: [process.cwd()],
      });

      return require(expoConfigPluginsPath) as ReturnType<typeof requireExpoConfigPlugins>;
    } catch {
      throw error;
    }
  }
}
