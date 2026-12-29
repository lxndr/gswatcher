imagemagick = find_program('magick', 'convert', native: true, version: '>=6.0.0', required: false)
if not imagemagick.found()
  error('Building icons requires ImageMagick 6 or later (magick or convert on PATH).')
endif

app_exec = conf_data.get('app_exec')
app_id = conf_data.get('app_id')

app_icon_name = f'@app_exec@.png'
app_icon_source = files(app_icon_name)
app_icon_sizes = [16, 24, 32, 48, 64, 128, 256, 512]

foreach size : app_icon_sizes
  size_str = f'@size@x@size@'
  output_filename = f'@app_id@_@size@.png'
  install_dir = join_paths(get_option('datadir'), 'icons/hicolor', size_str, 'apps')

  custom_target(
    output_filename,
    input: app_icon_source,
    output: output_filename,
    command: [
      imagemagick,
      '@INPUT@',
      '-resize', size_str,
      '-define', 'png:compression-level=9',
      '-define', 'png:compression-strategy=1',
      '-define', 'png:exclude-chunk=all',
      '@OUTPUT@',
    ],
    install: true,
    install_dir: install_dir,
    build_by_default: true,
  )
endforeach

# Rename installed icons to have the correct name for icon theme compliance
meson.add_install_script(
  'rename-icons.sh',
  get_option('prefix'),
  get_option('datadir'),
  app_id,
)

if host_machine.system() == 'windows'
  # Generate ICO file from PNG for Windows
  ico_output = f'@app_exec@.ico'

  windows_ico = custom_target(
    ico_output,
    input: app_icon_source,
    output: ico_output,
    command: [
      imagemagick,
      '@INPUT@',
      '-define', 'icon:auto-resize',
      '@OUTPUT@',
    ],
    install: false,  # ICO file is only used for Windows resource compilation
    build_by_default: true,
  )

  windows_rc_inc = include_directories('.')
endif

subdir('games')
