import * as fs from 'fs';
import * as path from 'path';
import xcode from './xcode';

export { deriveNseBundleIdentifier as deriveBundleId } from './initNseCore';

export interface ProjectInfo {
  xcodeProjectPath: string;
  pbxprojPath: string;
  iosDir: string;
  parentBundleId: string | null;
  parentTargetName: string;
}

/**
 * Detects the iOS project directory and parses key metadata.
 */
export function detectIosProject(iosPath?: string): ProjectInfo {
  const iosDir = iosPath ?? path.join(process.cwd(), 'ios');

  if (!fs.existsSync(iosDir)) {
    throw new Error(
      `Could not find iOS directory at ${iosDir}\n` +
        '  Run this command from the root of your React Native project, or use --ios-path.',
    );
  }

  const entries = fs.readdirSync(iosDir);
  const xcodeProjects = entries.filter(e => e.endsWith('.xcodeproj'));

  if (xcodeProjects.length === 0) {
    throw new Error(
      `Could not find .xcodeproj under ${iosDir}\n` +
        '  Run this command from the root of your React Native project, or use --ios-path.',
    );
  }

  if (xcodeProjects.length > 1) {
    throw new Error(
      `Multiple .xcodeproj found under ${iosDir}:\n` +
        xcodeProjects.map(p => `  - ${p}`).join('\n') +
        '\n  Use --ios-path to specify the correct project.',
    );
  }

  const xcodeProjectPath = path.join(iosDir, xcodeProjects[0]);
  const pbxprojPath = path.join(xcodeProjectPath, 'project.pbxproj');

  if (!fs.existsSync(pbxprojPath)) {
    throw new Error(`project.pbxproj not found at ${pbxprojPath}`);
  }

  const { bundleId, targetName } = readParentTarget(pbxprojPath);

  return {
    xcodeProjectPath,
    pbxprojPath,
    iosDir,
    parentBundleId: bundleId,
    parentTargetName: targetName,
  };
}

function readParentTarget(pbxprojPath: string): {
  bundleId: string | null;
  targetName: string;
} {
  const proj = xcode.project(pbxprojPath);
  proj.parseSync();

  const targets = proj.pbxNativeTargetSection();
  const applications = Object.entries(targets).filter(
    ([, value]) =>
      typeof value === 'object' &&
      value &&
      String((value as Record<string, unknown>).productType).includes('application'),
  );
  // Embedding uses the first target. The dependency writer also considers
  // application subtypes, so an App Clip must not become a second candidate.
  const first = proj.getFirstTarget();
  if (
    applications.length !== 1 ||
    applications[0][0] !== first.uuid ||
    String(first.firstTarget.productType).replace(/"/g, '') !== 'com.apple.product-type.application'
  ) {
    throw new Error(
      'Expected one application as the first Xcode target. Configure the NSE manually.',
    );
  }
  const target = applications[0][1] as Record<string, unknown>;
  if (!Array.isArray(target.dependencies) || !Array.isArray(target.buildPhases)) {
    throw new Error('Missing host dependencies or build phases. Configure the NSE manually.');
  }
  const targetName = String(target.name ?? '').replace(/"/g, '');
  if (!targetName) throw new Error('Missing Xcode host name. Configure the NSE manually.');
  let bundleId: string | null = null;

  // Read bundle ID scoped to THIS target's build configuration list
  const configListRef = target.buildConfigurationList as string | undefined;
  if (configListRef) {
    const configListSection = (proj as any).hash.project.objects.XCConfigurationList;
    const configList = configListSection?.[configListRef];
    const configUuids = new Set<string>();
    if (configList?.buildConfigurations && Array.isArray(configList.buildConfigurations)) {
      for (const entry of configList.buildConfigurations) {
        if (entry?.value) configUuids.add(entry.value);
      }
    }

    const configs = proj.pbxXCBuildConfigurationSection();
    for (const [cfgKey, cfg] of Object.entries(configs)) {
      if (typeof cfg !== 'object' || cfgKey.endsWith('_comment')) continue;
      if (!configUuids.has(cfgKey)) continue;
      const config = cfg as Record<string, unknown>;
      const settings = config.buildSettings as Record<string, string> | undefined;
      if (settings?.PRODUCT_BUNDLE_IDENTIFIER) {
        bundleId = settings.PRODUCT_BUNDLE_IDENTIFIER.replace(/"/g, '');
        break;
      }
    }
  }

  return { bundleId, targetName };
}
