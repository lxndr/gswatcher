test_core_sources = files(
  'lib/expect-memory.vala',
  'lib/expect-player-fields.vala',
  'lib/expect-player-list.vala',
  'lib/expect-string-map.vala',
  'lib/format-player-list.vala',
  'lib/format-plist-field.vala',
  'lib/format-plist-fields.vala',
  'lib/format-string-map.vala',
  'lib/is-plist-equal.vala',
  'lib/is-plist-fields-equal.vala',
  'lib/is-string-map-equal.vala',
  'lib/protocol-test-runner.vala',
  'lib/console-protocol-test-runner.vala',
)

subdir('protocols')

settings_env = {
  'GSETTINGS_SCHEMA_DIR': meson.project_build_root() / 'data' / 'gschemas',
}

test('settings-backend', executable(
  'test-settings-backend',
  core_sources,
  settings_sources,
  'test-settings-backend.vala',
  dependencies : dependencies,
), depends: compiled_schemas, env: settings_env)

test('persistent-buddy-list', executable(
  'test-persistent-buddy-list',
  core_sources,
  settings_sources,
  binding_sources,
  buddy_list_sources,
  'test-persistent-buddy-list.vala',
  dependencies : dependencies,
), depends: compiled_schemas, env: settings_env)

test('server-lifecycle', executable(
  'test-server-lifecycle',
  core_sources,
  settings_sources,
  binding_sources,
  server_list_sources,
  meson.project_source_root() / 'src' / 'server-watcher.vala',
  'test-server-lifecycle.vala',
  dependencies : dependencies,
), depends: compiled_schemas, env: settings_env + {
  'GSW_PROTOCOLS_DIR': meson.project_source_root() / 'data' / 'protocols',
})

test('server-watcher', executable(
  'test-server-watcher',
  core_sources,
  test_core_sources,
  meson.project_source_root() / 'src' / 'server-watcher.vala',
  'test-server-watcher.vala',
  dependencies : dependencies,
))
