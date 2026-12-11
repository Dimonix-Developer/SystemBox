import 'dart:convert';
import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'vm_engine.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SystemBoxApp());
}

class VmProfile {
  const VmProfile({
    required this.id,
    required this.name,
    required this.os,
    required this.architecture,
    required this.image,
    required this.archiveName,
    required this.createdAt,
    this.sourcePath = '',
  });

  final String id;
  final String name;
  final String os;
  final String architecture;
  final String image;
  final String archiveName;
  final String createdAt;
  final String sourcePath;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'os': os,
        'architecture': architecture,
        'image': image,
        'archiveName': archiveName,
        'createdAt': createdAt,
        'sourcePath': sourcePath,
      };

  factory VmProfile.fromJson(Map<String, dynamic> json) => VmProfile(
        id: json['id'] as String,
        name: json['name'] as String,
        os: json['os'] as String? ?? 'Unknown OS',
        architecture: json['architecture'] as String? ?? 'Unknown',
        image: json['image'] as String,
        archiveName: json['archiveName'] as String,
        createdAt: json['createdAt'] as String,
        sourcePath: json['sourcePath'] as String? ?? '',
      );
}

class SystemBoxApp extends StatelessWidget {
  const SystemBoxApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF6D8EFF);
    return MaterialApp(
      title: 'SystemBox',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
          surface: const Color(0xFF111522),
        ),
        scaffoldBackgroundColor: const Color(0xFF0B0E17),
        cardTheme: CardThemeData(
          color: const Color(0xFF171D2C),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: const BorderSide(color: Color(0xFF293248)),
          ),
        ),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _storageKey = 'systembox.vmProfiles.v1';
  final List<VmProfile> _machines = [];
  bool _loading = true;
  bool _importing = false;
  final VmEngine _engine = VmEngine();
  final Set<String> _running = {};

  @override
  void initState() {
    super.initState();
    _loadMachines();
  }

  Future<void> _loadMachines() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_storageKey) ?? [];
    final loaded = <VmProfile>[];
    for (final item in saved) {
      try {
        loaded.add(VmProfile.fromJson(jsonDecode(item) as Map<String, dynamic>));
      } catch (_) {
        // Ignore an invalid saved profile rather than preventing app startup.
      }
    }
    if (!mounted) return;
    setState(() {
      _machines
        ..clear()
        ..addAll(loaded);
      _loading = false;
    });
  }

  Future<void> _saveMachines() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _storageKey,
      _machines.map((vm) => jsonEncode(vm.toJson())).toList(),
    );
  }

  Future<void> _importZip() async {
    if (_importing) return;
    InputFileStream? zipInputStream;
    setState(() => _importing = true);
    try {
      // Allow the user to choose any file. We classify known VM images and
      // firmware packages instead of pretending every file is bootable.
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: false,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.single;
      final name = file.name;
      final lowerName = name.toLowerCase();
      final isZip = lowerName.endsWith('.zip');

      String selectedImage = name;
      String importedImagePath = file.path ?? '';
      ArchiveFile? zipImageEntry;
      Map<String, dynamic> manifest = {};
      String detectedFormat = _formatLabel(lowerName);

      if (isZip) {
        final path = file.path;
        if (path == null) {
          _showMessage('Не удалось получить путь к ZIP-файлу.');
          return;
        }
        final zipFile = File(path);
        final fileSize = await zipFile.length();
        if (fileSize == 0) {
          _showMessage('ZIP-файл пустой.');
          return;
        }
        // Decode from disk instead of readAsBytes(): VM images can be several GB.
        // InputFileStream keeps the ZIP payload on disk and avoids duplicating it in RAM.
        zipInputStream = InputFileStream(path);
        final archive = ZipDecoder().decodeStream(zipInputStream);
        if (archive.isEmpty) {
          _showMessage('Архив пустой или повреждён.');
          return;
        }
        // No artificial entry-count limit: large OS packages may contain
        // many files. ZIP metadata still consumes memory, and device resources
        // remain the practical limit.
        final imageExtensions = [
          '.qcow2', '.qcow', '.img', '.iso', '.vhdx', '.vhd',
          '.vdi', '.vmdk', '.raw', '.bin', '.elf', '.ipsw',
          '.dmg', '.ovf', '.ova', '.payload.bin'
        ];
        String? foundImage;
        for (final entry in archive) {
          if (!entry.isFile) continue;
          final normalized = entry.name.replaceAll('\\', '/');
          if (normalized.split('/').contains('..') || normalized.startsWith('/')) {
            continue;
          }
          final lower = normalized.toLowerCase();
          if (lower.endsWith('systembox.json')) {
            try {
              // Metadata should be tiny; reject unexpectedly large manifests.
              if (entry.size > 1024 * 1024) {
                throw const FormatException('systembox.json is larger than 1 MB');
              }
              final manifestBytes = entry.readBytes();
              if (manifestBytes != null) {
                manifest = jsonDecode(utf8.decode(manifestBytes))
                    as Map<String, dynamic>;
              }
            } catch (_) {
              _showMessage('systembox.json повреждён; продолжаем без метаданных.');
            }
          }
          if (foundImage == null && imageExtensions.any(lower.endsWith)) {
            foundImage = normalized;
            // Keep the archive entry lazy; do not materialize a multi-GB disk in RAM.
            zipImageEntry = entry;
          }
        }
        if (foundImage == null) {
          // Firmware and OS packages can have their own internal layouts.
          // Keep the package as an imported item, but mark it as unclassified.
          if (lowerName.endsWith('.ipsw')) {
            selectedImage = name;
            detectedFormat = 'Apple IPSW firmware package';
          } else {
            _showMessage('В ZIP не найден известный образ. Добавить архив как пакет без проверки загрузки?');
            return;
          }
        } else {
          selectedImage = foundImage;
          detectedFormat = _formatLabel(foundImage.toLowerCase());
        }
      } else {
        const supported = [
          '.qcow2', '.qcow', '.img', '.iso', '.vhdx', '.vhd',
          '.vdi', '.vmdk', '.raw', '.bin', '.elf', '.ipsw',
          '.dmg', '.ovf', '.ova', '.tar', '.gz', '.xz'
        ];
        if (!supported.any(lowerName.endsWith)) {
          _showMessage(
            'Файл выбран, но его формат пока не распознаётся как образ ОС или пакет прошивки. '
            'Можно добавить поддержку формата позже.',
          );
          return;
        }
      }

      final guessedOs = _guessOs(selectedImage, manifest);
      final guessedArch = (manifest['architecture'] ?? 'Не определена').toString();
      final suggestedName = (manifest['name'] ?? name.replaceAll(
        RegExp(r'\.(zip|iso|img|qcow2|vhdx|vdi|vmdk|ipsw|dmg)$', caseSensitive: false),
        '',
      )).toString();

      if (!mounted) return;
      final nameController = TextEditingController(text: suggestedName);
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Добавить систему?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Тип: $guessedOs'),
              Text('Формат: $detectedFormat'),
              Text('Архитектура: $guessedArch'),
              Text('Файл образа: $selectedImage'),
              const SizedBox(height: 16),
              TextField(
                controller: nameController,
                decoration: const InputDecoration(labelText: 'Название системы'),
              ),
              const SizedBox(height: 8),
              const Text(
                'Импорт поддерживает разные типы файлов, но фактический запуск зависит от совместимого движка и формата образа. Apple IPSW не является готовым образом виртуальной машины.',
                style: TextStyle(fontSize: 12, color: Colors.orangeAccent),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Добавить'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
      final profileName = nameController.text.trim();
      if (profileName.isEmpty) {
        _showMessage('Укажи название системы.');
        return;
      }
      if (isZip && zipImageEntry != null) {
        final support = await getApplicationSupportDirectory();
        final imageDir = Directory('${support.path}${Platform.pathSeparator}vm_images');
        await imageDir.create(recursive: true);
        final safeName = selectedImage.split('/').last.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
        final extracted = File('${imageDir.path}${Platform.pathSeparator}${DateTime.now().microsecondsSinceEpoch}_$safeName');
        final output = OutputFileStream(extracted.path);
        try {
          // Decompress directly to disk. This avoids holding the entire VM image in RAM.
          zipImageEntry.writeContent(output);
        } finally {
          output.closeSync();
        }
        importedImagePath = extracted.path;
      }
      final vm = VmProfile(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        name: profileName,
        os: guessedOs,
        architecture: guessedArch,
        image: selectedImage,
        archiveName: name,
        createdAt: DateTime.now().toIso8601String(),
        sourcePath: importedImagePath,
      );
      setState(() => _machines.insert(0, vm));
      await _saveMachines();
      _showMessage('«$profileName» добавлена в библиотеку систем.');
    } on FormatException {
      _showMessage('Не удалось прочитать файл. Проверь его целостность.');
    } catch (error) {
      _showMessage('Ошибка импорта: $error');
    } finally {
      zipInputStream?.closeSync();
      if (mounted) setState(() => _importing = false);
    }
  }

  String _formatLabel(String name) {
    final formats = <String, String>{
      '.qcow2': 'QEMU QCOW2 disk',
      '.qcow': 'QEMU QCOW disk',
      '.img': 'Raw disk image',
      '.iso': 'Bootable ISO image',
      '.vhdx': 'Hyper-V virtual disk',
      '.vhd': 'Virtual hard disk',
      '.vdi': 'VirtualBox disk',
      '.vmdk': 'VMware virtual disk',
      '.raw': 'Raw disk image',
      '.bin': 'Binary firmware/image',
      '.elf': 'ELF boot image',
      '.ipsw': 'Apple IPSW firmware package',
      '.dmg': 'Apple disk image',
      '.ovf': 'Open Virtualization Format',
      '.ova': 'Open Virtualization Appliance',
      '.tar': 'TAR archive',
      '.gz': 'GZIP archive',
      '.xz': 'XZ archive',
      '.zip': 'ZIP package',
    };
    for (final entry in formats.entries) {
      if (name.endsWith(entry.key)) return entry.value;
    }
    return 'Неизвестный формат';
  }

  String _guessOs(String image, Map<String, dynamic> manifest) {
    final declared = manifest['os']?.toString();
    if (declared != null && declared.isNotEmpty) return declared;
    final value = image.toLowerCase();
    if (value.contains('android') || value.contains('pixel')) return 'Android';
    if (value.contains('windows')) return 'Windows';
    if (value.contains('ubuntu') || value.contains('linux')) return 'Linux';
    if (value.endsWith('.iso')) return 'Загрузочный ISO (ОС не определена)';
    return 'Неизвестная ОС';
  }

  Future<void> _deleteMachine(VmProfile vm) async {
    setState(() => _machines.removeWhere((item) => item.id == vm.id));
    await _saveMachines();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _launchVm(VmProfile vm, {int memoryMb = 2048, int cpuCount = 2}) async {
    if (!Platform.isWindows) {
      _showMessage('Запуск через QEMU пока подключён только для Windows.');
      return;
    }
    if (vm.sourcePath.isEmpty) {
      _showMessage('Путь к образу не сохранён. Импортируй образ повторно.');
      return;
    }
    try {
      await _engine.start(vm.id, vm.sourcePath, architecture: vm.architecture, memoryMb: memoryMb, cpuCount: cpuCount);
      if (mounted) setState(() => _running.add(vm.id));
      _showMessage('QEMU запущен для «${vm.name}».');
    } catch (e) {
      _showMessage('Не удалось запустить виртуальную машину: $e');
    }
  }

  Future<void> _stopVm(VmProfile vm) async {
    await _engine.stop(vm.id);
    if (mounted) setState(() => _running.remove(vm.id));
    _showMessage('Виртуальная машина «${vm.name}» остановлена.');
  }

  Future<(int, int)?> _showVmSettings() async {
    int memoryMb = 2048;
    int cpuCount = 2;
    return showDialog<(int, int)>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Настройки виртуальной машины'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [const Expanded(child: Text('Оперативная память')), Text('${memoryMb} МБ')]),
              Slider(
                value: memoryMb.toDouble(),
                min: 512,
                max: 8192,
                divisions: 15,
                label: '${memoryMb} МБ',
                onChanged: (value) => setDialogState(() => memoryMb = value.round()),
              ),
              Row(children: [const Expanded(child: Text('Процессоры')), Text('$cpuCount')]),
              Slider(
                value: cpuCount.toDouble(),
                min: 1,
                max: 8,
                divisions: 7,
                label: '$cpuCount',
                onChanged: (value) => setDialogState(() => cpuCount = value.round()),
              ),
              const Text('Не выделяй виртуальной машине больше ресурсов, чем доступно компьютеру.', style: TextStyle(fontSize: 12, color: Colors.white60)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Отмена')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, (memoryMb, cpuCount)), child: const Text('Продолжить')),
          ],
        ),
      ),
    );
  }

  void _showVmInfo(VmProfile vm) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(vm.name, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 12),
            _detail('Операционная система', vm.os),
            _detail('Архитектура', vm.architecture),
            _detail('Образ', vm.image),
            _detail('ZIP-архив', vm.archiveName),
            const SizedBox(height: 16),
            Text(
              _running.contains(vm.id) ? 'Состояние: виртуальная машина запущена.' : 'Состояние: ${vm.sourcePath.isEmpty ? 'образ не распакован или путь недоступен' : 'готова к запуску через QEMU'}',
              style: TextStyle(color: _running.contains(vm.id) ? Colors.lightGreenAccent : Colors.orangeAccent),
            ),
            const SizedBox(height: 12),
            if (_running.contains(vm.id))
              SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: () { Navigator.pop(context); _stopVm(vm); }, icon: const Icon(Icons.stop), label: const Text('Остановить')))
            else
              SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: () async {
                Navigator.pop(context);
                final settings = await _showVmSettings();
                if (settings != null) {
                  _launchVm(vm, memoryMb: settings.$1, cpuCount: settings.$2);
                }
              }, icon: const Icon(Icons.play_arrow), label: const Text('Запустить через QEMU'))),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      _deleteMachine(vm);
                    },
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Удалить профиль'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _detail(String title, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 112, child: Text(title, style: const TextStyle(color: Colors.white60))),
            Expanded(child: Text(value)),
          ],
        ),
      );

  IconData _iconFor(String os) {
    final value = os.toLowerCase();
    if (value.contains('android') || value.contains('pixel')) return Icons.phone_android;
    if (value.contains('windows')) return Icons.desktop_windows;
    if (value.contains('linux') || value.contains('ubuntu')) return Icons.terminal;
    return Icons.devices_other;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: const Row(
          children: [
            Icon(Icons.widgets_rounded, color: Color(0xFF91A9FF)),
            SizedBox(width: 10),
            Text('SystemBox', style: TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'О приложении',
            onPressed: () => showAboutDialog(
              context: context,
              applicationName: 'SystemBox',
              applicationVersion: '0.1.0',
              children: const [
                Text('Менеджер импортированных образов и профилей виртуальных машин.'),
              ],
            ),
            icon: const Icon(Icons.info_outline),
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _importing ? null : _importZip,
        icon: _importing
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.add),
        label: Text(_importing ? 'Проверка файла…' : 'Добавить систему'),
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 100),
                children: [
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(26),
                      gradient: const LinearGradient(
                        colors: [Color(0xFF263B70), Color(0xFF17233F)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                    ),
                    child: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Твои системы.\nВ одном месте.',
                            style: TextStyle(fontSize: 27, height: 1.15, fontWeight: FontWeight.w800)),
                        SizedBox(height: 10),
                        Text('Импортируй образ или архив операционной системы и добавь его в библиотеку.',
                            style: TextStyle(color: Color(0xFFD4DDF8))),
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),
                  Row(
                    children: [
                      Text('Мои устройства', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                      const Spacer(),
                      Text('${_machines.length}', style: const TextStyle(color: Colors.white60)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_machines.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 20),
                        child: Column(
                          children: [
                            const Icon(Icons.inventory_2_outlined, size: 44, color: Colors.white54),
                            const SizedBox(height: 12),
                            const Text('Пока нет виртуальных устройств', style: TextStyle(fontWeight: FontWeight.w700)),
                            const SizedBox(height: 6),
                            const Text('Выбери образ или архив ОС, чтобы добавить первую систему.',
                                textAlign: TextAlign.center, style: TextStyle(color: Colors.white60)),
                            const SizedBox(height: 16),
                            OutlinedButton.icon(
                              onPressed: _importing ? null : _importZip,
                              icon: const Icon(Icons.file_upload_outlined),
                              label: const Text('Выбрать файл'),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    ..._machines.map((vm) => Card(
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            leading: CircleAvatar(
                              backgroundColor: const Color(0xFF29395F),
                              child: Icon(_iconFor(vm.os), color: const Color(0xFFB8C8FF)),
                            ),
                            title: Text(vm.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text('${vm.os} • ${vm.architecture}\n${_running.contains(vm.id) ? 'Запущена' : 'Ожидает запуска'} · QEMU',
                                maxLines: 2, overflow: TextOverflow.ellipsis),
                            isThreeLine: true,
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _showVmInfo(vm),
                          ),
                        )),
                  const SizedBox(height: 20),
                  Text('Возможности', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 12),
                  const Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _FeatureChip(icon: Icons.file_open_outlined, label: 'Много форматов'),
                      _FeatureChip(icon: Icons.memory, label: 'VM Profiles'),
                      _FeatureChip(icon: Icons.devices, label: 'Windows + Android'),
                      _FeatureChip(icon: Icons.security, label: 'Без автозапуска файлов'),
                    ],
                  ),
                  const SizedBox(height: 22),
                  const Text(
                    'Для запуска на Windows требуется установленный QEMU (qemu-system-x86_64) и совместимый ISO/образ. Android backend ещё не подключён.',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ],
              ),
      ),
    );
  }
}

class _FeatureChip extends StatelessWidget {
  const _FeatureChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Chip(
        avatar: Icon(icon, size: 17),
        label: Text(label),
        side: BorderSide.none,
        backgroundColor: const Color(0xFF1B2335),
      );
}
