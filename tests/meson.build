test(
    'logind-config',
    executable(
        'logind-config-test',
        'LogindConfigTest.vala',
        logind_config_file,
        dependencies: [
            glib_dep,
            gio_dep
        ]
    )
)

subdir('schemas')

main_view_test = executable(
    'main-view-test',
    'MainViewTest.vala',
    plug_files,
    plug_resources,
    conf_file,
    interfaces_file,
    dependencies: [
        adw_dep,
        glib_dep,
        gio_dep,
        dependency('gobject-2.0'),
        dependency('granite-7', version: '>=7.7.0'),
        dependency('marble-7'),
        dependency('marble-core-1'),  # for the types in Marble's vapi
        dependency('gtk4'),
        polkit_dep,
        meson.get_compiler('vala').find_library('posix'),
        dependency('oculusdevices-1'),
        switchboard_dep
    ],
    build_by_default: false,
)
test('main-view', main_view_test, env: [
    'GSETTINGS_BACKEND=memory',
    'GSETTINGS_SCHEMA_DIR=' + meson.current_build_dir() / 'schemas',
])
