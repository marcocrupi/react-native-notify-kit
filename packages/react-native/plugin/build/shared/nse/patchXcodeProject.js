'use strict';
Object.defineProperty(exports, '__esModule', { value: true });
exports.patchXcodeProjectForNotifyKitNse = patchXcodeProjectForNotifyKitNse;
exports.inspectNseProject = inspectNseProject;
const crypto = require('crypto');
const initNseCore_1 = require('./initNseCore');
function patchXcodeProjectForNotifyKitNse(proj, options) {
  const {
    targetName,
    bundleIdentifier,
    parentTargetName,
    deploymentTarget = '15.1',
    marketingVersion = initNseCore_1.DEFAULT_NSE_MARKETING_VERSION,
    currentProjectVersion = initNseCore_1.DEFAULT_NSE_CURRENT_PROJECT_VERSION,
  } = options;
  const warnings = [];
  const existingTargetUuid = inspectNseProject(
    proj,
    targetName,
    parentTargetName,
    bundleIdentifier,
  );
  if (existingTargetUuid) {
    // Only the app version and build number track Expo on subsequent runs.
    let didChange = false;
    for (const settings of getTargetBuildSettings(proj, existingTargetUuid, targetName)) {
      didChange = setBuildSetting(settings, 'MARKETING_VERSION', marketingVersion) || didChange;
      didChange =
        setBuildSetting(settings, 'CURRENT_PROJECT_VERSION', currentProjectVersion) || didChange;
    }
    if (!didChange) {
      return { didChange: false, warnings };
    }
    return {
      didChange: true,
      targetUuid: existingTargetUuid,
      hostTargetUuid: findHostTarget(proj, parentTargetName) ?? undefined,
      warnings,
    };
  }
  const objects = proj.hash.project.objects;
  const previousPhases = new Set(Object.keys(objects.PBXCopyFilesBuildPhase ?? {}));
  const target = proj.addTarget(targetName, 'app_extension', targetName);
  if (!target || !target.uuid) {
    throw new Error(`xcode library failed to create target '${targetName}'`);
  }
  const targetUuid = target.uuid;
  const productUuid = getTargetProductUuid(target);
  if (!productUuid) throw new Error('Missing NSE product reference.');
  const product = objects.PBXFileReference[productUuid];
  delete product.fileEncoding;
  delete product.lastKnownFileType;
  // node-xcode creates a PlugIns phase but may append to the first phase
  // named Copy Files anywhere in the project. Move only our new product.
  const phases = objects.PBXCopyFilesBuildPhase;
  const destinations = Object.keys(phases).filter(
    id => !previousPhases.has(id) && String(phases[id].dstSubfolderSpec) === '13',
  );
  const copies = productCopies(proj, productUuid);
  if (destinations.length !== 1 || copies.length !== 1) {
    throw new Error('Cannot identify a unique embed phase for the new NSE.');
  }
  const { phaseId, index } = copies[0];
  if (phaseId !== destinations[0]) {
    const [file] = phases[phaseId].files.splice(index, 1);
    phases[destinations[0]].files.push(file);
  }
  proj.addBuildPhase([], 'PBXSourcesBuildPhase', 'Sources', targetUuid);
  proj.addBuildPhase([], 'PBXFrameworksBuildPhase', 'Frameworks', targetUuid);
  proj.addBuildPhase([], 'PBXResourcesBuildPhase', 'Resources', targetUuid);
  const group = proj.addPbxGroup([], targetName, targetName);
  proj.addSourceFile(
    `${targetName}/NotificationService.swift`,
    {
      target: targetUuid,
    },
    group.uuid,
  );
  const hostUuid = findHostTarget(proj, parentTargetName);
  if (hostUuid) {
    addTargetDependencyManual(proj, hostUuid, targetUuid, targetName);
    stripRnfbInfoPlistInputPath(proj, hostUuid);
  }
  // Expo applies its device family to every existing target. Match the host
  // on creation as well, so the first incremental prebuild is a no-op.
  const family = hostUuid
    ? getTargetBuildSettings(proj, hostUuid, parentTargetName ?? '')[0]?.TARGETED_DEVICE_FAMILY
    : undefined;
  setBuildSettings(
    proj,
    targetUuid,
    targetName,
    bundleIdentifier,
    deploymentTarget,
    marketingVersion,
    currentProjectVersion,
    family,
  );
  return {
    didChange: true,
    targetUuid,
    productUuid,
    hostTargetUuid: hostUuid ?? undefined,
    warnings,
  };
}
// xcode.addTarget embeds in the first application. Refuse ambiguous projects
// before adding anything or adopting a same-name host or unrelated extension.
function inspectNseProject(proj, targetName, parentTargetName, bundleIdentifier) {
  const objects = proj.hash.project.objects;
  const targets = Object.entries(proj.pbxNativeTargetSection()).filter(
    ([, target]) => typeof target === 'object',
  );
  const matches = targets.filter(([, t]) => String(t.name).replace(/"/g, '') === targetName);
  const apps = targets.filter(
    ([, t]) => String(t.productType).replace(/"/g, '') === 'com.apple.product-type.application',
  );
  const hostId = findHostTarget(proj, parentTargetName);
  if (
    !hostId ||
    apps.length !== 1 ||
    apps[0][0] !== hostId ||
    (!matches.length && proj.getFirstTarget().uuid !== hostId) ||
    targets.some(([, t]) => {
      const name = String(t.name).replace(/"/g, '');
      return name !== targetName && name.toLowerCase() === targetName.toLowerCase();
    }) ||
    matches.length > 1 ||
    matches[0]?.[0] === hostId
  ) {
    throw new Error(
      'Failed to link NotifyKit NSE target. Check for an ambiguous host or a target name collision.',
    );
  }
  if (bundleIdentifier) {
    for (const [id, other] of targets) {
      if (id === matches[0]?.[0]) continue;
      const list = objects.XCConfigurationList[other.buildConfigurationList];
      for (const { value } of list?.buildConfigurations ?? []) {
        const settings = objects.XCBuildConfiguration?.[value]?.buildSettings;
        if (String(settings?.PRODUCT_BUNDLE_IDENTIFIER).replace(/"/g, '') === bundleIdentifier) {
          throw new Error(
            'Another target already uses the NSE bundle identifier. Review it manually.',
          );
        }
      }
    }
  }
  if (!matches.length) return null;
  const [uuid, target] = matches[0];
  if (
    Array.isArray(target.packageProductDependencies) &&
    target.packageProductDependencies.some(
      ref =>
        ref.comment === 'RNNotifeeCore' ||
        objects.XCSwiftPackageProductDependency?.[ref.value]?.productName === 'RNNotifeeCore',
    )
  ) {
    throw new Error('The NSE already uses RNNotifeeCore via SwiftPM. Keep its ownership manual.');
  }
  const host = objects.PBXNativeTarget[hostId];
  const deps = host.dependencies.filter(
    ({ value }) => objects.PBXTargetDependency?.[value]?.target === uuid,
  );
  const embeds = productCopies(proj, target.productReference);
  if (
    String(target.productType).replace(/"/g, '') !== 'com.apple.product-type.app-extension' ||
    !target.productReference ||
    deps.length !== 1 ||
    embeds.length !== 1 ||
    String(objects.PBXCopyFilesBuildPhase[embeds[0].phaseId].dstSubfolderSpec) !== '13' ||
    host.buildPhases.filter(({ value }) => value === embeds[0].phaseId).length !== 1 ||
    !objects.XCConfigurationList[target.buildConfigurationList]?.buildConfigurations?.length
  ) {
    throw new Error(
      'Review the existing NSE manually. Expected an app extension with one host dependency and one embed phase.',
    );
  }
  if (bundleIdentifier) {
    const configs = objects.XCConfigurationList[target.buildConfigurationList].buildConfigurations;
    for (const { value } of configs) {
      const settings = objects.XCBuildConfiguration?.[value]?.buildSettings;
      if (String(settings?.PRODUCT_BUNDLE_IDENTIFIER).replace(/"/g, '') !== bundleIdentifier) {
        throw new Error('Review the existing NSE bundle identifier manually before prebuilding.');
      }
    }
  }
  return uuid;
}
function findHostTarget(proj, parentTargetName) {
  if (parentTargetName) {
    return findTargetByName(proj, parentTargetName);
  }
  const targets = proj.pbxNativeTargetSection();
  for (const [key, value] of Object.entries(targets)) {
    if (typeof value !== 'object' || key.endsWith('_comment')) continue;
    const target = value;
    const productType = String(target.productType ?? '');
    if (productType.includes('application')) {
      return key;
    }
  }
  return null;
}
function findTargetByName(proj, name) {
  const targets = proj.pbxNativeTargetSection();
  for (const [key, value] of Object.entries(targets)) {
    if (typeof value !== 'object') continue;
    const target = value;
    const targetName = String(target.name ?? '').replace(/"/g, '');
    if (targetName === name) {
      return key;
    }
  }
  return null;
}
function getTargetProductUuid(target) {
  const productReference = target.pbxNativeTarget?.productReference;
  return typeof productReference === 'string' ? productReference : undefined;
}
function setBuildSettings(
  proj,
  targetUuid,
  targetName,
  bundleId,
  deploymentTarget,
  marketingVersion,
  currentProjectVersion,
  family = `"1,2"`,
) {
  let didChange = false;
  for (const settings of getTargetBuildSettings(proj, targetUuid, targetName)) {
    didChange =
      setBuildSetting(settings, 'INFOPLIST_FILE', `"${targetName}/Info.plist"`) || didChange;
    didChange =
      setBuildSetting(settings, 'PRODUCT_BUNDLE_IDENTIFIER', `"${bundleId}"`) || didChange;
    didChange = setBuildSetting(settings, 'TARGETED_DEVICE_FAMILY', family) || didChange;
    didChange =
      setBuildSetting(settings, 'IPHONEOS_DEPLOYMENT_TARGET', deploymentTarget) || didChange;
    didChange = setBuildSetting(settings, 'MARKETING_VERSION', marketingVersion) || didChange;
    didChange =
      setBuildSetting(settings, 'CURRENT_PROJECT_VERSION', currentProjectVersion) || didChange;
    didChange = setBuildSetting(settings, 'SWIFT_VERSION', '5.0') || didChange;
    didChange =
      setBuildSetting(
        settings,
        'CODE_SIGN_ENTITLEMENTS',
        `"${targetName}/${targetName}.entitlements"`,
      ) || didChange;
    didChange = setBuildSetting(settings, 'GENERATE_INFOPLIST_FILE', 'NO') || didChange;
  }
  return didChange;
}
function getTargetBuildSettings(proj, targetUuid, targetName) {
  const target = proj.pbxNativeTargetSection()[targetUuid];
  const buildConfigurationListUuid = target?.buildConfigurationList;
  const configs = proj.pbxXCBuildConfigurationSection();
  const settingsByConfigurationList = getBuildSettingsFromConfigurationList(
    proj,
    typeof buildConfigurationListUuid === 'string' ? buildConfigurationListUuid : undefined,
    configs,
  );
  if (settingsByConfigurationList.length > 0) {
    return settingsByConfigurationList;
  }
  return Object.entries(configs)
    .filter(([, value]) => typeof value === 'object' && value !== null)
    .map(([, value]) => value)
    .filter(config => {
      const settings = config.buildSettings;
      return settings?.PRODUCT_NAME === `"${targetName}"`;
    })
    .map(config => config.buildSettings);
}
function getBuildSettingsFromConfigurationList(proj, buildConfigurationListUuid, configs) {
  if (!buildConfigurationListUuid) {
    return [];
  }
  const configurationLists = proj.hash.project.objects.XCConfigurationList;
  const configurationList = configurationLists?.[buildConfigurationListUuid];
  const buildConfigurations = Array.isArray(configurationList?.buildConfigurations)
    ? configurationList.buildConfigurations
    : [];
  return buildConfigurations
    .map(ref => ref?.value)
    .filter(uuid => typeof uuid === 'string')
    .map(uuid => configs[uuid])
    .filter(config => typeof config === 'object' && config !== null)
    .map(config => {
      if (typeof config.buildSettings !== 'object' || config.buildSettings === null) {
        config.buildSettings = {};
      }
      return config.buildSettings;
    });
}
function setBuildSetting(settings, key, value) {
  if (settings[key] === value) {
    return false;
  }
  settings[key] = value;
  return true;
}
function productCopies(proj, product) {
  const objects = proj.hash.project.objects;
  const phases = objects.PBXCopyFilesBuildPhase ?? {};
  const copies = [];
  for (const phaseId of Object.keys(phases)) {
    phases[phaseId].files?.forEach(({ value }, index) => {
      if (objects.PBXBuildFile[value]?.fileRef === product) copies.push({ phaseId, index });
    });
  }
  return copies;
}
function genUuid() {
  return crypto.randomBytes(12).toString('hex').toUpperCase().slice(0, 24);
}
function addTargetDependencyManual(proj, hostUuid, extensionUuid, extensionName) {
  const objects = proj.hash.project.objects;
  // node-xcode wires this edge itself when the dependency sections exist.
  const hostTarget = objects.PBXNativeTarget[hostUuid];
  if (
    hostTarget.dependencies.some(
      ({ value }) => objects.PBXTargetDependency?.[value]?.target === extensionUuid,
    )
  )
    return;
  const proxyUuid = genUuid();
  const depUuid = genUuid();
  const rootObject = proj.hash.project.rootObject;
  if (!objects.PBXContainerItemProxy) objects.PBXContainerItemProxy = {};
  objects.PBXContainerItemProxy[proxyUuid] = {
    isa: 'PBXContainerItemProxy',
    containerPortal: rootObject,
    proxyType: 1,
    remoteGlobalIDString: extensionUuid,
    remoteInfo: `"${extensionName}"`,
  };
  objects.PBXContainerItemProxy[`${proxyUuid}_comment`] = 'PBXContainerItemProxy';
  if (!objects.PBXTargetDependency) objects.PBXTargetDependency = {};
  objects.PBXTargetDependency[depUuid] = {
    isa: 'PBXTargetDependency',
    target: extensionUuid,
    targetProxy: proxyUuid,
  };
  objects.PBXTargetDependency[`${depUuid}_comment`] = 'PBXTargetDependency';
  hostTarget.dependencies.push({ value: depUuid, comment: 'PBXTargetDependency' });
}
function stripRnfbInfoPlistInputPath(proj, hostUuid) {
  const objects = proj.hash.project.objects;
  const hostTarget = objects.PBXNativeTarget?.[hostUuid];
  const shellPhases = objects.PBXShellScriptBuildPhase;
  if (!hostTarget || !Array.isArray(hostTarget.buildPhases) || !shellPhases) {
    return;
  }
  for (const phaseRef of hostTarget.buildPhases) {
    const phaseUuid = phaseRef?.value;
    if (!phaseUuid) continue;
    const phase = shellPhases[phaseUuid];
    if (!phase) continue;
    const phaseName = String(phase.name ?? '').replace(/"/g, '');
    if (phaseName !== '[CP-User] [RNFB] Core Configuration') {
      continue;
    }
    const inputPaths = Array.isArray(phase.inputPaths) ? phase.inputPaths : [];
    const filteredInputPaths = inputPaths.filter(
      entry => String(entry) !== '"$(BUILT_PRODUCTS_DIR)/$(INFOPLIST_PATH)"',
    );
    if (filteredInputPaths.length > 0) {
      phase.inputPaths = filteredInputPaths;
    } else {
      delete phase.inputPaths;
    }
  }
}
