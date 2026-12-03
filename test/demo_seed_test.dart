import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pinpoint/dev/demo_seed.dart';

/// The screenshot seed: one content set per store language, and none of it
/// brings back the retired English default folders.
void main() {
  test('es and pt folders are in the language, plus the default', () {
    expect(DemoSeed.contentFor('es').userFolders,
        ['Estudio', 'Gimnasio', 'Trabajo', 'Fútbol']);
    expect(DemoSeed.contentFor('pt').userFolders,
        ['Estudos', 'Academia', 'Trabalho', 'Futebol']);
  });

  test('locale falls back by language, then to English', () {
    expect(DemoSeed.contentFor('es-AR').addressTitle, 'Dirección');
    expect(DemoSeed.contentFor('pt_BR').addressTitle, 'Endereço');
    expect(DemoSeed.contentFor('xx').addressTitle, 'Important Address');
  });

  test('no seed recreates the retired English default folders', () {
    for (final locale in ['en', 'es', 'pt']) {
      final folders = DemoSeed.contentFor(locale).userFolders;
      // Default folder + 4 user folders = the free plan's 5.
      expect(folders, hasLength(4));
      expect(folders.toSet(), hasLength(4));
      for (final retired in ['Random', 'HomeWork', 'Office']) {
        expect(folders, isNot(contains(retired)), reason: locale);
      }
    }
  });

  test('every body is valid delta JSON ending in a newline', () {
    for (final locale in ['en', 'es', 'pt']) {
      final c = DemoSeed.contentFor(locale);
      for (final body in [
        c.addressBody,
        c.outlineBody,
        c.weekendBody,
        c.workBody,
        c.matchBody,
        c.ideasBody,
      ]) {
        final ops = jsonDecode(body) as List;
        expect((ops.last as Map)['insert'], endsWith('\n'), reason: locale);
      }
    }
  });

  test('is debug-only and off without the define', () {
    expect(DemoSeed.enabled, isFalse);
    expect(DemoSeed.requestedLocale, 'en');
  });
}
