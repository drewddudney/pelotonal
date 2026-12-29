#!/usr/bin/env ruby
# Keeps the lock build in RideCompanion.xcodeproj: the RideCompanionLock app target (the Pelotonal app plus Apple's
# Family Controls entitlement) and its three Screen Time extensions. The normal RideCompanion target, the one TestFlight
# archives use, is never changed here.
#
#   ruby phone/tools/lock-project.rb          create the targets if missing, then make RideCompanionLock compile every
#                                             file RideCompanion does (run it after adding a file to RideCompanion)
#   ruby phone/tools/lock-project.rb --check  change nothing; exit 1 if RideCompanionLock has fallen behind
#
# The project file is edited by inserting lines only (never re-sorted), so it merges cleanly with other work.
# Needs the xcodeproj gem (`gem install xcodeproj`).

require 'xcodeproj'
require 'tmpdir'
require 'fileutils'

PHONE = File.expand_path('..', __dir__)
PBX = File.join(PHONE, 'RideCompanion.xcodeproj', 'project.pbxproj')
APP = 'RideCompanion'
LOCK = 'RideCompanionLock'
PREVIEW = 'RideCompanionPreview'
O = Xcodeproj::Project::Object

# Files every iPhone app target compiles (path under phone/).
APP_FILES = %w[
  iPhone/EarnedTime/AppLockEngine.swift iPhone/EarnedTime/CodeEntry.swift iPhone/EarnedTime/EarnedTimeStore.swift
  iPhone/EarnedTime/EarnedTimeView.swift iPhone/EarnedTime/TimeBalance.swift iPhone/EarnedTime/AppTimeBar.swift
  iPhone/EarnedTime/UnlockPicker.swift iPhone/EarnedTime/ScreenTimeSettings.swift
  iPhone/EarnedTime/LockedAppsRows.swift iPhone/EarnedTime/PartnerCodeView.swift
  iPhone/EarnedTime/PartnerPairing.swift iPhone/EarnedTime/StepReader.swift Lock/Shared/LockFile.swift
].freeze
# Screen Time code: the lock app and its extensions only (it needs the entitlement).
LOCK_ONLY = %w[Lock/Shared/ScreenTimeLock.swift].freeze
EXTENSIONS = [
  { name: 'HomeGymLockMonitor', dir: 'Monitor', source: 'LockMonitor.swift', id: '$(APP_ID).lockmonitor',
    # The app's Live Activity, which the monitor tries to end when it locks the apps (LockSurfaces).
    extra: %w[Lock/Shared/LockSurfaces.swift Shared/AppTime.swift] },
  { name: 'HomeGymLockShield', dir: 'Shield', source: 'LockShield.swift', id: '$(APP_ID).lockshield' },
  { name: 'HomeGymLockAction', dir: 'Action', source: 'LockAction.swift', id: '$(APP_ID).lockaction' },
].freeze
OTHER_FILES = %w[iPhone/RideCompanionLock.entitlements Lock/Shared/LockExtension.entitlements].freeze

VERSION_SCRIPT = <<~'SH'.freeze
  # An extension's version must match its app's. Pelotonal's is set in iPhone/Info.plist: copy it, so a build-number
  # bump there is the only one this extension needs.
  set -e
  app="${SRCROOT}/iPhone/Info.plist"
  built="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
  for key in CFBundleVersion CFBundleShortVersionString; do
    /usr/libexec/PlistBuddy -c "Set :$key $(/usr/libexec/PlistBuddy -c "Print :$key" "$app")" "$built"
  done
SH

HOUSEHOLD_SCRIPT = <<~'SH'.freeze
  # A household's own build carries what only it needs (Private/README.md). Everybody else's has no such file.
  set -e
  from="${SRCROOT}/Private/Household.json"
  to="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/Household.json"
  if [ -f "$from" ]; then
    plutil -convert json -o /dev/null "$from"
    cp "$from" "$to"
  elif [ "$NEEDS_HOUSEHOLD" = "YES" ]; then
    echo "error: Private/Household.json is missing, and this build says it needs it (NEEDS_HOUSEHOLD)."
    exit 1
  else
    rm -f "$to"
  fi
  # The iPhone app also takes the household's own picture.
  if [ "${WRAPPER_EXTENSION}${PLATFORM_FAMILY_NAME}" = "appiOS" ]; then
    rm -f "${to%json}jpg"
    if [ -f "${from%json}jpg" ]; then cp "${from%json}jpg" "${to%json}jpg"; fi
  fi
SH

def target(project, name)
  project.targets.find { |t| t.name == name }
end

# The group for a folder under phone/, made (with its parents) if missing.
def group(project, dir)
  dir.split('/').inject(project.main_group) do |parent, part|
    parent.children.find { |c| c.isa == 'PBXGroup' && (c.path == part) } || begin
      g = project.new(O::PBXGroup)
      g.path = part
      g.name = part if parent == project.main_group
      g.source_tree = '<group>'
      parent.children << g
      g
    end
  end
end

def path_of(ref)
  parts = [ref.path]
  parent = ref.parent
  while parent.respond_to?(:path) && parent.isa == 'PBXGroup'
    parts.unshift(parent.path) if parent.path
    parent = parent.parent
  end
  parts.compact.join('/')
end

def reference(project, path)
  found = project.files.find { |f| path_of(f) == path }
  return found if found
  ref = project.new(O::PBXFileReference)
  ref.path = File.basename(path)
  ref.source_tree = '<group>'
  ref.last_known_file_type = { '.swift' => 'sourcecode.swift', '.plist' => 'text.plist.xml', '.entitlements' => 'text.plist.entitlements' }[File.extname(path)]
  group(project, File.dirname(path)).children << ref
  ref
end

def compile(target, ref)
  return if target.source_build_phase.files.any? { |f| f.file_ref == ref }
  target.source_build_phase.add_file_reference(ref, true)
end

def add_household(project, target)
  return if target.shell_script_build_phases.any? { |p| p.name == 'Add the household' }
  script = project.new(O::PBXShellScriptBuildPhase)
  script.name = 'Add the household'
  script.shell_script = HOUSEHOLD_SCRIPT
  script.always_out_of_date = '1'
  target.build_phases << script
end

def package_product(project, target)
  return unless target.package_product_dependencies.empty?
  dep = project.new(O::XCSwiftPackageProductDependency)
  dep.product_name = 'RideCore'
  target.package_product_dependencies << dep
  file = project.new(O::PBXBuildFile)
  file.product_ref = dep
  target.frameworks_build_phase.files << file
end

def configurations(project, target, settings)
  list = project.new(O::XCConfigurationList)
  list.default_configuration_is_visible = '0'
  list.default_configuration_name = 'Debug'
  %w[Debug Release].each do |name|
    config = project.new(O::XCBuildConfiguration)
    config.name = name
    config.build_settings = settings.dup
    list.build_configurations << config
  end
  target.build_configuration_list = list
end

def native_target(project, name, type, extension)
  t = project.new(O::PBXNativeTarget)
  t.name = name
  t.product_name = name
  t.product_type = type
  product = project.new(O::PBXFileReference)
  product.include_in_index = '0'
  product.path = "#{name}.#{extension}"
  product.source_tree = 'BUILT_PRODUCTS_DIR'
  product.explicit_file_type = extension == 'app' ? 'wrapper.application' : 'wrapper.app-extension'
  project.products_group.children << product
  t.product_reference = product
  [O::PBXSourcesBuildPhase, O::PBXResourcesBuildPhase, O::PBXFrameworksBuildPhase].each { |phase| t.build_phases << project.new(phase) }
  project.targets << t
  project.root_object.attributes['TargetAttributes'][t.uuid] = { 'ProvisioningStyle' => 'Automatic' }
  t
end

def copy_phase(project, target, name, spec, path = '')
  phase = target.copy_files_build_phases.find { |p| p.name == name }
  return phase if phase
  phase = project.new(O::PBXCopyFilesBuildPhase)
  phase.name = name
  phase.dst_subfolder_spec = spec
  phase.dst_path = path
  target.build_phases << phase
  phase
end

def embed(phase, product)
  return if phase.files.any? { |f| f.file_ref == product }
  file = phase.add_file_reference(product, true)
  file.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
end

def depend(target, on)
  target.add_dependency(on) unless target.dependencies.any? { |d| d.target == on }
end

def update(project)
  app = target(project, APP) or abort "No #{APP} target"
  preview = target(project, PREVIEW)
  app_refs = APP_FILES.map { |path| reference(project, path) }
  lock_refs = LOCK_ONLY.map { |path| reference(project, path) }
  OTHER_FILES.each { |path| reference(project, path) }
  [app, preview].compact.each { |t| app_refs.each { |ref| compile(t, ref) } }

  # The three extensions.
  extensions = EXTENSIONS.map do |spec|
    t = target(project, spec[:name])
    unless t
      t = native_target(project, spec[:name], 'com.apple.product-type.app-extension', 'appex')
      configurations(project, t,
                     'APPLICATION_EXTENSION_API_ONLY' => 'YES',
                     'CODE_SIGN_ENTITLEMENTS' => 'Lock/Shared/LockExtension.entitlements',
                     'INFOPLIST_FILE' => "Lock/#{spec[:dir]}/Info.plist",
                     'LD_RUNPATH_SEARCH_PATHS' => ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks'],
                     'PRODUCT_BUNDLE_IDENTIFIER' => spec[:id],
                     'SDKROOT' => 'iphoneos',
                     'SKIP_INSTALL' => 'YES',
                     'TARGETED_DEVICE_FAMILY' => '1,2')
      script = project.new(O::PBXShellScriptBuildPhase)
      script.name = "Match the app's version"
      script.shell_script = VERSION_SCRIPT
      script.input_paths = ['$(SRCROOT)/iPhone/Info.plist', '$(TARGET_BUILD_DIR)/$(INFOPLIST_PATH)']
      script.always_out_of_date = '1'
      t.build_phases << script
    end
    reference(project, "Lock/#{spec[:dir]}/Info.plist")
    extra_refs = (spec[:extra] || []).map { |path| reference(project, path) }
    ([reference(project, "Lock/#{spec[:dir]}/#{spec[:source]}"), reference(project, 'Lock/Shared/LockFile.swift')] + lock_refs + extra_refs).each { |ref| compile(t, ref) }
    package_product(project, t)
    add_household(project, t)
    t
  end

  # The lock app: RideCompanion with the entitlement, the APPLOCK flag and the extensions inside it.
  lock = target(project, LOCK)
  unless lock
    lock = native_target(project, LOCK, 'com.apple.product-type.application', 'app')
    settings = app.build_configurations.first.build_settings.dup
    settings['CODE_SIGN_ENTITLEMENTS'] = 'iPhone/RideCompanionLock$(ENTITLEMENTS).entitlements'
    settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = '$(inherited) APPLOCK'
    configurations(project, lock, settings)
  end
  package_product(project, lock)
  add_household(project, lock)
  (app.source_build_phase.files.map(&:file_ref) + lock_refs).each { |ref| compile(lock, ref) }
  app.resources_build_phase.files.map(&:file_ref).each do |ref|
    lock.resources_build_phase.add_file_reference(ref, true) unless lock.resources_build_phase.files.any? { |f| f.file_ref == ref }
  end
  # A file taken out of RideCompanion leaves the lock app too.
  keep = app.source_build_phase.files.map(&:file_ref) + lock_refs
  lock.source_build_phase.files.reject { |f| keep.include?(f.file_ref) }.each { |f| lock.source_build_phase.remove_build_file(f) }

  appex = copy_phase(project, lock, 'Embed Foundation Extensions', '13')
  watch_phase = copy_phase(project, lock, 'Embed Watch Content', '16', '$(CONTENTS_FOLDER_PATH)/Watch')
  widgets = target(project, 'RideCompanionWidgets')
  watch = target(project, 'RideCompanionWatch')
  ([widgets] + extensions).each { |t| embed(appex, t.product_reference); depend(lock, t) }
  embed(watch_phase, watch.product_reference)
  depend(lock, watch)
end

# What RideCompanionLock is missing or carries extra, compared with RideCompanion (file names).
def drift(project)
  app = target(project, APP)
  lock = target(project, LOCK)
  return ["no #{LOCK} target"] unless lock
  want = app.source_build_phase.files.map { |f| path_of(f.file_ref) } + LOCK_ONLY
  have = lock.source_build_phase.files.map { |f| path_of(f.file_ref) }
  resources = app.resources_build_phase.files.map { |f| path_of(f.file_ref) } - lock.resources_build_phase.files.map { |f| path_of(f.file_ref) }
  (want - have).map { |p| "missing #{p}" } + (have - want).map { |p| "extra #{p}" } + resources.map { |p| "missing resource #{p}" }
end

# --- Inserting the result into the project file without re-sorting it ---------------------------------------------

Section = Struct.new(:name, :order, :blocks)

# A project file's objects, section by section: uuid => that object's text, in file order.
def sections(text)
  out = {}
  text.scan(%r{/\* Begin (\w+) section \*/\n(.*?)/\* End \1 section \*/}m) do |name, body|
    section = Section.new(name, [], {})
    body.scan(/^\t\t([0-9A-F]{24}) (?:\/\*.*?\*\/ )?= \{.*?(?:\};\n(?=\t\t[0-9A-F]{24} |\z))/m) do
      uuid = Regexp.last_match(1)
      section.order << uuid
      section.blocks[uuid] = Regexp.last_match(0)
    end
    raise "Couldn't read the #{name} section" unless section.blocks.values.join == body
    out[name] = section
  end
  out
end

# `original` with every object of `generated` that is new or changed put in: changed objects in place, new objects at
# the end of their section, new sections before the section that follows them.
def merge(original, generated)
  before = sections(original)
  after = sections(generated)
  gone = before.flat_map { |name, s| s.order - (after[name]&.order || []) }
  raise "Objects would be removed: #{gone.first(5).join(', ')}" unless gone.empty?
  text = original.dup
  names = after.keys
  names.each_with_index do |name, index|
    new = after[name]
    if (old = before[name])
      new.order.each do |uuid|
        was = old.blocks[uuid]
        # One-line objects (file references, build files) are never edited here; the gem only quotes them differently.
        next if was.nil? || was == new.blocks[uuid] || was.count("\n") == 1
        text.sub!(was) { new.blocks[uuid] }
      end
      added = (new.order - old.order).map { |uuid| new.blocks[uuid] }.join
      text.sub!("/* End #{name} section */") { "#{added}/* End #{name} section */" } unless added.empty?
    else
      following = names[(index + 1)..].find { |n| before[n] } or raise "Nowhere to put the #{name} section"
      whole = "/* Begin #{name} section */\n#{new.blocks.values_at(*new.order).join}/* End #{name} section */\n\n"
      text.sub!("/* Begin #{following} section */") { "#{whole}/* Begin #{following} section */" }
    end
  end
  text
end

def open_copy(text)
  dir = File.join(Dir.mktmpdir('lock-project'), 'RideCompanion.xcodeproj')
  FileUtils.mkdir_p(dir)
  File.write(File.join(dir, 'project.pbxproj'), text)
  Xcodeproj::Project.open(dir)
end

original = File.read(PBX)
project = open_copy(original)

if ARGV.include?('--check')
  problems = drift(project)
  abort "#{LOCK} has fallen behind #{APP}:\n  " + problems.join("\n  ") + "\nRun: ruby phone/tools/lock-project.rb" unless problems.empty?
  puts "#{LOCK} compiles everything #{APP} does."
  exit
end

update(project)
project.save
merged = merge(original, File.read(File.join(project.path, 'project.pbxproj')))
difference = Xcodeproj::Differ.project_diff(open_copy(merged), project)
abort "The merged project isn't the one that was built:\n#{difference.inspect[0, 2000]}" if difference
problems = drift(project)
abort "Still behind: #{problems.join(', ')}" unless problems.empty?
if merged == original
  puts 'Nothing to change.'
else
  File.write(PBX, merged)
  puts "Updated #{PBX}: #{merged.lines.count - original.lines.count} lines added."
end
