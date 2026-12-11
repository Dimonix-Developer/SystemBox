import 'package:flutter_test/flutter_test.dart';
import 'package:systembox/main.dart';

void main() {
  test('VM profile keeps its source path when serialized', () {
    const profile = VmProfile(
      id: 'test-vm',
      name: 'Test VM',
      os: 'Linux',
      architecture: 'x86_64',
      image: 'linux.iso',
      archiveName: '',
      createdAt: '2026-12-11',
      sourcePath: 'C:/SystemBox/linux.iso',
    );

    final restored = VmProfile.fromJson(profile.toJson());

    expect(restored.id, profile.id);
    expect(restored.sourcePath, profile.sourcePath);
    expect(restored.architecture, profile.architecture);
  });

  test('older VM profiles without sourcePath remain compatible', () {
    final restored = VmProfile.fromJson({
      'id': 'old-vm',
      'name': 'Old VM',
      'os': 'Linux',
      'architecture': 'x86_64',
      'image': 'linux.iso',
      'archiveName': '',
      'createdAt': '2026-12-10',
    });

    expect(restored.sourcePath, isEmpty);
  });
}
