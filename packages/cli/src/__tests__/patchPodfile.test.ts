import { getPatchedPodfile, patchPodfileForNotifyKitNse } from '../lib/patchPodfile';

const RNFB_POST_INSTALL_MARKER =
  'NotifyKitNSE: avoid an Xcode build cycle between the embedded app extension';
const RNFB_INFO_PLIST_INPUT_PATH = '$(BUILT_PRODUCTS_DIR)/$(INFOPLIST_PATH)';

const BASIC_PODFILE = `platform :ios, '15.1'

target 'MyApp' do
  use_react_native!
end
`;

const PODFILE_WITH_POST_INSTALL = `platform :ios, '15.1'

target 'MyApp' do
  use_react_native!

  post_install do |installer|
    react_native_post_install(installer)
  end
end
`;

const PODFILE_WITH_NESTED_DO = `platform :ios, '15.1'

target 'MyApp' do
  use_react_native!

  post_install do |installer|
    installer.pods_project.targets.each do |target|
      puts target.name
    end
  end
end
`;

const PODFILE_WITH_POST_INSTALL_IF = `platform :ios, '15.1'

target 'MyApp' do
  use_react_native!

  post_install do |installer|
    if ENV['CI']
      puts 'CI'
    end

    react_native_post_install(installer)
  end
end
`;

const PODFILE_WITH_NESTED_DO_AND_IF = `platform :ios, '15.1'

target 'MyApp' do
  use_react_native!

  post_install do |installer|
    installer.pods_project.targets.each do |target|
      if target.name == 'Foo'
        puts target.name
      end
    end

    react_native_post_install(installer)
  end
end
`;

const PODFILE_WITH_POST_INSTALL_BEGIN = `platform :ios, '15.1'

target 'MyApp' do
  use_react_native!

  post_install do |installer|
    begin
      puts 'configure'
    rescue StandardError
      puts 'ignored'
    end

    react_native_post_install(installer)
  end
end
`;

function countOccurrences(content: string, needle: string): number {
  return content.split(needle).length - 1;
}

describe('patchPodfile', () => {
  it('returns a structured result when the pure patcher changes a basic Podfile', () => {
    const result = patchPodfileForNotifyKitNse(BASIC_PODFILE, {
      targetName: 'NotifyKitNSE',
    });

    expect(result.didChange).toBe(true);
    expect(result.contents).toContain("target 'NotifyKitNSE' do");
    expect(result.contents).not.toContain('inherit!');
    expect(result.contents).toContain(
      "pod 'RNNotifeeCore', :path => '../node_modules/react-native-notify-kit'",
    );
    expect(result.contents).toContain(RNFB_POST_INSTALL_MARKER);
  });

  it('returns unchanged contents when the pure patcher receives an already patched Podfile', () => {
    const first = patchPodfileForNotifyKitNse(BASIC_PODFILE, {
      targetName: 'NotifyKitNSE',
    });
    const second = patchPodfileForNotifyKitNse(first.contents, {
      targetName: 'NotifyKitNSE',
    });

    expect(first.didChange).toBe(true);
    expect(second.didChange).toBe(false);
    expect(second.contents).toBe(first.contents);
  });

  it('keeps the legacy getPatchedPodfile string-or-null contract', () => {
    const patched = getPatchedPodfile(BASIC_PODFILE, 'NotifyKitNSE');
    expect(typeof patched).toBe('string');

    const second = getPatchedPodfile(patched!, 'NotifyKitNSE');
    expect(second).toBeNull();
  });

  it('uses the existing default package path for RNNotifeeCore', () => {
    const result = patchPodfileForNotifyKitNse(BASIC_PODFILE, {
      targetName: 'NotifyKitNSE',
    });

    expect(result.contents).toContain(
      "pod 'RNNotifeeCore', :path => '../node_modules/react-native-notify-kit'",
    );
  });

  it('uses a custom package path for RNNotifeeCore when provided', () => {
    const result = patchPodfileForNotifyKitNse(BASIC_PODFILE, {
      targetName: 'NotifyKitNSE',
      packagePathFromIos: '../../node_modules/react-native-notify-kit',
    });

    expect(result.didChange).toBe(true);
    expect(result.contents).toContain(
      "pod 'RNNotifeeCore', :path => '../../node_modules/react-native-notify-kit'",
    );
    expect(result.contents).not.toContain(
      "pod 'RNNotifeeCore', :path => '../node_modules/react-native-notify-kit'",
    );
  });

  it('keeps the RNFirebase workaround idempotent through the pure patcher', () => {
    const first = patchPodfileForNotifyKitNse(PODFILE_WITH_POST_INSTALL, {
      targetName: 'NotifyKitNSE',
    });
    const second = patchPodfileForNotifyKitNse(first.contents, {
      targetName: 'NotifyKitNSE',
    });

    expect(first.didChange).toBe(true);
    expect(second.didChange).toBe(false);
    expect(second.contents).toBe(first.contents);
    expect(countOccurrences(first.contents, RNFB_POST_INSTALL_MARKER)).toBe(1);
    expect(countOccurrences(first.contents, 'post_install do |installer|')).toBe(1);
  });

  it('adds a sibling of the main app target and adds post_install when absent', () => {
    const result = getPatchedPodfile(BASIC_PODFILE, 'NotifyKitNSE');
    expect(result).not.toBeNull();
    expect(result).toContain("target 'NotifyKitNSE' do");
    expect(result).not.toContain('inherit!');
    expect(result).toContain("pod 'RNNotifeeCore'");
    expect(result).toContain('post_install do |installer|');
    expect(result).toContain(RNFB_POST_INSTALL_MARKER);
    expect(result).toContain(`rnfb_info_plist_input_path = '${RNFB_INFO_PLIST_INPUT_PATH}'`);
    expect(result).toContain('script_phase[:input_files].delete(rnfb_info_plist_input_path)');
    expect(result).toContain('phase.input_paths.delete(rnfb_info_plist_input_path)');
    expect(result).toContain("  use_react_native!\nend\n\ntarget 'NotifyKitNSE' do");
    const nseIndex = result!.indexOf("target 'NotifyKitNSE'");
    const postInstallIndex = result!.indexOf('post_install do |installer|');
    expect(nseIndex).toBeLessThan(postInstallIndex);
  });

  it('preserves an existing post_install hook and inserts the RNFB patch inside it', () => {
    const result = getPatchedPodfile(PODFILE_WITH_POST_INSTALL, 'NotifyKitNSE');
    expect(result).not.toBeNull();
    expect(result).toContain("target 'NotifyKitNSE' do");
    expect(result).toContain('react_native_post_install(installer)');
    expect(result).toContain(`${RNFB_POST_INSTALL_MARKER}`);
    expect(countOccurrences(result!, 'post_install do |installer|')).toBe(1);
    expect(result!.indexOf('react_native_post_install(installer)')).toBeLessThan(
      result!.indexOf(RNFB_POST_INSTALL_MARKER),
    );
  });

  it('inserts the RNFB patch outside an internal if/end block in post_install', () => {
    const result = getPatchedPodfile(PODFILE_WITH_POST_INSTALL_IF, 'NotifyKitNSE');
    expect(result).not.toBeNull();
    expect(result).toContain("if ENV['CI']");
    expect(result).toContain('react_native_post_install(installer)');
    expect(countOccurrences(result!, 'post_install do |installer|')).toBe(1);

    const markerIndex = result!.indexOf(RNFB_POST_INSTALL_MARKER);
    const reactNativePostInstallIndex = result!.indexOf('react_native_post_install(installer)');
    const nseTargetIndex = result!.indexOf("target 'NotifyKitNSE' do");
    expect(markerIndex).toBeGreaterThan(reactNativePostInstallIndex);
    expect(nseTargetIndex).toBeGreaterThan(markerIndex);
  });

  it('inserts the RNFB patch after nested each do and if/end blocks', () => {
    const result = getPatchedPodfile(PODFILE_WITH_NESTED_DO_AND_IF, 'NotifyKitNSE');
    expect(result).not.toBeNull();
    expect(result).toContain('installer.pods_project.targets.each do |target|');
    expect(result).toContain("if target.name == 'Foo'");
    expect(result).toContain('react_native_post_install(installer)');

    const markerIndex = result!.indexOf(RNFB_POST_INSTALL_MARKER);
    const reactNativePostInstallIndex = result!.indexOf('react_native_post_install(installer)');
    const nseTargetIndex = result!.indexOf("target 'NotifyKitNSE' do");
    expect(markerIndex).toBeGreaterThan(reactNativePostInstallIndex);
    expect(nseTargetIndex).toBeGreaterThan(markerIndex);
  });

  it('is idempotent when run twice on a complex post_install hook', () => {
    const first = getPatchedPodfile(PODFILE_WITH_NESTED_DO_AND_IF, 'NotifyKitNSE');
    expect(first).not.toBeNull();

    const second = getPatchedPodfile(first!, 'NotifyKitNSE');
    expect(second).toBeNull();
    expect(countOccurrences(first!, RNFB_POST_INSTALL_MARKER)).toBe(1);
    expect(countOccurrences(first!, "target 'NotifyKitNSE' do")).toBe(1);
    expect(countOccurrences(first!, 'post_install do |installer|')).toBe(1);
    expect(first!.trim().endsWith('end')).toBe(true);
  });

  it('handles begin/end blocks inside post_install', () => {
    const result = getPatchedPodfile(PODFILE_WITH_POST_INSTALL_BEGIN, 'NotifyKitNSE');
    expect(result).not.toBeNull();
    expect(result).toContain('begin');
    expect(result).toContain('rescue StandardError');

    const markerIndex = result!.indexOf(RNFB_POST_INSTALL_MARKER);
    const reactNativePostInstallIndex = result!.indexOf('react_native_post_install(installer)');
    const nseTargetIndex = result!.indexOf("target 'NotifyKitNSE' do");
    expect(markerIndex).toBeGreaterThan(reactNativePostInstallIndex);
    expect(nseTargetIndex).toBeGreaterThan(markerIndex);
  });

  it('keeps a configured sibling and adds the missing RNFB hook', () => {
    const podfileWithNse =
      BASIC_PODFILE +
      "target 'NotifyKitNSE' do\n  pod 'RNNotifeeCore', :path => '../custom'\n  pod 'Images'\nend\n";
    const result = getPatchedPodfile(podfileWithNse, 'NotifyKitNSE');
    expect(result).not.toBeNull();
    expect(result).toContain("pod 'RNNotifeeCore', :path => '../custom'\n  pod 'Images'");
    expect(result).toContain(RNFB_POST_INSTALL_MARKER);
  });

  it('is idempotent when run twice', () => {
    const first = getPatchedPodfile(BASIC_PODFILE, 'NotifyKitNSE');
    expect(first).not.toBeNull();

    const second = getPatchedPodfile(first!, 'NotifyKitNSE');
    expect(second).toBeNull();
    expect(countOccurrences(first!, "target 'NotifyKitNSE' do")).toBe(1);
    expect(countOccurrences(first!, RNFB_POST_INSTALL_MARKER)).toBe(1);
  });

  it('handles nested do blocks (post_install with .each do)', () => {
    const result = getPatchedPodfile(PODFILE_WITH_NESTED_DO, 'NotifyKitNSE');
    expect(result).not.toBeNull();
    expect(result).toContain("target 'NotifyKitNSE' do");
    expect(result).toContain(RNFB_POST_INSTALL_MARKER);
    expect(result!.trim().endsWith('end')).toBe(true);
  });

  it('handles custom target name', () => {
    const result = getPatchedPodfile(BASIC_PODFILE, 'MyCustomNSE');
    expect(result).toContain("target 'MyCustomNSE' do");
  });

  it('H1: does NOT match commented-out target as existing (false idempotency)', () => {
    const podfileWithComment = BASIC_PODFILE.replace(
      'end',
      "  # target 'NotifyKitNSE' do\n  # end\nend",
    );
    const result = getPatchedPodfile(podfileWithComment, 'NotifyKitNSE');
    expect(result).not.toBeNull();
    expect(result).toContain("target 'NotifyKitNSE' do");
  });

  it.each([
    ['use_frameworks!', 'use_frameworks!'],
    ['use_frameworks! true', 'use_frameworks!'],
    ['use_frameworks! false', 'use_frameworks! false'],
    ['use_frameworks! :linkage => :static', 'use_frameworks! :linkage => :static'],
    ['use_frameworks!(linkage: :dynamic)', 'use_frameworks! :linkage => :dynamic'],
  ])('matches host-local %s, leaving app dependencies alone', (directive, expected) => {
    const host = `  target("MyApp") do
    ${directive} # only the host
    pod 'Other'
    use_react_native!
  end
`;
    const result = getPatchedPodfile(host, 'RichPush')!;
    expect(result).toContain(host + `\ntarget 'RichPush' do\n  ${expected}\n  pod 'RNNotifeeCore'`);
    expect(countOccurrences(result, "pod 'Other'")).toBe(1);
    expect(getPatchedPodfile(result, 'RichPush')).toBeNull();
  });

  it('keeps global conditional linkage live, ignoring Ruby strings and comments', () => {
    const input = `# header
$NotifeeExtension = true
puts "target 'NotifyKitNSE' do"
# use_frameworks!
linkage = ENV['USE_FRAMEWORKS']
use_frameworks! :linkage => linkage.to_sym if linkage
${BASIC_PODFILE}`;
    const output = getPatchedPodfile(input, 'NotifyKitNSE')!;
    expect(output.startsWith(input + "\ntarget 'NotifyKitNSE' do\n  pod ")).toBe(true);
    expect(countOccurrences(output, 'linkage.to_sym')).toBe(1);
    expect(getPatchedPodfile(output, 'NotifyKitNSE')).toBeNull();
  });

  it.each([
    '',
    "abstract_target 'Common' do\n" + BASIC_PODFILE + 'end',
    BASIC_PODFILE + "target 'Second' do\nend",
    BASIC_PODFILE + "target 'NotifyKitNSE' do\nend",
    BASIC_PODFILE.replace("'MyApp'", 'host'),
    BASIC_PODFILE.replace('use_react_native!', 'use_frameworks! :linkage => local_mode'),
    BASIC_PODFILE.replace('use_react_native!', "use_frameworks! if ENV['LOCAL']"),
    BASIC_PODFILE.replace(
      'use_react_native!',
      "target 'NotifyKitNSE' do\n inherit! :search_paths\nend",
    ),
    BASIC_PODFILE + '__END__\n',
    BASIC_PODFILE + 'post_install { |i| puts i }',
    "pod 'Shared'\n" + BASIC_PODFILE,
  ])('refuses unsafe input %s', input => {
    expect(() => getPatchedPodfile(input, 'NotifyKitNSE')).toThrow(/manual/i);
  });

  it.each([
    "method(:pod).call('Shared')\n" + BASIC_PODFILE,
    'alias link use_frameworks!\n' + BASIC_PODFILE,
    'return\n' + BASIC_PODFILE,
    BASIC_PODFILE.replace('use_react_native!', 'method(:use_frameworks!).call'),
    'next if skip_all\n' + BASIC_PODFILE,
    BASIC_PODFILE.replace('use_react_native!', "next if ENV['SKIP']\n  use_frameworks!"),
    BASIC_PODFILE.replace('use_react_native!', 'break if skip\n  use_frameworks!'),
    BASIC_PODFILE + 'post_install do |ctx|\n  next if skip\nend\n',
    ...[
      "next if skip\n  pod 'RNNotifeeCore', path: '../kit'",
      "pod 'RNNotifeeCore', path: '   '",
      "pod 'RNNotifeeCore', path: '../kit', **opts",
      "pod 'RNNotifeeCore', path: '../kit', configurations: ['Debug']",
      "pod 'RNNotifeeCore', path: '../kit'\n  pod 'RNNotifeeCore/Core', path: '../other'",
      "pod 'RNNotifeeCore', :path => unknown",
      "pod 'RNNotifeeCore', :path => '../kit'\n  pod 'RNNotifee'",
      "pod 'RNNotifeeCore', :path => '../kit'\n  pod 'RNNotifeeCore' if enabled",
      "use_frameworks!\n  pod 'RNNotifeeCore', :path => '../kit'",
    ].map(pods => BASIC_PODFILE + `target 'Push' do\n  ${pods}\nend\n`),
  ])('refuses indirect linkage and incompatible existing targets %s', input => {
    expect(() => getPatchedPodfile(input, 'Push')).toThrow(/manual/i);
  });

  it.each(["../Jack's kit", '../kit\\folder'])('round-trips an escaped path %s', path => {
    const options = { targetName: 'Push', packagePathFromIos: path };
    const first = patchPodfileForNotifyKitNse(BASIC_PODFILE, options);
    expect(first.contents).toContain(":path => '" + path.replace(/['\\]/g, '\\$&') + "'");
    expect(patchPodfileForNotifyKitNse(first.contents, options)).toEqual({
      contents: first.contents,
      didChange: false,
    });
  });

  it.each([
    'use_frameworks!({:linkage => :static})',
    'mode = :static\n  use_frameworks! :linkage => mode',
  ])('resolves a literal mode without copying expressions: %s', command => {
    const input = BASIC_PODFILE.replace('use_react_native!', command);
    const output = getPatchedPodfile(input, 'Push')!;
    expect(output).toContain("target 'Push' do\n  use_frameworks! :linkage => :static\n");
    expect(getPatchedPodfile(output, 'Push')).toBeNull();
  });

  it('rejects late and conditional flags before adding a target', () => {
    for (const input of [
      BASIC_PODFILE + '$NotifeeExtension = true',
      '$NotifeeExtension = true if enabled\n' + BASIC_PODFILE,
    ]) {
      expect(() => getPatchedPodfile(input, 'NotifyKitNSE')).toThrow(/before autolinking/);
    }
  });

  it('keeps the workaround outside multiline Ruby control flow in the host hook', () => {
    const input =
      BASIC_PODFILE +
      `post_install do |ctx|
  value = if ENV['CI']
    'end'
  end
  puts value
end
`;
    const output = getPatchedPodfile(input, 'NotifyKitNSE')!;
    expect(output.indexOf(RNFB_POST_INSTALL_MARKER)).toBeGreaterThan(output.indexOf('puts value'));
    expect(output).toContain('ctx.aggregate_targets.each');
    expect(getPatchedPodfile(output, 'NotifyKitNSE')).toBeNull();
  });

  it('generates RNFB-safe logic when React Native Firebase is absent', () => {
    const result = getPatchedPodfile(BASIC_PODFILE, 'NotifyKitNSE');
    expect(result).toContain('next unless rnfb_phase_names.include?(script_phase[:name])');
    expect(result).toContain('next unless script_phase[:input_files]');
    expect(result).toContain('next unless rnfb_phase_names.include?(phase.name)');
    expect(result).toContain('next unless phase.input_paths');
    expect(result).toContain(`rnfb_info_plist_input_path = '${RNFB_INFO_PLIST_INPUT_PATH}'`);
  });

  it('rejects invalid Ruby', () => {
    // A Podfile where ^target matches but the closing `end` is missing.
    const brokenPodfile = `platform :ios, '15.1'

target 'MyApp' do
  pod 'React', :path => '../node_modules/react-native'
`;
    expect(() => getPatchedPodfile(brokenPodfile, 'NotifyKitNSE')).toThrow(/syntax/i);
  });
});
