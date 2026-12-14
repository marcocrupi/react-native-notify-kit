import { ensureNotifeeExtensionFlag } from './notifeeExtensionFlag';
import { inspectPodfile, type PodfileLayout } from './podfileTopology';
import * as fs from 'fs';

const DEFAULT_PACKAGE_PATH_FROM_IOS = '../node_modules/react-native-notify-kit';
const RNFB_INFO_PLIST_INPUT_PATH = '$(BUILT_PRODUCTS_DIR)/$(INFOPLIST_PATH)';
const RNFB_POST_INSTALL_MARKER =
  'NotifyKitNSE: avoid an Xcode build cycle between the embedded app extension';

export interface NotifyKitNsePodfilePatchOptions {
  targetName: string;
  packagePathFromIos?: string;
  hostName?: string;
}

export interface NotifyKitNsePodfilePatchResult {
  contents: string;
  didChange: boolean;
}

/** Validate the entire Podfile before writing any changes. */
export function patchPodfile(podfilePath: string, targetName: string, dryRun: boolean): boolean {
  const content = fs.readFileSync(podfilePath, 'utf-8');

  const result = patchPodfileForNotifyKitNse(content, { targetName });
  if (!result.didChange) {
    return false; // Already patched
  }

  if (!dryRun) {
    fs.writeFileSync(podfilePath, result.contents, 'utf-8');
  }

  return true;
}

export function patchPodfileForNotifyKitNse(
  podfileText: string,
  options: NotifyKitNsePodfilePatchOptions,
): NotifyKitNsePodfilePatchResult {
  const flagged = ensureNotifeeExtensionFlag(podfileText);
  const layout = inspectPodfile(flagged, options.targetName, options.hostName);
  let contents = flagged;
  if (!layout.existing) {
    // CocoaPods finds the host from the Xcode dependency. Search-path
    // inheritance would subtract the shared core from the extension link.
    const path = options.packagePathFromIos ?? DEFAULT_PACKAGE_PATH_FROM_IOS;
    const escaped = path.replace(/['\\]/g, char => '\\' + char);
    const linkage = layout.frameworks ? `  ${layout.frameworks}\n` : '';
    contents += contents.endsWith('\n') ? '\n' : '\n\n';
    contents += `target '${options.targetName}' do\n${linkage}  pod 'RNNotifeeCore', :path => '${escaped}'\nend\n`;
  }
  contents = ensureRnfbPostInstallPatch(contents, layout.hook);
  return { contents, didChange: contents !== podfileText };
}

/**
 * Returns the patched Podfile content without writing to disk (for dry-run
 * preview or testing).
 */
export function getPatchedPodfile(content: string, targetName: string): string | null {
  const result = patchPodfileForNotifyKitNse(content, { targetName });
  return result.didChange ? result.contents : null;
}

function ensureRnfbPostInstallPatch(content: string, hook: PodfileLayout['hook']): string {
  if (hook) {
    const lines = content.split('\n');
    const indent = lines[hook.start - 1].match(/^[ \t]*/)?.[0] ?? '';
    const snippet = buildRnfbPostInstallSnippet(indent + '  ', hook.parameter);
    if (
      lines
        .slice(hook.start, hook.end - 1)
        .join('\n')
        .includes(snippet.trimEnd())
    ) {
      return content;
    }
    if (content.includes(RNFB_POST_INSTALL_MARKER)) {
      throw new Error(
        'Review the customized NotifyKit post_install hook manually before scaffolding.',
      );
    }
    lines.splice(hook.end - 1, 0, '\n' + snippet.trimEnd());
    return lines.join('\n');
  }

  const separator = content.trim().length === 0 || content.endsWith('\n') ? '\n' : '\n\n';
  return (
    content +
    separator +
    'post_install do |installer|\n' +
    buildRnfbPostInstallSnippet('  ', 'installer') +
    'end\n'
  );
}

function buildRnfbPostInstallSnippet(indent: string, installerParamName: string): string {
  return [
    `${indent}# ${RNFB_POST_INSTALL_MARKER}`,
    `${indent}# and React Native Firebase's Info.plist processing phase.`,
    `${indent}rnfb_info_plist_input_path = '${RNFB_INFO_PLIST_INPUT_PATH}'`,
    `${indent}rnfb_phase_names = [`,
    `${indent}  '[RNFB] Core Configuration',`,
    `${indent}  '[CP-User] [RNFB] Core Configuration',`,
    `${indent}]`,
    '',
    `${indent}${installerParamName}.aggregate_targets.each do |aggregate_target|`,
    `${indent}  aggregate_target.target_definition.script_phases.each do |script_phase|`,
    `${indent}    next unless rnfb_phase_names.include?(script_phase[:name])`,
    `${indent}    next unless script_phase[:input_files]`,
    '',
    `${indent}    script_phase[:input_files].delete(rnfb_info_plist_input_path)`,
    `${indent}  end`,
    '',
    `${indent}  user_project = aggregate_target.user_project`,
    `${indent}  next unless user_project`,
    '',
    `${indent}  rnfb_input_path_removed = false`,
    '',
    `${indent}  user_project.targets.each do |target|`,
    `${indent}    target.shell_script_build_phases.each do |phase|`,
    `${indent}      next unless rnfb_phase_names.include?(phase.name)`,
    `${indent}      next unless phase.input_paths`,
    '',
    `${indent}      if phase.input_paths.delete(rnfb_info_plist_input_path)`,
    `${indent}        rnfb_input_path_removed = true`,
    `${indent}      end`,
    `${indent}    end`,
    `${indent}  end`,
    '',
    `${indent}  user_project.save if rnfb_input_path_removed`,
    `${indent}end`,
    '',
  ].join('\n');
}
