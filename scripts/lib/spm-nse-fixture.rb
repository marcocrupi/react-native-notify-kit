# frozen_string_literal: true

# Builds Xcode fixtures for scripts/test-ios-spm-nse.sh. Requires the xcodeproj
# gem that ships with CocoaPods.
#
#   create <dir> <swift|objc> <local|remote> <path-or-url> [exact-version]
#     Writes <dir>/Host.xcodeproj: an app that embeds a NotifyKitNSE
#     Notification Service Extension. Only the extension links RNNotifeeCore.
#   attach <project.xcodeproj> <nse-target> <local|remote> <path-or-url> [exact-version]
#     Links the RNNotifeeCore product into an existing extension target.

require 'fileutils'
require 'xcodeproj'

PRODUCT = 'RNNotifeeCore'
DEPLOYMENT_TARGET = '15.1'

SWIFT_SERVICE = <<~SWIFT
  import RNNotifeeCore
  import UserNotifications

  class NotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var bestAttemptContent: UNMutableNotificationContent?

    override func didReceive(
      _ request: UNNotificationRequest,
      withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
      self.contentHandler = contentHandler
      guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
        contentHandler(request.content)
        return
      }
      bestAttemptContent = content
      NotifeeExtensionHelper.populateNotificationContent(
        request,
        with: content,
        withContentHandler: contentHandler
      )
    }

    override func serviceExtensionTimeWillExpire() {
      if let contentHandler = contentHandler, let content = bestAttemptContent {
        contentHandler(content)
      }
    }
  }
SWIFT

OBJC_HEADER = <<~OBJC
  #import <UserNotifications/UserNotifications.h>

  @interface NotificationService : UNNotificationServiceExtension
  @end
OBJC

OBJC_SERVICE = <<~OBJC
  #import "NotificationService.h"
  @import RNNotifeeCore;

  @interface NotificationService ()
  @property(nonatomic, strong) void (^contentHandler)(UNNotificationContent *contentToDeliver);
  @property(nonatomic, strong) UNMutableNotificationContent *bestAttemptContent;
  @end

  @implementation NotificationService

  - (void)didReceiveNotificationRequest:(UNNotificationRequest *)request
                     withContentHandler:(void (^)(UNNotificationContent *_Nonnull))contentHandler {
    self.contentHandler = contentHandler;
    self.bestAttemptContent = [request.content mutableCopy];
    [NotifeeExtensionHelper populateNotificationContent:request
                                            withContent:self.bestAttemptContent
                                     withContentHandler:contentHandler];
  }

  - (void)serviceExtensionTimeWillExpire {
    self.contentHandler(self.bestAttemptContent);
  }

  @end
OBJC

HOST_APP = <<~SWIFT
  import UIKit

  @main
  class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
  }
SWIFT

def nse_info_plist(principal_class)
  <<~PLIST
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
      <key>CFBundleDevelopmentRegion</key>
      <string>$(DEVELOPMENT_LANGUAGE)</string>
      <key>CFBundleDisplayName</key>
      <string>NotifyKitNSE</string>
      <key>CFBundleExecutable</key>
      <string>$(EXECUTABLE_NAME)</string>
      <key>CFBundleIdentifier</key>
      <string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
      <key>CFBundleInfoDictionaryVersion</key>
      <string>6.0</string>
      <key>CFBundleName</key>
      <string>$(PRODUCT_NAME)</string>
      <key>CFBundlePackageType</key>
      <string>$(PRODUCT_BUNDLE_PACKAGE_TYPE)</string>
      <key>CFBundleShortVersionString</key>
      <string>$(MARKETING_VERSION)</string>
      <key>CFBundleVersion</key>
      <string>$(CURRENT_PROJECT_VERSION)</string>
      <key>NSExtension</key>
      <dict>
        <key>NSExtensionPointIdentifier</key>
        <string>com.apple.usernotifications.service</string>
        <key>NSExtensionPrincipalClass</key>
        <string>#{principal_class}</string>
      </dict>
    </dict>
    </plist>
  PLIST
end

def package_reference(project, kind, location, version)
  reference =
    case kind
    when 'local'
      project.new(Xcodeproj::Project::Object::XCLocalSwiftPackageReference).tap do |ref|
        ref.relative_path = location
      end
    when 'remote'
      abort 'remote packages need an exact version' if version.to_s.empty?
      project.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference).tap do |ref|
        ref.repositoryURL = location
        ref.requirement = { 'kind' => 'exactVersion', 'version' => version }
      end
    else
      abort "unknown package kind #{kind}"
    end
  project.root_object.package_references << reference
  reference
end

def link_product(project, target, reference)
  dependency = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
  dependency.package = reference
  dependency.product_name = PRODUCT
  target.package_product_dependencies << dependency
  build_file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
  build_file.product_ref = dependency
  target.frameworks_build_phase.files << build_file
end

def configure(target, settings)
  target.build_configurations.each do |config|
    config.build_settings.merge!(
      'MARKETING_VERSION' => '1.0',
      'CURRENT_PROJECT_VERSION' => '1'
    ).merge!(settings)
  end
end

def write(path, contents)
  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, contents)
end

def save_scheme(project, target)
  scheme = Xcodeproj::XCScheme.new
  scheme.add_build_target(target)
  scheme.set_launch_target(target)
  scheme.save_as(project.path, target.name, true)
end

def create(dir, language, kind, location, version = nil)
  abort "unknown language #{language}" unless %w[swift objc].include?(language)
  FileUtils.mkdir_p(dir)
  project = Xcodeproj::Project.new(File.join(dir, 'Host.xcodeproj'))

  host = project.new_target(:application, 'Host', :ios, DEPLOYMENT_TARGET, nil, :swift)
  host_group = project.main_group.new_group('Host', 'Host')
  write(File.join(dir, 'Host/AppDelegate.swift'), HOST_APP)
  host.add_file_references([host_group.new_file('AppDelegate.swift')])
  configure(host,
            'PRODUCT_BUNDLE_IDENTIFIER' => 'com.example.notifykit.spmnse',
            'GENERATE_INFOPLIST_FILE' => 'YES',
            'INFOPLIST_KEY_UILaunchScreen_Generation' => 'YES',
            'INFOPLIST_KEY_UISupportedInterfaceOrientations' =>
              'UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown ' \
              'UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight',
            'SWIFT_VERSION' => '5.0',
            'TARGETED_DEVICE_FAMILY' => '1,2',
            'ENABLE_DEBUG_DYLIB' => 'NO')

  nse = project.new_target(:app_extension, 'NotifyKitNSE', :ios, DEPLOYMENT_TARGET, nil,
                           language == 'swift' ? :swift : :objc)
  nse_group = project.main_group.new_group('NotifyKitNSE', 'NotifyKitNSE')
  sources =
    if language == 'swift'
      write(File.join(dir, 'NotifyKitNSE/NotificationService.swift'), SWIFT_SERVICE)
      [nse_group.new_file('NotificationService.swift')]
    else
      write(File.join(dir, 'NotifyKitNSE/NotificationService.h'), OBJC_HEADER)
      write(File.join(dir, 'NotifyKitNSE/NotificationService.m'), OBJC_SERVICE)
      nse_group.new_file('NotificationService.h')
      [nse_group.new_file('NotificationService.m')]
    end
  nse.add_file_references(sources)
  principal = language == 'swift' ? '$(PRODUCT_MODULE_NAME).NotificationService' : 'NotificationService'
  write(File.join(dir, 'NotifyKitNSE/Info.plist'), nse_info_plist(principal))
  nse_group.new_file('Info.plist')
  configure(nse,
            'PRODUCT_BUNDLE_IDENTIFIER' => 'com.example.notifykit.spmnse.NotifyKitNSE',
            'INFOPLIST_FILE' => 'NotifyKitNSE/Info.plist',
            'APPLICATION_EXTENSION_API_ONLY' => 'YES',
            'CLANG_ENABLE_MODULES' => 'YES',
            'SWIFT_VERSION' => '5.0',
            'SKIP_INSTALL' => 'YES',
            'TARGETED_DEVICE_FAMILY' => '1,2',
            'ENABLE_DEBUG_DYLIB' => 'NO')

  embed = host.new_copy_files_build_phase('Embed Foundation Extensions')
  embed.symbol_dst_subfolder_spec = :plug_ins
  embed.add_file_reference(nse.product_reference, true).settings =
    { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
  host.add_dependency(nse)

  link_product(project, nse, package_reference(project, kind, location, version))
  project.save
  save_scheme(project, host)
end

def attach(project_path, target_name, kind, location, version = nil)
  project = Xcodeproj::Project.open(project_path)
  target = project.native_targets.find { |candidate| candidate.name == target_name }
  abort "#{project_path} has no #{target_name} target" unless target
  unless target.product_type == 'com.apple.product-type.app-extension'
    abort "#{target_name} is not an app extension"
  end
  if project.native_targets.any? { |t| t.package_product_dependencies.any? { |d| d.product_name == PRODUCT } }
    abort "#{PRODUCT} is already linked in #{project_path}"
  end
  link_product(project, target, package_reference(project, kind, location, version))
  project.save
end

command, *args = ARGV
case command
when 'create' then create(*args.first(5))
when 'attach' then attach(*args.first(5))
else abort 'usage: spm-nse-fixture.rb create|attach ...'
end
