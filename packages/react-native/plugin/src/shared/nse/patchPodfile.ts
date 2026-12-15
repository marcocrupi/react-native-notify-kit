import { execFileSync } from 'child_process';
import { ensureNotifeeExtensionFlag } from './notifeeExtensionFlag';

const DEFAULT_PACKAGE_PATH_FROM_IOS = '../node_modules/react-native-notify-kit';
const RNFB_INFO_PLIST_INPUT_PATH = '$(BUILT_PRODUCTS_DIR)/$(INFOPLIST_PATH)';
const RNFB_POST_INSTALL_MARKER =
  'NotifyKitNSE: avoid an Xcode build cycle between the embedded app extension';

export interface NotifyKitNsePodfilePatchOptions {
  targetName: string;
  parentTargetName?: string;
  packagePathFromIos?: string;
  placement?: 'nested' | 'topLevel';
  useFrameworks?: false | true | 'static' | 'dynamic';
}

export interface NotifyKitNsePodfilePatchResult {
  contents: string;
  didChange: boolean;
}

export function patchPodfileForNotifyKitNse(
  podfileText: string,
  options: NotifyKitNsePodfilePatchOptions,
): NotifyKitNsePodfilePatchResult {
  let patched = ensureNotifeeExtensionFlag(podfileText);

  const packagePathFromIos = options.packagePathFromIos ?? DEFAULT_PACKAGE_PATH_FROM_IOS;
  const placement = options.placement ?? 'nested';
  const useFrameworks = options.useFrameworks ?? false;

  const escapedPath = packagePathFromIos.replace(/['\\]/g, char => '\\' + char);
  if (placement === 'topLevel') {
    const layout = inspectExpoPodfile(patched, options.targetName);
    if (options.parentTargetName && options.parentTargetName !== layout.host) {
      throw new Error(
        'The Podfile host target does not match the Xcode project. Review it manually.',
      );
    }
    const lines = patched.split('\n');
    const linkage = buildUseFrameworksLine(useFrameworks, '  ');
    const core = `pod 'RNNotifeeCore', :path => '${escapedPath}'`;
    if (layout.core) {
      // Only replace the two generated directives. Leave the order of every
      // consumer statement intact, even when pods precede the core.
      if (lines[layout.core - 1].trim() !== core) {
        throw new Error(
          'Review the existing RNNotifeeCore path manually before changing the package location.',
        );
      }
      const indent = lines[layout.core - 1].match(/^\s*/)?.[0] ?? '';
      lines[layout.core - 1] = (layout.framework ? '' : linkage) + indent + core;
      if (layout.framework) lines[layout.framework - 1] = linkage.trimEnd();
    }
    const hook = layout.hook;
    const indent = hook ? (lines[hook.start - 1].match(/^[ \t]*/)?.[0] ?? '') : '';
    const snippet = buildRnfbPostInstallSnippet(indent + '  ', hook?.parameter ?? 'installer');
    if (hook) {
      if (
        !lines
          .slice(hook.start, hook.end - 1)
          .join('\n')
          .includes(snippet.trimEnd())
      ) {
        if (patched.includes(RNFB_POST_INSTALL_MARKER))
          throw new Error('Review the customized NotifyKit post_install hook manually.');
        lines[hook.end - 1] = '\n' + snippet + lines[hook.end - 1];
      }
    }
    if (layout.framework && !linkage) lines.splice(layout.framework - 1, 1);
    patched = lines.join('\n');
    if (!layout.core)
      patched = appendBlock(
        patched,
        `target '${options.targetName}' do\n${linkage}  ${core}\nend\n`,
      );
    if (!hook) patched = appendBlock(patched, 'post_install do |installer|\n' + snippet + 'end\n');
  } else {
    // Historical helper default. The Expo mod always requests top-level placement.
    if (!hasUncommentedTarget(patched, options.targetName)) {
      const block = `\n  target '${options.targetName}' do\n    inherit! :search_paths\n    pod 'RNNotifeeCore', :path => '${escapedPath}'\n  end\n`;
      const start = patched.search(/^target\s+['"][^'"]+['"]\s+do/m);
      const end = start < 0 ? patched.length : findMatchingRubyBlockEnd(patched, start);
      if (end < 0)
        throw new Error(
          "Could not locate main app target's closing 'end' in Podfile. NSE insertion aborted.",
        );
      patched = patched.slice(0, end) + block + patched.slice(end);
    }
    patched = ensureRnfbPostInstallPatch(patched);
  }
  return { contents: patched, didChange: patched !== podfileText };
}

interface ExpoLayout {
  host: string;
  core?: number;
  framework?: number;
  hook?: { start: number; end: number; parameter: string };
}

// Ripper gives us both Ruby scope and the physical lines we may edit.
// Never execute the consumer Podfile or infer ownership from indentation.
const INSPECT = String.raw`
require 'ripper'
require 'json'
class Layout < Ripper::SexpBuilderPP
  def on_do_block(*args)
    super << lineno
  end
end

def refuse(message)
  puts JSON.generate(error: message)
  exit
end

def calls(node, *names)
  return [] unless node.is_a?(Array)
  token = case node[0]
  when :command, :fcall, :vcall, :def then node[1]
  when :command_call, :call, :defs then node[3]
  end
  found = token && names.include?(token[1]) ? [token] : []
  node.each { |child| found.concat(calls(child, *names)) if child.is_a?(Array) }
  found
end

def direct(stmt, name)
  call, block = stmt[1], stmt[2]
  return unless stmt[0] == :method_add_block && block[0] == :do_block &&
    block[2].drop(2).compact.empty?
  return block if calls(call, name).size == 1
end

name = ARGV.first
source = STDIN.read
lines = source.lines
parser = Layout.new(source)
tree = parser.parse
refuse('Invalid Podfile syntax') if !tree || parser.error? || source.match?(/^__END__\r?$/)
refuse('Cannot prove target scope') unless calls(tree,'abstract_target','eval','instance_eval','class_eval','module_eval').empty?
root = []
targets = {}
tree[1].each do |stmt|
  block = direct(stmt,'target')
  unless block
    root << stmt
    next
  end
  call = stmt[1]
  line = calls(call,'target').first[2][0]
  match = lines[line-1].match(/^\s*target\s+(['"])([\w .-]+)\1\s+do\s*(?:#.*)?$/)
  refuse('Expected unique literal target names') unless match && call[0] == :command && !targets.key?(match[2])
  targets[match[2]] = block[2][1]
end
if calls(tree,'target').size != targets.size
  refuse("Nested or conditional target. Move the NSE outside the host, remove inherit! :search_paths and match host linkage")
end
ext = targets.delete(name)
refuse('Expected one host and at most one matching NSE') unless targets.size == 1
host = targets.values.first
# Only let the line-based linkage detector act on direct calls it understands.
# Expo's two conditional directives are evaluated from the properties and ENV.
directives = lines.each_index.select { |i| lines[i].match?(/^\s*use_frameworks!(?:\s|$)/) }
refuse('Review custom linkage') unless directives ==
  calls(tree, 'use_frameworks!').map { |token| token[2][0]-1 }.sort
(root + host).each do |stmt|
  refs = calls(stmt, 'use_frameworks!')
  next if refs.empty?
  line = lines[refs.first[2][0]-1].sub(/#.*/, '').strip
  literal = line.match?(/^use_frameworks!(?:\s+(?::linkage\s*=>|linkage:)\s*:(?:static|dynamic))?$/)
  expo = line.match?(/^use_frameworks!\s+(?::linkage\s*=>|linkage:)\s*((?:podfile_properties|ENV)\[['"][\w.]+['"]\])\.to_sym\s+if\s+\1$/)
  refuse('Review custom host linkage') unless refs.size == 1 &&
    ((literal && [:command,:vcall,:method_add_arg].include?(stmt[0])) || (expo && stmt[0] == :if_mod))
end
refuse('Move shared dependencies into their own targets') unless calls(root,'pod','podspec','inherit!','use_native_modules!','use_react_native!','use_expo_modules!').empty?
result = {host: targets.keys.first}
if ext
  refuse('Remove inheritance and autolinking from the NSE') unless calls(ext,'inherit!','podspec','use_native_modules!','use_react_native!','use_expo_modules!').empty?
  pods = ext.select { |s| s[0] == :command && s[1][1] == 'pod' }
  refuse('Expected direct NSE pods') unless pods.size == calls(ext,'pod').size
  pods.each do |pod|
    line = pod[1][2][0]
    # Read this call's literal, even if several pods share a physical line.
    arg = pod.dig(2, 1, 0) if pod[2][0] == :args_add_block
    content = arg[1] if arg && arg[0] == :string_literal
    dep = content[1][1] if content && content.size == 2 && content[1][0] == :@tstring_content
    refuse('Review custom NSE dependencies') unless dep && dep.match?(/\A[\w.\/-]+\z/)
    refuse('Review custom NSE dependencies') if
      dep.match?(/^(?:RNNotifee(?:Core\/|\/|$)|NotifeeCore(?:\/|$)|hermes-engine|RNFB|Firebase)/) ||
      dep.match?(/^(?:React-|React(?:Codegen|Common|NativeDependencies|AppDependencyProvider)?(?:\/|$)|RCT[A-Z])/)
    next unless dep == 'RNNotifeeCore'
    refuse('Expected one generated RNNotifeeCore path') if result[:core] ||
      !lines[line-1].match?(/^\s*pod 'RNNotifeeCore', :path => '(?:[^'\\]|\\['\\])+'\s*$/)
    result[:core] = line
  end
  refuse('Missing RNNotifeeCore in existing NSE') unless result[:core]
  refs = calls(ext,'use_frameworks!')
  if refs.any?
    line = refs.first[2][0]
    refuse('Review custom NSE linkage') unless refs.size == 1 &&
      lines[line-1].match?(/^\s*use_frameworks!(?: :linkage => :(?:static|dynamic))?\s*$/) &&
      ext.any? { |s| [:command,:vcall,:method_add_arg].include?(s[0]) && calls(s,'use_frameworks!') == refs }
    result[:framework] = line
  end
end
hooks = calls(tree,'post_install')
if hooks.any?
  start = hooks.first[2][0]
  block = (root+host).map { |stmt| direct(stmt,'post_install') }.compact.first
  param = lines[start-1][/^\s*post_install\s+do\s+\|([a-z_]\w*)\|\s*(?:#.*)?$/,1]
  refuse('Expected one post_install do |installer| block') unless hooks.size == 1 && block && param &&
    lines[block.last-1].match?(/^\s*end\s*(?:#.*)?$/)
  result[:hook] = {start:start, end:block.last, parameter:param}
end
puts JSON.generate(result)
`;

export function inspectExpoPodfile(contents: string, targetName: string): ExpoLayout {
  let result: ExpoLayout & { error?: string };
  try {
    result = JSON.parse(
      execFileSync('ruby', ['-e', INSPECT, '--', targetName], {
        encoding: 'utf8',
        input: contents,
        timeout: 10000,
      }),
    );
  } catch {
    throw new Error(
      'Cannot inspect Podfile with Ruby (Ripper). Check Ruby or configure the NSE manually.',
    );
  }
  if (result.error)
    throw new Error(
      `NotifyKit NSE: ${result.error}. Review the manual CocoaPods migration in docs/fcm-mode.mdx before prebuilding.`,
    );
  return result;
}

function buildUseFrameworksLine(
  useFrameworks: false | true | 'static' | 'dynamic',
  indent: string,
): string {
  if (useFrameworks === 'static') {
    return `${indent}use_frameworks! :linkage => :static\n`;
  }

  if (useFrameworks === 'dynamic') {
    return `${indent}use_frameworks! :linkage => :dynamic\n`;
  }

  if (useFrameworks === true) {
    return `${indent}use_frameworks!\n`;
  }

  return '';
}

function appendBlock(content: string, block: string): string {
  return content + (content.endsWith('\n') ? '\n' : '\n\n') + block;
}

function ensureRnfbPostInstallPatch(content: string): string {
  if (content.includes(RNFB_POST_INSTALL_MARKER)) {
    return content;
  }

  const postInstall = findPostInstallBlock(content);
  if (postInstall) {
    const snippet =
      '\n' + buildRnfbPostInstallSnippet(postInstall.bodyIndent, postInstall.paramName);
    return content.slice(0, postInstall.endIndex) + snippet + content.slice(postInstall.endIndex);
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

function findPostInstallBlock(
  content: string,
): { bodyIndent: string; endIndex: number; paramName: string } | null {
  const postInstallPattern = /^([ \t]*)post_install\s+do\s+\|([^|]+)\|\s*(?:#.*)?$/gm;
  let match: RegExpExecArray | null;

  while ((match = postInstallPattern.exec(content)) !== null) {
    const endIndex = findMatchingRubyBlockEnd(content, match.index);
    if (endIndex !== -1) {
      return {
        bodyIndent: `${match[1]}  `,
        endIndex,
        paramName: match[2].trim(),
      };
    }
  }

  return null;
}

function findMatchingRubyBlockEnd(content: string, startIndex: number): number {
  const afterStart = content.slice(startIndex);
  const lines = afterStart.split('\n');
  let depth = 0;
  let charIndex = startIndex;

  for (const line of lines) {
    const trimmed = stripRubyLineComment(line).trim();

    depth += countRubyBlockOpeners(trimmed);

    if (trimmed === 'end') {
      depth--;
      if (depth === 0) {
        return charIndex;
      }
    }

    charIndex += line.length + 1;
  }

  return -1;
}

function countRubyBlockOpeners(line: string): number {
  if (line.length === 0) {
    return 0;
  }

  const startsWithKeywordBlock = /^(if|unless|case|begin|while|until|for|def|class|module)\b/.test(
    line,
  );
  if (startsWithKeywordBlock) {
    return 1;
  }

  if (/\bdo\b(\s*\|[^|]*\|)?\s*$/.test(line)) {
    return 1;
  }

  return 0;
}

function stripRubyLineComment(line: string): string {
  return line.replace(/#.*$/, '');
}

function hasUncommentedTarget(content: string, targetName: string): boolean {
  const pattern = new RegExp(`target\\s+['"]${escapeRegex(targetName)}['"]`);
  for (const line of content.split('\n')) {
    const stripped = line.replace(/#.*$/, '');
    if (pattern.test(stripped)) {
      return true;
    }
  }
  return false;
}

function escapeRegex(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}
