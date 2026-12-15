import * as fs from 'fs';
import * as path from 'path';
import xcode from '../lib/xcode';
import { detectIosProject } from '../lib/detectProject';
import {
  deriveNseBundleIdentifier,
  validateNseBundleSuffix,
  validateNseTargetName,
} from '../lib/initNseCore';
import { writeTemplates } from '../lib/writeTemplates';
import { patchPodfileForNotifyKitNse } from '../lib/patchPodfile';
import { patchXcodeProject } from '../lib/patchXcodeProject';
import * as logger from '../lib/logger';

export interface InitNseOptions {
  iosPath?: string;
  targetName: string;
  bundleSuffix: string;
  force: boolean;
  dryRun: boolean;
}

/**
 * Orchestrates the init-nse command: detect project → check existing →
 * backup → write templates → patch Podfile → patch .pbxproj → summary.
 */
export async function initNse(opts: InitNseOptions): Promise<void> {
  const {
    targetName = 'NotifyKitNSE',
    bundleSuffix = '.NotifyKitNSE',
    force = false,
    dryRun = false,
  } = opts;

  // 0. Validate user-provided names before they reach Podfile/pbxproj patching.
  try {
    validateNseTargetName(targetName);
    validateNseBundleSuffix(bundleSuffix);
  } catch (e: unknown) {
    logger.error(e instanceof Error ? e.message : String(e));
    return process.exit(1);
  }

  // 1. Detect project
  let projectInfo;
  try {
    projectInfo = detectIosProject(opts.iosPath);
  } catch (e: unknown) {
    logger.error(e instanceof Error ? e.message : String(e));
    return process.exit(1);
  }

  const absIosDir = path.resolve(projectInfo.iosDir);
  logger.success(`Detected iOS project at ${projectInfo.xcodeProjectPath}`);

  // 2. Derive bundle ID
  const bundleId = deriveNseBundleIdentifier(
    projectInfo.parentBundleId,
    bundleSuffix,
    projectInfo.parentTargetName,
  );
  if (
    projectInfo.parentBundleId?.includes('$(') &&
    (bundleId.includes('$(') || bundleId.includes('${'))
  ) {
    logger.warn(
      `Parent bundle ID uses a variable: ${projectInfo.parentBundleId}\n` +
        '  The NSE bundle ID will need to be set manually in Xcode.',
    );
  }
  logger.success(`Bundle ID: ${projectInfo.parentBundleId ?? '(variable)'} → ${bundleId}`);

  // 3. Check existing NSE — check BOTH filesystem AND pbxproj (Rule F3)
  const targetDir = path.join(projectInfo.iosDir, targetName);
  const dirExists = fs.existsSync(targetDir);
  let pbxprojHasTarget;

  // Check legacy topology before even suggesting --force. Keep the validated
  // patch for the write phase so the two paths cannot choose different hosts.
  const podfilePath = path.join(absIosDir, 'Podfile');
  let podfile;
  try {
    if (!fs.existsSync(podfilePath))
      throw new Error('Missing Podfile. Set up CocoaPods or configure the NSE manually.');
    if (
      /^\.+$/.test(targetName) ||
      targetName.toLowerCase() === projectInfo.parentTargetName.toLowerCase()
    ) {
      throw new Error('The NSE target name must differ from the host application.');
    }
    let packagePathFromIos: string | undefined;
    try {
      const manifest = require.resolve('react-native-notify-kit/package.json', {
        paths: [absIosDir],
      });
      packagePathFromIos = path.relative(fs.realpathSync(absIosDir), path.dirname(manifest));
    } catch {
      // Retain the conventional relative path when scaffolding before install.
    }
    podfile = patchPodfileForNotifyKitNse(fs.readFileSync(podfilePath, 'utf8'), {
      targetName,
      hostName: projectInfo.parentTargetName,
      packagePathFromIos,
    });
    pbxprojHasTarget = checkPbxprojTarget(projectInfo.pbxprojPath, targetName, force);
    if (force && dirExists) {
      for (const file of [targetDir, ...templatePaths(targetDir, targetName)]) {
        if (fs.lstatSync(file, { throwIfNoEntry: false })?.isSymbolicLink()) {
          throw new Error(`Refusing to overwrite a linked NSE path: ${file}. Review it manually.`);
        }
      }
    }
  } catch (e: unknown) {
    logger.error(
      `Failed during NSE Podfile preflight: ${e instanceof Error ? e.message : String(e)}`,
    );
    return process.exit(2);
  }

  if ((dirExists || pbxprojHasTarget) && !force) {
    const where =
      dirExists && pbxprojHasTarget
        ? `directory ${targetDir} and .pbxproj`
        : dirExists
          ? `directory ${targetDir}`
          : '.pbxproj';
    logger.error(
      `NSE target '${targetName}' already exists in ${where}.\n` +
        '  Use --force to overwrite or --target-name to use a different name.',
    );
    return process.exit(1);
  }

  if (dryRun) {
    logger.info('[DRY RUN] Would perform the following actions:');
    logger.info(`  iOS project: ${absIosDir}`);
    logger.info(`  Target name: ${targetName}`);
    logger.info(`  NSE bundle ID: ${bundleId}`);
    logger.info(`  Create: ${path.join(absIosDir, targetName, 'NotificationService.swift')}`);
    logger.info(`  Create: ${path.join(absIosDir, targetName, 'Info.plist')}`);
    logger.info(`  Create: ${path.join(absIosDir, targetName, `${targetName}.entitlements`)}`);
    logger.info(`  Patch: ${path.join(absIosDir, 'Podfile')}`);
    logger.info(`  Patch: ${projectInfo.pbxprojPath}`);
    return;
  }

  // 4. Create backups (PID-stamped to avoid collision with parallel runs)
  const backups: Array<{ original: string; backup: string }> = [];
  const templateDirCreated = !dirExists; // Track if WE created the dir (for rollback)
  const bakSuffix = `.bak.${process.pid}.${Date.now()}`;

  // Only the three files managed by writeTemplates are in scope for --force.
  const templateBackups = new Map<string, Buffer | null>();
  try {
    if (dirExists) {
      for (const file of templatePaths(targetDir, targetName)) {
        templateBackups.set(file, fs.existsSync(file) ? fs.readFileSync(file) : null);
      }
    }
    const podfileBackup = podfilePath + bakSuffix;
    fs.copyFileSync(podfilePath, podfileBackup);
    backups.push({ original: podfilePath, backup: podfileBackup });

    const pbxprojBackup = projectInfo.pbxprojPath + bakSuffix;
    fs.copyFileSync(projectInfo.pbxprojPath, pbxprojBackup);
    backups.push({ original: projectInfo.pbxprojPath, backup: pbxprojBackup });

    // 5. Write templates
    const written = writeTemplates({
      iosDir: projectInfo.iosDir,
      targetName,
      bundleId,
      force,
    });
    for (const f of written) {
      logger.success(`Created ${f}`);
    }

    if (podfile.didChange) {
      fs.writeFileSync(podfilePath, podfile.contents, 'utf8');
      logger.success(`Updated ${podfilePath}`);
    } else {
      logger.info(`Podfile already contains ${targetName} target (skipped)`);
    }

    // 7. Patch .pbxproj
    const xcodePatched = patchXcodeProject({
      pbxprojPath: projectInfo.pbxprojPath,
      targetName,
      bundleId,
      iosDir: projectInfo.iosDir,
      dryRun,
    });
    if (xcodePatched) {
      logger.success(
        `Updated ${projectInfo.xcodeProjectPath} (added ${targetName} target, signing inherited)`,
      );
    } else {
      logger.info(`.pbxproj already contains ${targetName} target (skipped)`);
    }

    // 8. Success — delete backups (guard against concurrent removal)
    for (const { backup } of backups) {
      if (fs.existsSync(backup)) {
        fs.unlinkSync(backup);
      }
    }

    // 9. Print next steps
    console.log('');
    console.log('Next steps:');
    console.log('  1. cd ios && pod install');
    console.log('  2. Open the .xcworkspace in Xcode');
    console.log(`  3. Verify signing: Targets → ${targetName} → Signing & Capabilities`);
    console.log('  4. Build and run');
    console.log('');
    console.log('Docs: https://github.com/marcocrupi/react-native-notify-kit#nse-setup');
  } catch (e: unknown) {
    // Rollback: remove template dir first (C3), then restore backups
    if (templateDirCreated && fs.existsSync(targetDir)) {
      fs.rmSync(targetDir, { recursive: true, force: true });
      logger.warn(`Removed ${targetDir} (rollback)`);
    }
    for (const [file, contents] of templateBackups) {
      if (contents === null) fs.rmSync(file, { force: true });
      else fs.writeFileSync(file, contents);
    }
    for (const { original, backup } of backups) {
      if (fs.existsSync(backup)) {
        fs.copyFileSync(backup, original);
        fs.unlinkSync(backup);
        logger.warn(`Restored ${original} from backup`);
      }
    }
    logger.error(`Failed during NSE scaffolding: ${e instanceof Error ? e.message : String(e)}`);
    process.exit(2);
  }
}

function templatePaths(directory: string, name: string): string[] {
  return ['NotificationService.swift', 'Info.plist', `${name}.entitlements`].map(file =>
    path.join(directory, file),
  );
}

function checkPbxprojTarget(pbxprojPath: string, targetName: string, force: boolean): boolean {
  const proj = xcode.project(pbxprojPath);
  proj.parseSync();
  const objects = (proj as any).hash.project.objects;
  const matches = Object.entries(proj.pbxNativeTargetSection()).filter(
    ([, value]) =>
      typeof value === 'object' &&
      String((value as Record<string, unknown>).name ?? '')
        .replace(/"/g, '')
        .toLowerCase() === targetName.toLowerCase(),
  );
  if (matches.length) {
    const [uuid, value] = matches[0];
    const target = value as Record<string, unknown>;
    const name = String(target.name ?? '').replace(/"/g, '');
    if (
      matches.length !== 1 ||
      name !== targetName ||
      String(target.productType).replace(/"/g, '') !== 'com.apple.product-type.app-extension'
    ) {
      throw new Error(`Conflicting Xcode target '${name}'. Choose a unique NSE name.`);
    }
    if (!force) return true;
    const host = proj.getFirstTarget().firstTarget;
    const destinations: string[] = [];
    for (const ref of Array.isArray(host.buildPhases) ? host.buildPhases : []) {
      const phase = objects.PBXCopyFilesBuildPhase?.[ref.value];
      for (const file of phase?.files ?? []) {
        if (objects.PBXBuildFile?.[file.value]?.fileRef === target.productReference) {
          destinations.push(String(phase.dstSubfolderSpec));
        }
      }
    }
    if (
      !Array.isArray(host.dependencies) ||
      !host.dependencies.some(ref => objects.PBXTargetDependency?.[ref.value]?.target === uuid) ||
      !target.productReference ||
      destinations.length !== 1 ||
      destinations[0] !== '13' // PlugIns
    ) {
      throw new Error(`Verify the host dependency and embedding for '${name}' manually.`);
    }
    return true;
  }

  // The writer selects build settings by PRODUCT_NAME and the first phase
  // called Copy Files. Do not let either selector capture a consumer object.
  for (const config of Object.values(proj.pbxXCBuildConfigurationSection())) {
    const settings = (config as { buildSettings?: Record<string, string> }).buildSettings;
    if (settings?.PRODUCT_NAME?.replace(/"/g, '') === targetName) {
      throw new Error(`Existing Xcode product '${targetName}'. Choose a unique NSE name.`);
    }
  }
  if (Object.values(objects.PBXCopyFilesBuildPhase ?? {}).includes('Copy Files')) {
    throw new Error('Existing Xcode Copy Files phase. Configure NSE embedding manually.');
  }
  return false;
}
