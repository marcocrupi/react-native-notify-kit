import { execFileSync } from 'child_process';

export interface PodfileLayout {
  existing: boolean;
  frameworks: string | null;
  hook: { start: number; end: number; parameter: string } | null;
}

// Parse the same Ruby grammar as the flag preflight. Never load the Podfile.
// Only direct, literal target blocks are candidates. Keep global linkage in
// place (including RN's ENV conditional) and copy only a proven local mode.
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

def walk(node, &block)
  return unless node.is_a?(Array)
  yield node
  node.each { |child| walk(child, &block) if child.is_a?(Array) }
end

def calls(tree, names)
  found = []
  walk(tree) do |part|
    token = case part[0]
    when :command, :fcall, :vcall, :def then part[1]
    when :command_call, :call, :defs then part[3]
    end
    found << token if token && names.include?(token[1])
  end
  found
end

# Return the argument list only for an unqualified DSL call.
def arguments(call, name)
  if call[0] == :command && call[1][1] == name
    args = call[2]
  elsif call[0] == :method_add_arg && call[1][0] == :fcall && call[1][1][1] == name
    args = call[2]
    args = args[1] if args[0] == :arg_paren
    return [] if !args || args.empty?
  else
    return nil
  end
  args[1] if args[0] == :args_add_block && !args[2] && args[1].is_a?(Array)
end

def literal(node, path: false)
  return unless node && node[0] == :string_literal
  content = node[1]
  return unless content.size == 2 && content[1][0] == :@tstring_content
  value = content[1][1]
  # The writer escapes apostrophes and backslashes in single-quoted paths.
  checked = path ? value.gsub(/\\['\\]/, '') : value
  value unless checked.include?("\\")
end

# A conditional exit can bypass a later, apparently unconditional directive.
# A next inside an iterator (including the RNFB workaround) only skips that item.
def check_flow(node)
  return unless node.is_a?(Array)
  return if %i[do_block brace_block lambda while until for while_mod until_mod def defs].include?(node[0])
  refuse('Cannot determine configuration across an early exit') if %i[next break redo retry].include?(node[0])
  node.each { |child| check_flow(child) }
end

def symbol(node)
  node[1][1][1] if node[0] == :symbol_literal && node[1][0] == :symbol && node[1][1][0] == :@ident
end

def pairs(node)
  return [] unless node
  return node[1] if node[0] == :bare_assoc_hash
  return node[1][1] if node[0] == :hash && node[1]
  []
end

def option(pair, name)
  kind, key, value = pair
  value if kind == :assoc_new && (symbol(key) == name || key[0..1] == [:@label, "#{name}:"])
end

def frameworks(body)
  references = calls(body, ['use_frameworks!'])
  return nil if references.empty?
  index = body.index { |stmt| arguments(stmt, 'use_frameworks!') }
  message = 'Use one unconditional literal use_frameworks! in the host or configure linkage globally'
  refuse(message) unless references.size == 1 && index
  args = arguments(body[index], 'use_frameworks!')
  return 'use_frameworks!' if args.empty?
  refuse(message) unless args.size == 1
  value = args.first
  if value[0] == :var_ref && value[1][0] == :@kw
    return 'use_frameworks!' if value[1][1] == 'true'
    return 'use_frameworks! false' if value[1][1] == 'false'
  end
  entries = pairs(value)
  refuse(message) unless entries.size == 1
  mode = option(entries.first, 'linkage')
  refuse(message) unless mode
  # Only an immediately preceding assignment can establish a local literal
  # without evaluating Ruby or lifting a variable out of its lexical scope.
  if mode[0] == :var_ref && mode[1][0] == :@ident && index > 0
    previous = body[index - 1]
    if previous[0] == :assign && previous[1][0] == :var_field && previous[1][1][0..1] == mode[1][0..1]
      mode = previous[2]
    end
  end
  linkage = symbol(mode)
  refuse(message) unless %w[static dynamic].include?(linkage)
  "use_frameworks! :linkage => :#{linkage}"
end

source = STDIN.read
parser = Layout.new(source)
tree = parser.parse
refuse('Invalid Podfile syntax') if !tree || parser.error?
refuse('Cannot append after __END__') if source.match?(/^__END__\r?$/)
unsafe = calls(tree, %w[abstract_target eval instance_eval class_eval module_eval send public_send __send__ method public_method define_method binding])
refuse("Unsupported #{unsafe.first[1]} in Podfile") unless unsafe.empty?

walk(tree) do |part|
  refuse('Cannot prove target scope with aliases or early returns') if [:alias, :return, :return0].include?(part[0])
end

name, expected = ARGV
targets = {}
root = []
tree[1].each do |stmt|
  args = stmt[0] == :method_add_block && arguments(stmt[1], 'target')
  unless args
    root << stmt
    next
  end
  label = literal(args.first)
  block = stmt[2]
  refuse('Expected a unique literal target name and do block') unless label && args.size == 1 &&
    !targets.key?(label) && block[0] == :do_block && block[2].drop(2).compact.empty?
  check_flow(block[2])
  targets[label] = block[2][1]
end
check_flow(root)
if calls(tree, ['target']).size != targets.size
  refuse("Nested or conditional target. Move the NSE outside the host, remove inherit! :search_paths and match host linkage")
end
ext = targets.delete(name)
refuse('Expected one top-level application target') unless targets.size == 1
host, body = targets.first
refuse("Podfile host does not match Xcode target #{expected}") unless expected.empty? || host == expected
unless calls(root, %w[pod podspec use_native_modules! use_react_native! inherit!]).empty?
  refuse('Move shared dependencies into their own targets to isolate the NSE')
end
walk(root) do |part|
  if [:def, :defs, :lambda, :method_add_block].include?(part[0]) && !calls(part, ['use_frameworks!']).empty?
    refuse('Cannot determine linkage from a helper or block')
  end
end
mode = frameworks(body)
if ext
  pods = ext.map { |stmt| arguments(stmt, 'pod') }.compact
  names = pods.map { |args| literal(args.first) }
  refuse("Expected one explicit RNNotifeeCore pod in #{name}") unless
    calls(ext, ['pod']).size == pods.size && !names.include?(nil) && names.count('RNNotifeeCore') == 1 &&
    names.none? { |n| n.start_with?('RNNotifeeCore/') }
  refuse("Keep the bridge in the app") if names.any? { |n| n.split('/').first == 'RNNotifee' }
  core = pods[names.index('RNNotifeeCore')]
  entries = pairs(core[1])
  path = literal(option(entries.first, 'path'), path: true) if core.size == 2 && entries.size == 1
  refuse('Expected only a literal RNNotifeeCore path for all configurations') unless path && !path.strip.empty?
  refuse('Remove NSE inheritance and autolinking') unless calls(ext, %w[inherit! use_native_modules! use_react_native!]).empty?
  normalize = lambda { |v| v == 'use_frameworks!' ? 'use_frameworks! :linkage => :dynamic' : v }
  refuse('Match the existing NSE linkage to the host') unless normalize.call(frameworks(ext)) == normalize.call(mode)
end

hook = nil
hooks = calls(tree, ['post_install'])
unless hooks.empty?
  stmt = (root + body).find { |s| s[0] == :method_add_block && arguments(s[1], 'post_install') == [] }
  block = stmt && stmt[2]
  param = block && block.dig(1, 1)
  unless hooks.size == 1 && block && block[0] == :do_block && param && param[0] == :params &&
      param[1] && param[1].size == 1 && param[1][0][0] == :@ident && param.drop(2).compact.empty? &&
      block[2].drop(2).compact.empty? && source.lines[block.last - 1].match?(/^\s*end\s*(#.*)?$/)
    refuse('Expected one post_install do |installer| block with a separate closing end')
  end
  check_flow(block[2])
  hook = {start: hooks.first[2][0], end: block.last, parameter: param[1][0][1]}
end
puts JSON.generate(existing: !!ext, frameworks: mode, hook: hook)
`;

export function inspectPodfile(contents: string, targetName: string, hostName = ''): PodfileLayout {
  let result: PodfileLayout & { error?: string };
  try {
    result = JSON.parse(
      execFileSync('ruby', ['-e', INSPECT, '--', targetName, hostName], {
        input: contents,
        encoding: 'utf8',
        timeout: 10_000,
      }),
    );
  } catch {
    throw new Error(
      'Cannot inspect Podfile with Ruby (Ripper). Check Ruby and Podfile syntax or configure the NSE manually.',
    );
  }
  if (result.error) {
    throw new Error(
      `${result.error}. Use the manual CocoaPods migration in docs/fcm-mode.mdx. No files written.`,
    );
  }
  return result;
}
