import 'dart:io';

/// QEMU process controller.
///
/// Windows releases ship with a private QEMU runtime in:
///   <SystemBox folder>/qemu/bin
///   <SystemBox folder>/qemu/share/qemu
///
/// A PATH lookup remains as a development fallback. Android native QEMU is
/// integrated separately; this process-based backend is Windows-only.
class VmEngine {
  final Map<String, Process> _processes = {};

  ({String executable, String machine}) _targetForArchitecture(String value) {
    final arch = value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]'), '');
    if (arch.contains('aarch64') || arch.contains('arm64')) {
      return (executable: 'qemu-system-aarch64.exe', machine: 'virt');
    }
    if (arch == 'arm' || arch.contains('armv7') || arch.contains('arm32')) {
      return (executable: 'qemu-system-arm.exe', machine: 'virt');
    }
    if (arch.contains('riscv64')) {
      return (executable: 'qemu-system-riscv64.exe', machine: 'virt');
    }
    if (arch.contains('ppc64') || arch.contains('powerpc64')) {
      return (executable: 'qemu-system-ppc64.exe', machine: 'pseries');
    }
    if (arch.contains('sparc64')) {
      return (executable: 'qemu-system-sparc64.exe', machine: 'sun4u');
    }
    if (arch.contains('m68k')) {
      return (executable: 'qemu-system-m68k.exe', machine: 'virt');
    }
    if (arch.contains('x86') || arch.contains('amd64') || arch.contains('x64') || arch.isEmpty || arch.contains('неопредел')) {
      return (executable: 'qemu-system-x86_64.exe', machine: 'q35');
    }
    throw UnsupportedError('Архитектура «$value» пока не поддержана этой сборкой QEMU.');
  }

  Future<({String executable, String? dataDirectory})> _findQemu(String executableName) async {
    if (!Platform.isWindows) {
      throw UnsupportedError('Этот процессный движок предназначен для Windows.');
    }

    final appDirectory = File(Platform.resolvedExecutable).parent.path;
    final separator = Platform.pathSeparator;
    final bundled = <String>[
      '$appDirectory${separator}qemu${separator}bin${separator}$executableName',
      '$appDirectory${separator}qemu${separator}$executableName',
    ];

    for (final path in bundled) {
      if (await File(path).exists()) {
        final dataDirectory = '$appDirectory${separator}qemu${separator}share${separator}qemu';
        return (
          executable: path,
          dataDirectory: await Directory(dataDirectory).exists() ? dataDirectory : null,
        );
      }
    }

    final result = await Process.run('where.exe', [executableName]);
    if (result.exitCode == 0) {
      final paths = result.stdout
          .toString()
          .split(RegExp(r'\r?\n'))
          .where((path) => path.trim().isNotEmpty);
      if (paths.isNotEmpty) {
        return (executable: paths.first.trim(), dataDirectory: null);
      }
    }

    throw Exception(
      'Встроенный QEMU не найден. Проверь, что папка qemu находится рядом с SystemBox.',
    );
  }

  Future<void> start(
    String id,
    String imagePath, {
    String architecture = 'x86_64',
    int memoryMb = 2048,
    int cpuCount = 2,
  }) async {
    if (_processes.containsKey(id)) {
      throw Exception('Эта виртуальная машина уже запущена.');
    }
    if (!Platform.isWindows) {
      throw UnsupportedError('Запуск через этот движок доступен в Windows-сборке.');
    }

    final image = File(imagePath);
    if (!await image.exists()) {
      throw Exception('Файл образа не найден: $imagePath');
    }

    final target = _targetForArchitecture(architecture);
    final qemu = await _findQemu(target.executable);
    final extension = image.path.toLowerCase().split('.').last;
    const diskFormats = <String, String>{
      'qcow2': 'qcow2',
      'qcow': 'qcow',
      'img': 'raw',
      'raw': 'raw',
      'vmdk': 'vmdk',
      'vdi': 'vdi',
      'vhd': 'vpc',
      'vhdx': 'vhdx',
    };

    final args = <String>[
      if (qemu.dataDirectory != null) ...['-L', qemu.dataDirectory!],
      '-machine',
      target.machine,
      '-m',
      '$memoryMb',
      '-smp',
      '$cpuCount',
      '-accel',
      'tcg,thread=multi',
      '-nic',
      'user',
    ];

    if (extension == 'iso') {
      args.addAll(['-cdrom', image.path, '-boot', 'order=d']);
    } else {
      final format = diskFormats[extension];
      if (format == null) {
        throw Exception('Формат .$extension пока не поддержан движком QEMU.');
      }
      args.addAll([
        '-drive',
        'file=${image.path},format=$format,if=virtio',
      ]);
    }

    args.addAll(['-display', 'sdl']);

    final process = await Process.start(
      qemu.executable,
      args,
      mode: ProcessStartMode.inheritStdio,
    );
    _processes[id] = process;
    process.exitCode.then((_) => _processes.remove(id));
  }

  Future<void> stop(String id) async {
    final process = _processes.remove(id);
    if (process == null) return;
    process.kill();
    await process.exitCode;
  }

  bool isRunning(String id) => _processes.containsKey(id);
}
